import Foundation

struct ToolCallDelta: Equatable {
    let index: Int
    let id: String?
    let name: String?
    let arguments: String?
}

struct StreamChunk: Equatable {
    var content: String?
    var reasoning: String?
    var toolCalls: [ToolCallDelta] = []
    var finishReason: String?
    var predictedTokens: Int?
    var predictedMs: Double?
    /// Prompt tokens the engine read for this request, how long that took, and how many it
    /// reused from its cache (llama-server's timings).
    var promptTokens: Int?
    var promptMs: Double?
    var cachedTokens: Int?
    var promptPerSecond: Double?
    var predictedPerSecond: Double?
    var error: String?
}

enum SSE {
    enum Line: Equatable { case chunk(StreamChunk), done, ignore }

    /// Parses one line of an OpenAI-style server-sent-events stream from llama-server.
    static func parse(_ line: String) -> Line {
        guard line.hasPrefix("data:") else { return .ignore }
        let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if data.isEmpty { return .ignore }
        if data == "[DONE]" { return .done }
        guard let json = try? JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any] else { return .ignore }
        if let err = json["error"] {
            let msg = (err as? [String: Any])?["message"] as? String ?? (err as? String) ?? "Unknown error"
            return .chunk(StreamChunk(error: msg))
        }
        var c = StreamChunk()
        if let choice = (json["choices"] as? [[String: Any]])?.first {
            let delta = choice["delta"] as? [String: Any] ?? [:]
            c.content = delta["content"] as? String
            c.reasoning = delta["reasoning_content"] as? String
            c.finishReason = choice["finish_reason"] as? String
            for t in delta["tool_calls"] as? [[String: Any]] ?? [] {
                let fn = t["function"] as? [String: Any]
                c.toolCalls.append(ToolCallDelta(index: t["index"] as? Int ?? 0, id: t["id"] as? String, name: fn?["name"] as? String, arguments: fn?["arguments"] as? String))
            }
        }
        if let timings = json["timings"] as? [String: Any] {
            c.predictedTokens = timings["predicted_n"] as? Int
            c.predictedMs = timings["predicted_ms"] as? Double
            c.promptTokens = timings["prompt_n"] as? Int
            c.promptMs = timings["prompt_ms"] as? Double
            c.cachedTokens = timings["cache_n"] as? Int
            c.promptPerSecond = timings["prompt_per_second"] as? Double
            c.predictedPerSecond = timings["predicted_per_second"] as? Double
        }
        return .chunk(c)
    }
}

enum LLMError: LocalizedError {
    case contextOverflow
    case http(Int, String)
    var errorDescription: String? {
        switch self {
        case .contextOverflow: "This conversation is too long for the AI’s memory. Start a new chat."
        case .http(let code, let body): "The AI engine answered \(code). \(body.prefix(200))"
        }
    }
}

enum LLM {
    /// The request body with its keys in a fixed order. The chat template writes the tool
    /// definitions into the prompt as JSON text in the order they arrive, and Swift dictionaries
    /// don't keep an order from one request to the next: unsorted, the start of the prompt changed
    /// on every request and llama-server read the whole chat again each time.
    static func encode(_ body: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    /// Prompts go only to the engine on this Mac. Anything else is refused before a byte is sent.
    struct NotLocal: LocalizedError {
        let host: String
        var errorDescription: String? { "Tarn sends prompts only to the AI on this Mac, so it refused to send one to \(host)." }
    }

    static func requireLocal(_ url: URL) throws {
        let host = (url.host() ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        let scheme = url.scheme?.lowercased()
        guard scheme == "http" || scheme == "https", ["127.0.0.1", "::1", "localhost"].contains(host), url.user == nil else {
            throw NotLocal(host: host.isEmpty ? url.absoluteString : host)
        }
    }

    /// Streams a chat completion from the local engine.
    static func stream(baseURL: URL, apiKey: String, body: [String: Any]) -> AsyncThrowingStream<StreamChunk, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try requireLocal(baseURL)
                    var req = URLRequest(url: baseURL.appendingPathComponent("v1/chat/completions"))
                    req.httpMethod = "POST"
                    req.timeoutInterval = 600
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
                    req.httpBody = try LLM.encode(body)
                    let (bytes, res) = try await URLSession.shared.bytes(for: req)
                    let status = (res as? HTTPURLResponse)?.statusCode ?? 0
                    if status != 200 {
                        var text = ""
                        for try await line in bytes.lines { text += line; if text.count > 2000 { break } }
                        if status == 400, text.range(of: "context|too long|exceed", options: [.regularExpression, .caseInsensitive]) != nil {
                            throw LLMError.contextOverflow
                        }
                        throw LLMError.http(status, text)
                    }
                    for try await line in bytes.lines {
                        switch SSE.parse(line) {
                        case .done: continuation.finish(); return
                        case .chunk(let c): continuation.yield(c)
                        case .ignore: break
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// One short non-streaming completion (used for chat titles).
    /// `timings` gets llama-server's own timings for the request (prompt_n, cache_n, prompt_ms, …).
    static func complete(baseURL: URL, apiKey: String, body: [String: Any], timings: (([String: Any]) -> Void)? = nil) async throws -> String {
        try requireLocal(baseURL)
        var req = URLRequest(url: baseURL.appendingPathComponent("v1/chat/completions"), timeoutInterval: 30)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = try encode(body)
        let (data, _) = try await URLSession.shared.data(for: req)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        if let t = json?["timings"] as? [String: Any] { timings?(t) }
        let msg = ((json?["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"] as? String
        return msg ?? ""
    }
}

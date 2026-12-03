# How Tarn picks a model for each Mac

Users never see model names, only **Recommended (9B)** and **Lighter (4B)**. The names appear under Settings → AI Model → Details.

## The rule: a memory budget, not RAM bands

`ModelFit.picks` in `Tarn/Model/Catalog.swift`. It reads a `HardwareProfile`, a list of memory pools, and nothing else. A Mac is one pool; see "Other systems" below.

1. **Budget** = RAM minus a reserve for macOS, a browser and everyday apps.
   - The reserve is half of RAM, clamped to between 4.5 and 12 GiB.
   - The budget is also capped by Metal's live `recommendedMaxWorkingSetSize` minus 0.5 GiB.
   - On a 16 GB Mac that leaves 8 GiB for the AI.
2. **Footprint** of a model at a given context length:
   - weights + (KV bytes per token × context) + fixed buffers + the prompt cache (`--cache-ram 256`)
   - Contexts tried are 32K, 16K, then 8K. The largest one that fits wins.
3. **Speed gate:** a model is only recommended if its estimated speed is at least 12 tokens/s.
   - Estimated speed = bandwidth × 0.62 ÷ bytes read per token.
   - Bytes read per token are the weights, scaled by active/total parameters for mixture-of-experts models.
4. **Recommended** is the highest-quality model that fits and passes the gate.
5. **Lighter** is the best model using at most 60% of Recommended's memory.

New models arrive only through app updates: edit `scripts/catalog.source.json`, then run `python3 scripts/build_catalog.py`. Models already in the catalog keep their pinned commit and hashes; `--refresh` re-pins all of them. After any change, run `python3 scripts/model_fit.py --write` to refresh the shared test cases.

What each Mac gets (these are enforced by `TarnTests`):

| Mac | Recommended | Lighter | Most capable (yellow warning) |
|---|---|---|---|
| 8 GB (M1–M3, MacBook Neo) | Qwen3.5 4B at 16K context | Qwen3.5 2B | Qwen3.5 9B |
| 16 GB | Qwen3.5 9B at 32K | Qwen3.5 4B | Qwen3.6 35B-A3B, 3-bit (13.2 GB) |
| 24 GB | Qwen3.5 9B | Qwen3.5 4B | Qwen3.6 35B-A3B, 4-bit (17.7 GB) |
| 32 GB and up, base or Pro chip | Qwen3.6 35B-A3B (mixture of experts, 3B active) | Qwen3.5 9B | Qwen3.8 27B (slow on these chips) |
| 32 to 96 GB, Max or Ultra chip | Qwen3.8 27B | Qwen3.5 9B | none: Recommended is already the best |
| 128 GB, Max or Ultra chip | Qwen3.8 27B | Qwen3.5 9B | Qwen3.8 Flash Next 180B, IQ4_XS (93.7 GB, untested) |
| 192 GB | Qwen3.8 27B | Qwen3.5 9B | Qwen3.8 Flash Next 180B, Q4_K_XL (111.3 GB, untested) |
| 256 GB and up | Qwen3.8 27B | Qwen3.5 9B | GLM-5.3 Flash 320B (199.7 GB, untested); at 256 GB only if macOS lets the GPU keep about 80% of memory, otherwise Flash Next |

"Most capable" is the next model up, run at 8K context and fitted to the GPU. It may make the Mac slow while loaded, which the warning says.

**Why no 12B–15B model:** the only 9–22B models on Artificial Analysis's small-model list (2026-11-01) are Gemma 4 12B and gpt-oss-20b. Both are left out for the reasons below. A bigger model from an older generation would be slower without being better at tool use. The 24 GB gap (same pick as 16 GB) closes when a model that beats Qwen3.5 9B at ~10 GB ships.

llama.app (by the llama.cpp team) budgets min(GPU working set − 1 GB, RAM − 4 GB). On a 16 GB Mac that is about 10.8 GB. Tarn deliberately stays at 50% there, because the brief is "don't slow the Mac while browsing".

## Bigger models for big Macs (untested, added 2026-11-27)

Before this, every Mac with 64 GB or more got the 27B and left most of its memory unused (a 128 GB Mac used 17 GB). Three entries now sit above it:

| Model | Parameters (total / active) | Licence | File | Vision |
|---|---|---|---|---|
| Qwen3.8 Flash Next, IQ4_XS | 180B / 6B | qwen-community-1.0 (modified MIT) | 93.7 GB in 4 parts | yes |
| Qwen3.8 Flash Next, Q4_K_XL | 180B / 6B | qwen-community-1.0 (modified MIT) | 111.3 GB in 4 parts | yes |
| GLM-5.3 Flash, Q4_K_XL | 320B / 18B | MIT | 199.7 GB in 6 parts | yes |

They are marked `untested` in the catalog, and that changes how they are offered:

- **Never Recommended or Lighter.** Nobody gets a 94 GB download by default.
- **Only as "Most capable"**, and only when the best tested model is already the recommended one.
- **Only when they fit comfortably:** inside 95% of the normal budget (`untestedHeadroom`) and above 12 tokens/s by the estimate. They are never offered as a stretch, and never when the chip's speed is unknown.
- **Every place that offers one says it is untested.**

What is assumed, not measured (the development Mac has 16 GB and cannot load them):

- KV cache of 64 KiB per token and 2 GB of fixed buffers. These came from the pooling experiment's notes of 2026-11-26 and are deliberately high.
- The quality ranks 91, 92 and 94 order them by size. Tarn has no benchmark for them.
- That they load and call tools correctly. Their GGUF architectures (`qwen4exp`, `glm5-next`) are in llama.cpp b11960's list and their chat templates handle tools, which was checked from the file headers, not by running them.

They are split into numbered parts because Hugging Face caps a file at 50 GB. `ModelDownloader` fetches the parts in order, checks each part's hash, and names them `<id>-00001-of-0000N.gguf` so llama.cpp finds the rest when it loads the first. A finished part is not downloaded or hashed again after a pause.

Nothing between the 27B and these fits a 64 or 96 GB Mac and passes the speed gate: a dense model big enough to be better is too slow on a Max chip, and the smallest usable Flash Next build is 84 GB.

## Other systems

The rule is written so that it does not know about Macs:

- **`HardwareProfile`** is a list of memory pools, fastest first. Each has a byte budget and a speed in bytes of weights read per second.
  - An Apple Silicon Mac is one pool (`HardwareProfile.appleSilicon`): the budget above, and bandwidth × 0.62.
  - A PC with a graphics card is two: the card's memory, then system RAM for the layers that don't fit.
  - A PC without one is just RAM.
- **Placement:** the KV cache and buffers must fit in the first pool. Weights fill the rest of it and spill into the next pools.
- **Speed** with a split model is 1 ÷ the sum over pools of (share of weights × bytes per token ÷ pool speed). With one pool this is the Mac formula.
- **No chip table needed:** a system can time one small model and call `ModelFit.bytesPerSec(measuredTokensPerSec:model:)` to get a pool's speed. Every other model's speed follows from its size.

`scripts/model_fit.py` is the same rule in plain Python, about 150 lines. `scripts/fit-vectors.json` holds 15 example computers (12 Macs and 3 PCs with made-up numbers) and the answer for each. `TarnTests` requires the Swift rule to match it, so a port to another language has a reference to copy and a test to pass.

What is not done: detecting PC hardware, the reserve a PC should keep for its system, and the app itself, which is SwiftUI and Mac-only. The catalog needs no change for other systems: the same GGUF files run under llama.cpp everywhere.

## Why these models (as of 2026-11-01)

- **Qwen3.5 2B / 4B / 9B** (Apache 2.0) lead their sizes on independent tool-use tests: Artificial Analysis τ²-Bench 82 / 92 / 87 in non-reasoning mode, against Gemma 4 E2B at 21 and Gemma 4 12B at 36. Tool use is what makes web search, files and connectors work.
- **Qwen3.6 35B-A3B** (Apache 2.0) scores τ² 95. It's fast because only 3B parameters are active per token.
- **Left out:**
  - Gemma 4: weak at tool calls, plus an open llama.cpp tool-parsing bug (#29655).
  - gpt-oss-20b: its reasoning can't be turned off, and it returns HTTP 500 on MCP schemas (#30781).
  - LFM3: its license limits commercial use.
- **Qwen3.8 27B:** the best quality (Artificial Analysis index 34), but it's a dense model, so it only reaches 12 tokens/s on chips with roughly 320 GB/s or more. It also needs `reasoning_effort` handling and hasn't been tested on a 32 GB+ Mac. It's the next candidate.

## Faster answers (multi-token prediction), added 2026-12-01

The 4B and 9B entries point at unsloth's `-MTP-GGUF` builds of the same models (same file names and ids; 2.83 GB against 2.74, 5.87 GB against 5.68). Those files carry extra heads that guess the next few words; llama-server checks the guesses in one pass and keeps only what the model would have written, so the text is the model's own. The 2B, both 35B-A3B entries and every bigger model are unchanged: the 2B got slower with it here, and the others have no MTP build.

**Per model, never one switch.** A catalog entry may carry `"mtp": {"draftTokens": 3, "extraBytes": {...}}`. The engine then starts with `--spec-type draft-mtp --spec-draft-n-max 3`, but only when all of these hold (`SpeedCheck.useMTP`, `Tarn/Model/SpeedUp.swift`):

1. **The file has the heads.** Recorded at install (`InstalledModel.mtpHeads`); a file from before is the older build.
2. **This Mac timed it faster.** The gain depends on the chip and the model: on this M5 Air the 9B and 4B got faster and the 2B slower; others report an M1 Max and an M3 Ultra slower at every setting. So each Mac times the model itself, once per model file and engine build, and MTP stays off until it has:
   - When: nobody waiting for an answer, no other background work, the guardrails allow background work, memory normal, the Mac cool (thermal state nominal), not in Low Power Mode, no download running, the model unused for 2 minutes and no keyboard or mouse input for 1 minute. Someone asking something stops it at once and nothing is stored.
   - What: one fixed ordinary-answer prompt (220 tokens, the model's everyday sampling, a fixed seed), MTP off, on, off, on, each on a freshly started engine with a short warm-up. Tokens a second come from llama-server's own timings.
   - Rule: on only if the middle "on" speed is at least 8% above the middle "off" speed. Two runs of one setting more than 15% apart, or the Mac warming up during the timing, mean something else was using it: nothing is decided and it is timed again 30 minutes later, at most 3 times, after which MTP stays off. An engine that fails to start with MTP counts the same way.
   - Stored in `speed-checks.json` in Tarn's data folder. A new model file or a new llama-server build times again.
3. **It fits.** MTP's extra memory is part of the fit (`ModelFit.speedUpFits`): it must fit at the context step the model already got. MTP never makes the context smaller; when it doesn't fit, it stays off. On an 8 GB Mac the 4B (16K) has no room for it; 16 GB and up have room for the 4B and the 9B at 32K.

Settings → AI Model shows one line under the model when it is on: "Faster answers: on". Nothing otherwise.

What the app's own timing chose on the development Mac (M5 Air, 16 GB, no fan, on battery, nothing compiling, one model at a time; tokens a second for the fixed ordinary answer at 32K context):

| Model | Off | On | Chosen |
|---|---|---|---|
| Qwen3.5 9B MTP | 21.7, 22.1 | 26.0, 25.5 | on (+18%) |
| Qwen3.5 4B MTP | 33.8, 35.0 | 38.5, 38.6 | on (+12%) |
| Qwen3.5 2B MTP (run with a Debug override; the catalog leaves the 2B off) | 73.4, 72.7 | 62.4, 62.5 | off (−14%) |

Not measured here, so the timing is what protects them: other chips, the 35B-A3B and bigger models (no MTP entry), and Macs where MTP is slower (unit-tested with a pretend Mac, `SpeedCheckTests`).

Extra memory with MTP on (llama.cpp's buffer report: the draft's KV at 4,096 bytes a token, its recurrent state and bigger compute buffers; macOS's process footprint grows by less, 0.28 to 0.39 GB, so the catalog keeps the larger figure):

| Model | 8K | 16K | 32K |
|---|---|---|---|
| Qwen3.5 4B MTP | 0.45 GB | 0.58 GB | 0.85 GB |
| Qwen3.5 9B MTP | 0.46 GB | 0.60 GB | 0.87 GB |

With MTP off, the MTP files use the same KV and buffers as the old ones (measured at 16K: 256,093,716 and 272,870,932 bytes, unchanged).

**People who have the older file** see one banner: "A version of your AI that can answer faster is available", with the size, "Not now" and "Download". "Not now" is saved and the banner never comes back; Settings keeps "A version that can answer faster is available · Download" under the model. Yes downloads the new file next to the old one (the free-space check counts the old file as staying, with the usual full-disk message), checks its hash, waits for an answer being written to finish, stops the engine, renames the new file over the old one in one step, and loads it. The old file is never deleted before the new one is checked and in place. It isn't offered when the extra memory wouldn't fit on that Mac, since it would never be used there. The image add-on stays the file people already have (the MTP repos' projectors differ only in metadata), via `"visionRepo"` in `scripts/catalog.source.json`.

Measure the extra memory with `python3 scripts/measure_model.py <file> <ctx> --mtp 3` and without `--mtp` at each step.

## Measured on an Apple M5 (16 GB, 153 GB/s) with llama.cpp b11960

| Model | File | KV bytes/token (q8_0) | Fixed buffers | Speed |
|---|---|---|---|---|
| Qwen3.5 2B Q4_K_M | 1.28 GB | 6,528 | 148 MB | 65–73 tok/s |
| Qwen3.5 4B Q4_K_M | 2.74 GB (MTP build 2.83 GB) | 17,408 | 256 MB | 35 tok/s |
| Qwen3.5 9B Q4_K_M | 5.68 GB (MTP build 5.87 GB) | 17,408 | 273 MB | 21 tok/s |

**KV cache:** Qwen3.5/3.6 are hybrids. Only every 4th layer uses full attention, so KV = attention layers × KV heads × 512 × 1.0625 bytes. This formula matches all three measurements exactly. For Qwen3.6 35B-A3B (10 attention layers, 2 KV heads) it gives 10,880 bytes/token. That model's fixed buffers are estimated at 500 MB, which is deliberately on the high side.

**Bandwidth efficiency** measured: 0.58 (2B), 0.63 (4B), 0.78 (9B). Tarn uses 0.62.

## Apple Silicon bandwidth (GB/s)

| Chip | Base | Pro | Max | Ultra |
|---|---|---|---|---|
| M1 | 68 | 200 | 400 | 800 |
| M2 | 100 | 200 | 400 | 800 |
| M3 | 100 | 150 | 300 or 400 | 819 |
| M4 | 120 | 273 | 410 or 546 | – |
| M5 | 153 | 307 | 460 or 614 | 1,200 |
| M6 | 153 or more | – | – | – |
| A18 Pro (MacBook Neo) | – | 60 | – | – |

- The two Max figures are bins, told apart by GPU core count. For M5 Max, the 32-core split is assumed from M4 Max.
- Sources: support.apple.com tech specs; M1 from AnandTech.
- Chips newer than the table fall back to the newest known chip of the same tier.

## llama-server flags Tarn uses

- `-c <fit>` and `-np 1`.
- `-ctk q8_0 -ctv q8_0`: halves the KV cache.
- `--cache-ram 256`: the default is 8 GiB of RAM for old prompts. It is too small to keep a chat's saved state while another prompt runs, so nothing between turns sends a prompt of its own where it can be avoided (below).
- `--spec-type draft-mtp --spec-draft-n-max 3`: only for a model whose file has MTP heads, after this Mac timed it faster, and when it fits (see "Faster answers").

## Keeping the chat in the engine between turns

With one slot (`-np 1`), any request with a prompt of its own pushes the chat out, and the next turn reads the whole chat again. Measured on the M5 with the same four-turn chat (tokens read on turns 2, 3 and 4; Debug `-TarnScript`, the engine's own `prompt_n`):

| | 2B | 4B | 9B |
|---|---|---|---|
| before | 373, 315, 199 | 1,876, 2,147, 2,385 | 1,776, 215 + 2,066, 2,241 |
| after | 330, 365, 216 | 39, 242, 281 | 39, 240, 39 |

- The title is one more turn of the chat itself on the 4B and up (same system text, tools and history; thinking off; `tool_choice: none`), so it reads the answer and its instruction (about 100–750 tokens) instead of evicting the chat. Its titles were as good and came in the chat's language (Spanish, French, Hindi) where the old prompt gave English. The 2B keeps a prompt of its own: as a turn it ran on with its answer in 1 of 10 chats, and its chat after one turn (67 MiB saved) waits in the 256 MiB cache, so turn 2 re-reads only its answer (330 tokens, 0.36 s).
- The memory check is one more turn of the chat on the 9B and up (reply started with `[`, no tool). On the 4B it keeps its own prompt: as a turn it called tools or missed facts (5 of 7 against 7 of 7 on fresh messages), so after a check the 4B reads the chat again. The 2B runs no check.
- Facts saved from a chat stay out of that chat's own system prompt (the chat already holds them), so saving one doesn't change the start of the prompt.
- The memory section of the system prompt depends only on the saved memories, in a fixed order, not on the message being answered.
- The other option, a cache big enough to hold the chat while the check runs, was measured and not taken. A saved state (with its checkpoints) is about 1.1 × the KV bytes per token × its tokens plus a fixed part: Qwen3.5 4B and 9B 176 MiB at 1,494 tokens, 328 at 7,660, 462 at 15,714, 730 at 31,819; the 2B 67, 125, 175, 276. Holding a chat and the check together would need about 450 MiB at 8k, 600 at 16k and 900 at 32k for the 4B or 9B, and moved the 16 GB M5's lighter pick off the 4B.
- Turns after a turn that used no title or check still re-read the previous answer (a few hundred tokens): the template drops the empty thinking block the model wrote, and these hybrid models can only rewind to a checkpoint.
- Not measured: models above the 9B. They use the 9B's rules (continuation for both).
- `--sleep-idle-seconds -1`: llama-server's own idle sleep is off. Measured on a 16 GB M-series Mac, the sleep left the 9B's and the 2B's wired memory in place (free memory 30% → 31%), while stopping the process gave it back (29% → 64%). Tarn applies the idle setting by stopping the process instead (`Tarn/Services/Guardrails.swift`), and loads the model again on the first keystroke, the quick bar or ⌥⌘.
- **A Mac with room keeps the model** (`Guardrails.roomy`, added in 0.4.0): when the model's footprint is at most 40% of that Mac's memory budget, the 5-minute rule without a window does not apply, and the idle setting left at its default (15 minutes) means "keep it loaded"; a time the person picked is kept. In practice that is the 27B on 64 GB and up (34% or less) and the 9B on 32 GB and up (33% or less); never a 16 GB Mac (81%), the 35B on 32 to 36 GB (73 to 88%), or one of the very large models. Why: ⌥⌘, hold to talk and the notch are used with no window open, so the old rule made each use after a break reload the model. Memory critical still takes it. Not measured on such a Mac (the development Mac has 16 GB); `GuardRoomyTests` checks the rule against the fit vectors' Macs.
- Tarn lets go of the model by itself in three cases only (`Tarn/Services/Guardrails.swift`): the idle setting with a window; with no window, 5 minutes or 30 times the model's load time after its last use (at most an hour), since a model that is slow to bring back costs more to guess wrong about (a 9B loads in about 2 s and keeps 5 minutes; a model near 100 GB, about a minute, gets 30); and when memory has been critical for at least 15 seconds and macOS reports 5% or less of memory free (`kern.memorystatus_level`), after any answer in progress. A memory warning alone never takes the model: background machine work waits after 45 s of warning, stops at once after 5 s of critical, and the low-memory alert offers the choice. Both figures are a time and a share of the Mac's memory, never an amount, so they read the same on an 8 GB and a 64 GB Mac. Heat is not watched. The load-time scaling and the critical rule are unit-tested only: no model that slow fits the Mac this was written on, and the critical case was checked with simulated signals (`-TarnSimMemory critical -TarnSimFreePercent 4`), not a Mac pushed out of memory.
- `--reasoning-format deepseek`.
- `chat_template_kwargs.enable_thinking` is sent on every request, because the default varies between GGUF uploads.
- Sampling follows Qwen's guidance:
  - non-thinking: temperature 0.7, top_p 0.8
  - thinking: temperature 1.0, top_p 0.95
  - both: top_k 20, presence penalty 1.5

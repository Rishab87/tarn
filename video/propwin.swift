// A plain text window for the feature video to act on: a made-up message, a rough sentence or
// some notes, in an ordinary editable text view. Started by make_feature_demo.sh; quits on SIGTERM.
// The process is named "Demo Note" (the build's output name) so Tarn's demo can find its window.
//
//   swiftc -O -o "video/Demo Note" video/propwin.swift
//   "video/Demo Note" "Title" text.txt <x> <y> <w> <h> [font size]     (points, top left of the screen)
import AppKit

let a = CommandLine.arguments
guard a.count >= 7, let text = try? String(contentsOfFile: a[2], encoding: .utf8),
      let x = Double(a[3]), let y = Double(a[4]), let w = Double(a[5]), let h = Double(a[6]) else {
    print("usage: \"Demo Note\" title file.txt x y w h [size]"); exit(2)
}
let size = a.count > 7 ? Double(a[7]) ?? 20 : 20

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let screen = NSScreen.screens[0].frame
let window = NSWindow(contentRect: NSRect(x: x, y: screen.maxY - y - h, width: w, height: h),
                      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
window.title = a[1]
window.isReleasedWhenClosed = false
let scroll = NSTextView.scrollableTextView()
let tv = scroll.documentView as! NSTextView
tv.isRichText = false
tv.font = .systemFont(ofSize: size)
tv.textContainerInset = NSSize(width: 26, height: 22)
tv.string = text.trimmingCharacters(in: .whitespacesAndNewlines)
let para = NSMutableParagraphStyle()
para.lineSpacing = size * 0.28
tv.defaultParagraphStyle = para
tv.textStorage?.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: (tv.string as NSString).length))
window.contentView = scroll
window.makeKeyAndOrderFront(nil)
window.makeFirstResponder(tv)
tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
app.activate(ignoringOtherApps: true)
signal(SIGTERM, SIG_IGN)
let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
term.setEventHandler { exit(0) }
term.resume()
app.run()

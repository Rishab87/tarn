// A plain text window for the feature video to act on: a made-up message, a rough sentence or
// some notes, in an ordinary editable text view. Started by make_feature_demo.sh; quits on SIGTERM.
// The process is named "Demo Note" (the build's output name) so Tarn's demo can find its window.
//
//   swiftc -O -o "video/Demo Note" video/propwin.swift
//   "video/Demo Note" "Title" text.txt <x> <y> <w> <h> [font size]     (points, top left of the screen)
//   A second window can follow: … [font size] "Title2" text2.txt <x> <y> <w> <h>. The last window
//   gets the keyboard, with the cursor after its text (a file that doesn't exist is an empty window).
import AppKit

let a = CommandLine.arguments
func number(_ i: Int) -> Double? { i < a.count ? Double(a[i]) : nil }
guard a.count >= 7, number(3) != nil, number(4) != nil, number(5) != nil, number(6) != nil else {
    print("usage: \"Demo Note\" title file.txt x y w h [size] [title2 file2.txt x y w h]"); exit(2)
}
// The font size is there when the eighth argument is a number and isn't the start of a second window.
let hasSize = number(7) != nil && (a.count == 8 || a.count == 14)
let size = hasSize ? number(7)! : 20

let app = NSApplication.shared
app.setActivationPolicy(.regular)
// An ordinary app's menus: ⌘V, ⌘A, ⌘C and ⌘Z only work through the Edit menu, and a prop without
// one would be a text window nothing can be pasted into.
let menu = NSMenu()
let appItem = NSMenuItem()
appItem.submenu = NSMenu()
appItem.submenu?.addItem(withTitle: "Quit Demo Note", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
menu.addItem(appItem)
let editItem = NSMenuItem()
let edit = NSMenu(title: "Edit")
edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
redo.keyEquivalentModifierMask = [.command, .shift]
edit.addItem(.separator())
edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
editItem.submenu = edit
menu.addItem(editItem)
app.mainMenu = menu
let screen = NSScreen.screens[0].frame
var windows: [NSWindow] = []
var views: [NSTextView] = []

func open(_ i: Int) {
    guard let x = number(i + 2), let y = number(i + 3), let w = number(i + 4), let h = number(i + 5) else { return }
    let text = (try? String(contentsOfFile: a[i + 1], encoding: .utf8)) ?? ""
    let window = NSWindow(contentRect: NSRect(x: x, y: screen.maxY - y - h, width: w, height: h),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    window.title = a[i]
    window.isReleasedWhenClosed = false
    let scroll = NSTextView.scrollableTextView()
    let tv = scroll.documentView as! NSTextView
    tv.isRichText = false
    tv.allowsUndo = true
    tv.font = .systemFont(ofSize: size)
    tv.textContainerInset = NSSize(width: 26, height: 22)
    tv.string = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let para = NSMutableParagraphStyle()
    para.lineSpacing = size * 0.28
    tv.defaultParagraphStyle = para
    tv.typingAttributes = [.font: NSFont.systemFont(ofSize: size), .paragraphStyle: para, .foregroundColor: NSColor.textColor]
    tv.textStorage?.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: (tv.string as NSString).length))
    window.contentView = scroll
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(tv)
    tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
    windows.append(window)
    views.append(tv)
}

open(1)
let second = hasSize ? 8 : 7
if a.count >= second + 6 { open(second) }
app.activate(ignoringOtherApps: true)
signal(SIGTERM, SIG_IGN)
let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
term.setEventHandler { exit(0) }
term.resume()
app.run()

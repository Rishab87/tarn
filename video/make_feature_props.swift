// The made-up things the feature video works on, all ordinary and obviously invented:
//   <dir>/message.txt, draft.txt, notes.txt   the text shown in the Demo Note windows
//   <dir>/Downloads/                           a messy folder of boring names for Files to tidy
// Pictures and PDFs are drawn here (PDFs with a real text layer), so nothing comes from anyone's Mac.
//   swiftc -O -o video/make_feature_props video/make_feature_props.swift && video/make_feature_props video/props
import AppKit
import CoreText

let dir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "video/props")
let fm = FileManager.default
let downloads = dir.appendingPathComponent("Downloads")
try? fm.removeItem(at: downloads)
try! fm.createDirectory(at: downloads, withIntermediateDirectories: true)

func write(_ name: String, _ s: String, in d: URL = dir) { try! s.write(to: d.appendingPathComponent(name), atomically: true, encoding: .utf8) }

write("message.txt", """
From: Sam

Hi! Something came up on Thursday afternoon. Could we move our 3 pm meeting to Friday at 11 instead? Sorry for the short notice.

Thanks,
Sam
""")
write("draft.txt", """
To: Priya

hey priya, thanks for lending me the ladder. i will bring it back on saturday morning if thats ok, and sorry it took so long
""")
write("notes.txt", """
Notes from the planning call

The team picnic moves from 14 June to 21 June because the park was already booked. Priya will order food for about 25 people and Tom is bringing games and a speaker. Everyone should reply by Friday if they are bringing family. The budget stays at 300 dollars, and receipts go to Sam after the day.
""")

/// Lines of text on a plain page, as a PNG (a photo of a note, a receipt) or a one-page PDF.
func page(_ lines: [(String, CGFloat, Bool)], size: CGSize, bg: CGColor, ink: CGColor, into ctx: CGContext) {
    ctx.setFillColor(bg)
    ctx.fill(CGRect(origin: .zero, size: size))
    var y = size.height - 70
    for (text, pt, bold) in lines {
        let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, pt, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink]))
        y -= pt * 1.5
        ctx.textPosition = CGPoint(x: 60, y: y)
        CTLineDraw(line, ctx)
    }
}
func png(_ name: String, _ lines: [(String, CGFloat, Bool)], size: CGSize = CGSize(width: 1100, height: 760)) {
    let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    page(lines, size: size, bg: CGColor(srgbRed: 0.98, green: 0.97, blue: 0.94, alpha: 1), ink: CGColor(gray: 0.12, alpha: 1), into: ctx)
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: downloads.appendingPathComponent(name))
}
func pdf(_ name: String, _ lines: [(String, CGFloat, Bool)]) {
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    let ctx = CGContext(downloads.appendingPathComponent(name) as CFURL, mediaBox: &box, nil)!
    ctx.beginPDFPage(nil)
    page(lines, size: box.size, bg: CGColor(gray: 1, alpha: 1), ink: CGColor(gray: 0.1, alpha: 1), into: ctx)
    ctx.endPDFPage()
    ctx.closePDF()
}

png("IMG_2291.png", [("CORNER CAFE", 54, true), ("28 Nov 2026   12:41", 30, false), ("", 20, false),
                     ("2  Cappuccino          7.00", 36, false), ("1  Banana bread        3.50", 36, false),
                     ("", 20, false), ("TOTAL                 10.50", 40, true), ("Thank you, see you soon!", 30, false)])
png("IMG_2304.png", [("Banana bread", 56, true), ("3 ripe bananas, mashed", 34, false), ("1/3 cup melted butter", 34, false),
                     ("3/4 cup sugar, 1 egg, 1 tsp vanilla", 34, false), ("1 1/2 cups flour, 1 tsp baking soda", 34, false),
                     ("Bake 60 minutes at 175 C", 34, false)])
png("Screenshot 2026-11-28 at 10.14.02.png", [("Weekend to-do", 44, true), ("", 16, false), ("- water the plants", 34, false),
                     ("- return the library books", 34, false), ("- buy a birthday card for Tom", 34, false), ("- call Grandma on Sunday", 34, false)])
pdf("scan0004.pdf", [("E-ticket itinerary", 28, true), ("Bluebird Air (a made-up airline)", 16, false), ("", 10, false), ("Passenger: Alex Morgan", 15, false),
                     ("Booking reference: K7Q2LM", 15, false), ("", 10, false), ("Bluebird Air flight BB 412   Pune (PNQ) to Goa (GOI)", 15, false),
                     ("Departs 14 Dec 2026, 07:40   Arrives 08:55", 15, false), ("Seat 14C   Cabin bag 7 kg", 15, false),
                     ("", 10, false), ("Please be at the gate 25 minutes before departure.", 13, false)])
pdf("scan0005.pdf", [("Electricity bill", 28, true), ("Bright Homes Power Co.", 16, false), ("", 10, false),
                     ("Billing period: 1 to 30 November 2026", 15, false), ("Units used: 212 kWh", 15, false),
                     ("Amount due: 1,240.00", 15, false), ("Pay by 15 December 2026", 15, false)])
pdf("download.pdf", [("Yoga studio timetable", 28, true), ("December 2026", 16, false), ("", 10, false),
                     ("Monday and Wednesday   7:00 pm   Gentle flow", 15, false), ("Saturday   9:00 am   Beginners", 15, false),
                     ("Sunday   10:30 am   Stretch and breathe", 15, false)])
write("untitled.txt", """
Goa trip packing list (14 to 18 December 2026)
- swimsuit and sunscreen
- sandals
- phone charger
- light jacket for the flight
""", in: downloads)
write("notes (3).txt", """
Book club, January 2027
Picks: The Remains of the Day, Piranesi, Klara and the Sun
We meet at Priya's on 10 January 2027 at 6 pm. Bring a snack.
""", in: downloads)
print("props in \(dir.path): message.txt, draft.txt, notes.txt, Downloads/ (\((try? fm.contentsOfDirectory(atPath: downloads.path).count) ?? 0) files)")

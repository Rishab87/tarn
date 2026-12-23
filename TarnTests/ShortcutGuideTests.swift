import Foundation
import Testing
@testable import Tarn

@Suite("The shortcuts listed on the last onboarding screen")
struct ShortcutGuideTests {
    @Test func everythingOnByDefault() {
        let rows = ShortcutGuide.rows(AppSettings(), notch: true)
        #expect(rows.map(\.id) == ["circle", "click", "quick", "talk", "shelf"])
        #expect(rows.first { $0.id == "quick" }?.keys == ["⌥", "Space"])
        #expect(rows.first { $0.id == "click" }?.spoken == "Option Command, then click")
    }

    @Test func onlyWhatIsSwitchedOn() {
        var s = AppSettings()
        s.screenAsk = false
        s.talk = false
        #expect(ShortcutGuide.rows(s, notch: true).map(\.id) == ["quick", "shelf"])
        s.quickBar = false
        s.shelf = false
        #expect(ShortcutGuide.rows(s, notch: true).isEmpty)
    }

    @Test func theQuickBarShowsItsOwnKeys() {
        var s = AppSettings()
        s.quickBarShortcut = "shift+command+space"
        let quick = ShortcutGuide.rows(s, notch: false).first { $0.id == "quick" }
        #expect(quick?.keys == ["⇧", "⌘", "Space"])
        #expect(quick?.spoken == "Shift Command Space")
        // One Tarn can't read is never registered, so it isn't offered either.
        s.quickBarShortcut = "hyper+q"
        #expect(!ShortcutGuide.rows(s, notch: false).contains { $0.id == "quick" })
    }

    @Test func theShelfSaysWhereItOpens() {
        let notch = ShortcutGuide.rows(AppSettings(), notch: true).first { $0.id == "shelf" }
        let none = ShortcutGuide.rows(AppSettings(), notch: false).first { $0.id == "shelf" }
        #expect(notch?.line.contains("out of the notch") == true)
        #expect(none?.line.contains("under the menu bar") == true)
        #expect(none?.line.contains("notch") == false)
    }
}

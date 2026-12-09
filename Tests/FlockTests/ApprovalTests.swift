import Foundation
import Testing
@testable import FlockCore

/// The guided sheet for the login item's approval in System Settings, and the colors of text.
struct ApprovalTests {
    /// The sheet says what to do in numbered steps, opens the exact pane, offers the app to drag into the list, and
    /// says it closes by itself.
    @Test func theSheetGuides() {
        let approval = Approval.loginItem
        #expect(approval.steps.count >= 3)
        #expect(approval.steps.first?.contains(approval.button) == true)
        #expect(approval.steps.last?.contains("closes by itself") == true)
        #expect(approval.steps.contains { $0.contains("drag the Flock icon") })
        #expect(approval.dragsApp)
        #expect(approval.pane.absoluteString == "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")
        #expect(Approval.pollInterval <= 2)
        for text in approval.steps + [approval.title, approval.button, approval.waiting] {
            #expect(!text.contains("\u{2014}") && !text.contains("\u{2013}") && !text.contains("\u{00B7}"))
        }
    }

    /// Orange and red status text reads at WCAG AA (4.5:1) on every background of its appearance.
    @Test(arguments: StatusText.allCases)
    func statusTextMeetsAA(_ text: StatusText) {
        for background in StatusText.backgrounds.light { #expect(text.light.contrast(with: background) >= StatusText.minimum) }
        for background in StatusText.backgrounds.dark { #expect(text.dark.contrast(with: background) >= StatusText.minimum) }
    }

    /// A name written in any tint reads at WCAG AA in light and dark mode, Default being the color of text.
    @Test(arguments: Tint.allCases)
    func tintedTextMeetsAA(_ tint: Tint) {
        guard let text = tint.text else { #expect(tint == .primary); return }
        for background in StatusText.backgrounds.light { #expect(text.light.contrast(with: background) >= StatusText.minimum) }
        for background in StatusText.backgrounds.dark { #expect(text.dark.contrast(with: background) >= StatusText.minimum) }
    }

    @Test func contrastIsWCAGs() {
        #expect(abs(RGB(0x000000).contrast(with: RGB(0xFFFFFF)) - 21) < 0.001)
        #expect(RGB(0x777777).contrast(with: RGB(0x777777)) == 1)
        #expect(RGB(0xFFCC00).contrast(with: RGB(0xFFFFFF)) < StatusText.minimum)     // why the system yellow isn't text
    }

    /// Settings says where updates come from.
    @Test func updatesSayWhereFrom() {
        #expect(UpdateOrigin.clone("/Users/someone/src/flock").summary(home: "/Users/someone")
                == "Updates from signed commits of ~/src/flock")
        #expect(UpdateOrigin.releases.summary() == "Updates from signed releases on GitHub")
        #expect(UpdateOrigin.clone("/x").stage == "update-source")
        #expect(UpdateOrigin.releases.stage == "update-release")
    }
}

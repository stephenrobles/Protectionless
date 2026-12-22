import Testing
@testable import Protectionless

/// On some Macs the menu bar never says what is in it. The app then can't claim that the icon isn't there.
struct StatusTests {
    private func status(isOn: Bool = true, canLook: Bool = true, settings: Bool = false, problem: Bool = false,
                        isAnswered: Bool = true, isInIsland: Bool = false, isInMenuBar: Bool = false) -> Hider.Status {
        Hider.status(isOn: isOn, canLook: canLook, hasSettings: settings, isSwitchedOff: settings && !problem,
                     isAnswered: isAnswered, isInIsland: isInIsland, isInMenuBar: isInMenuBar)
    }

    @Test func aSilentMenuBarIsNotAnEmptyOne() {
        #expect(status(isAnswered: false) == .noAnswer)
        #expect(status(isAnswered: true) == .waiting)
        #expect(status(settings: true, isAnswered: false) == .unchecked)
        #expect(status(settings: true, isAnswered: true) == .switchedOff)
    }

    @Test func aProblemWithTheSettingsLeavesOnlyLooking() {
        #expect(status(settings: true, problem: true, isAnswered: false) == .noAnswer)
        #expect(status(settings: true, problem: true, isInMenuBar: true) == .hiding)
    }

    @Test func worksWithEitherAccess() {
        #expect(status(canLook: false, isAnswered: false) == .needsAccess)
        #expect(status(canLook: false, settings: true, isAnswered: false) == .unchecked)
    }

    @Test func saysWhereTheIconIs() {
        #expect(status(isInMenuBar: true) == .hiding)
        #expect(status(isInIsland: true) == .island)
        #expect(status(settings: true, isInMenuBar: true) == .hiding)
        #expect(status(isOn: false, isAnswered: false) == .off)
    }
}

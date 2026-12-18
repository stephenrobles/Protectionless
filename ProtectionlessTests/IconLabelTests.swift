import Testing
@testable import Protectionless

/// The plain symbol is recognized by its accessibility label, which AXVisualSupportAgent gives in the Mac's own
/// language. Protectionless itself is only in English, so it has to know the label in every language.
struct IconLabelTests {
    @Test(arguments: [
        "System & App Protection Override in use",
        "System & App Protection Override, recent activity",
        // Swedish, reported by a user whose icon wasn't found
        "Förbigå skydd för system och appar används",
        "Förbigå skydd för system och appar, senaste aktivitet",
        // German
        "„Umgehen von Schutzfunktionen für System und Apps“ wird verwendet",
        "Letzte Aktivität von „Umgehen von Schutzfunktionen für System und Apps“",
    ])
    func recognizesTheSymbolInAnyLanguage(label: String) {
        #expect(IconFinder.isLabel(label))
    }

    @Test(arguments: ["Wi‑Fi", "Control Center", "Battery", ""])
    func leavesOtherItemsAlone(label: String) {
        #expect(!IconFinder.isLabel(label))
    }

    @Test func knowsEveryLanguageTheAgentHas() {
        // The agent has 45 localizations, with two labels each; some English variants share their labels.
        #expect(IconFinder.symbolLabels.count >= 40)
    }
}

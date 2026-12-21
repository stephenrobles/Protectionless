import Foundation
import Testing
@testable import Protectionless

/// These work on made-up lists. None of them touches the Mac's own settings.
struct MenuBarItemsTests {
    private let agent = OverrideSettings.agentID
    private func key(_ app: String) -> [String: Any] { ["bundle": ["_0": app]] }
    private func same(_ a: [Any]?, _ b: [Any]?) -> Bool { a.map { $0 as NSArray } == b.map { $0 as NSArray } }
    private var others: [Any] { [key("com.example.one"), ["isAllowed": true, "extra": 7], key("com.example.two"), ["isAllowed": false]] }

    @Test func addsTheAgentAndKeepsTheRest() throws {
        let items = try #require(MenuBarItems.setting(agent, allowed: false, in: others))
        #expect(MenuBarItems.isAllowed(agent, in: items) == false)
        #expect(same(Array(items.dropFirst(2)), others))
    }

    @Test func changesOnlyWhetherItIsAllowed() throws {
        let items = others + [key(agent), ["isAllowed": true, "location": "somewhere", "later": [1, 2]]]
        let off = try #require(MenuBarItems.setting(agent, allowed: false, in: items))
        #expect(same(off, others + [key(agent), ["isAllowed": false, "location": "somewhere", "later": [1, 2]]]))
    }

    @Test func putsTheOriginalBack() throws {
        for original in [others, others + [key(agent), ["isAllowed": true, "later": 3]]] {
            let entry = MenuBarItems.entry(for: agent, in: original) ?? []
            let off = try #require(MenuBarItems.setting(agent, allowed: false, in: original))
            #expect(same(MenuBarItems.restoring(entry, for: agent, in: off), original))
        }
    }

    @Test func refusesFormatsItDoesNotKnow() throws {
        #expect(MenuBarItems.setting(agent, allowed: false, in: [key(agent), "a string"]) == nil)
        #expect(MenuBarItems.decode(Data("nonsense".utf8)) == nil)
        #expect(MenuBarItems.decode(try #require(MenuBarItems.encode([key(agent)]))) == nil)
        #expect(MenuBarItems.restoring([1], for: agent, in: others) == nil)
        #expect(MenuBarItems.isAllowed(agent, in: []) == nil)
    }

    @Test func survivesSaving() throws {
        let data = try #require(MenuBarItems.encode(others))
        #expect(same(MenuBarItems.decode(data), others))
    }
}

struct ClientTests {
    @Test func findsAppsUsingTheOverrideNowOrBefore() throws {
        func app(_ key: String) -> [String: Any] { ["identityKey": key] }
        let state: [String: Any] = [
            "clients": [["client": app("bundle:com.example.now")], ["client": app("path:/usr/local/bin/tool")]],
            "usage": [["source": app("bundle:com.example.before"), "target": app("bundle:com.example.controlled")],
                      ["source": app("bundle:com.example.now"), "target": app("*allApps")], ["source": app("*allApps")]],
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0)
        #expect(OverrideSettings.clients(in: data) == ["com.example.now", "/usr/local/bin/tool", "com.example.before"])
        #expect(OverrideSettings.clients(in: nil).isEmpty)
        #expect(OverrideSettings.clients(in: Data("nonsense".utf8)).isEmpty)
    }
}

struct NudgeTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    private func nudges(_ nudges: inout Nudges, visible: Bool, from: Int, to: Int) -> [Int] {
        (from..<to).filter { nudges.isDue(symbolIsVisible: visible, at: start + Double($0)) }
    }

    @Test func triesLessAndLessOften() {
        var state = Nudges()
        #expect(nudges(&state, visible: true, from: 0, to: 80) == [2, 7, 17, 37, 77])
    }

    @Test func startsOverOnceTheSymbolStaysGone() {
        var state = Nudges()
        _ = nudges(&state, visible: true, from: 0, to: 80)
        #expect(nudges(&state, visible: false, from: 80, to: 145).isEmpty)
        #expect(nudges(&state, visible: true, from: 145, to: 150) == [147])
    }

    @Test func aShortGapDoesNotStartOver() {
        var state = Nudges()
        _ = nudges(&state, visible: true, from: 0, to: 20)
        _ = nudges(&state, visible: false, from: 20, to: 25)
        #expect(nudges(&state, visible: true, from: 25, to: 40) == [37])
    }
}

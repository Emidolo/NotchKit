import AppKit
import Carbon.HIToolbox
import Testing
@testable import NotchKit

@Test func widgetOrderSurvivesAddedAndRemovedWidgets() {
    let known = ["music", "converter", "youtube", "wallpaper", "keepAwake"]
    #expect(WidgetStore.resolve(saved: [], known: known) == known)
    #expect(WidgetStore.resolve(saved: ["keepAwake", "music"], known: known) == ["keepAwake", "music", "converter", "youtube", "wallpaper"])
    #expect(WidgetStore.resolve(saved: ["gone", "music", "music"], known: known) == known)
}

@MainActor @Test func everyRegisteredWidgetHasAUniqueId() {
    let ids = WidgetStore.registry.map(\.id)
    #expect(Set(ids).count == ids.count)
    #expect(WidgetStore.shared.all.count == ids.count)
}

private func key(_ characters: String, code: Int, _ flags: NSEvent.ModifierFlags) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                     characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(code))!
}

@Test func shortcutsNeedARealModifier() {
    let shortcut = Shortcut(event: key("n", code: kVK_ANSI_N, [.control, .option]))
    #expect(shortcut == .standard)
    #expect(Shortcut(event: key(" ", code: kVK_Space, [.command, .shift]))?.label == "⇧⌘Space")
    #expect(Shortcut(event: key("n", code: kVK_ANSI_N, [])) == nil)
    #expect(Shortcut(event: key("N", code: kVK_ANSI_N, [.shift])) == nil)
}

@MainActor @Test func hotKeyRegistersAndUnregisters() {
    #expect(HotKey.set(Shortcut(keyCode: UInt32(kVK_F19), modifiers: UInt32(controlKey | optionKey | shiftKey | cmdKey), label: "test")))
    #expect(HotKey.set(nil))
}

@MainActor @Test func homeOffersWhatWorksWithoutSetup() {
    #expect(WidgetStore.defaultHome(hasAgents: false) == ["youtube", "converter", "keepAwake", "calendar"])
    #expect(WidgetStore.defaultHome(hasAgents: true).count == WidgetStore.homeLimit)
    let ids = Set(WidgetStore.registry.map(\.id))
    #expect(WidgetStore.defaultHome(hasAgents: true).allSatisfy(ids.contains))
}

@Test func everySettingsPageLeadsBackToTheFirst() {
    for page in [SettingsPage.home, .position, .keepAwake, .keepAwakeAdvanced] {
        var step = page, hops = 0
        while let parent = step.parent, hops < 5 { step = parent; hops += 1 }
        #expect(step == .main)
    }
}

@Test func homeKeepsTheOrderOfPicking() {
    let order = ["music", "youtube", "converter", "keepAwake", "ask"]
    #expect(WidgetStore.placing("youtube", after: ["converter", "keepAwake"], in: order) == ["music", "converter", "keepAwake", "youtube", "ask"])
    #expect(WidgetStore.placing("ask", after: [], in: order) == ["music", "ask", "youtube", "converter", "keepAwake"])
}

@MainActor @Test func oldTyperSpeedsFindTheirTile() {
    #expect([5, 40, 60, 200].map(TyperView.nearest) == [15, 40, 40, 120])
}

@MainActor @Test func schoolModeOnlyOffersToolsThatExist() {
    let ids = Set(WidgetStore.registry.map(\.id))
    #expect(WidgetStore.school.allSatisfy(ids.contains) && WidgetStore.school.count > WidgetStore.homeLimit)
}

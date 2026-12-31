// LoopFollow
// LiveActivityLookSettings.swift

// Fork-only Live Activity settings: style, card color and the Slim options.
// LiveActivitySettingsView.swift only places these sections, so upstream
// changes there merge cleanly.

import Foundation // For what is outside the guard below, which a Mac builds too.

#if !targetEnvironment(macCatalyst)

    import SwiftUI

    /// Style, card color, CarPlay and the watch Smart Stack, and, for Slim, its slots, graphs and clock.
    struct LiveActivityLookSections: View {
        @AppStorage(LAAppGroupSettings.SlimKeys.style, store: LAAppGroupSettings.slimStore)
        private var style: LiveActivityStyle = .standard

        @State private var cardColor: Bool = LAAppGroupSettings.cardColor()
        @State private var slimLockScreenSlots: [SlimSlotOption] = LAAppGroupSettings.slimLockScreenSlots()
        @State private var slimDynamicIslandSlots: [SlimSlotOption] = LAAppGroupSettings.slimDynamicIslandSlots()
        @State private var slimClock24h: Bool = LAAppGroupSettings.slimClock24h()
        @State private var lockScreenGraph: Bool = LAAppGroupSettings.lockScreenGraph()
        @State private var islandGraph: Bool = LAAppGroupSettings.islandGraph()
        @State private var slimCompactArrow: Bool = LAAppGroupSettings.slimCompactArrow()
        @State private var carPlayGraph: Bool = LAAppGroupSettings.carPlayGraph()
        /// The watch face's large complication without the grid slots under it.
        @AppStorage(WatchComplicationLook.simpleKey, store: LAAppGroupSettings.slimStore)
        private var watchFaceSimple = false

        private let slimLockScreenLabels = ["Next to arrow", "Far right, large", "Right, small top", "Right, small bottom"]
        private let slimDynamicIslandLabels = ["Left, after BG", "Right, first", "Right, second"]

        private var styleNote: String {
            switch style {
            case .standard:
                "Large BG with a grid of four values."
            case .slim:
                "One row on the lock screen. Pick the data for each spot below."
            case .horizon:
                "Standard, with the road of the Horizon Home in the graph's place: the last three hours behind the marker, "
                    + "and a dashed line ahead that points at the eventual BG. The road shows whether Graph is on or off."
            }
        }

        var body: some View {
            Section(
                header: Text("Style"),
                footer: Text(styleNote
                    + " The Dynamic Island, CarPlay and the watch Smart Stack are the same with any style.")
            ) {
                Picker("Style", selection: $style) {
                    ForEach(LiveActivityStyle.allCases, id: \.self) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: style) { _ in
                    refresh("style changed")
                }
            }

            Section(
                header: Text("Lock Screen"),
                footer: Text("BG color uses LoopFollow's colors: the Dynamic BG Color scale when it is on in General settings, otherwise green, yellow and red. Off keeps the card dark. Graph is the watch complication's, over the last 3 hours.")
            ) {
                Picker("Card color", selection: setting($cardColor, LAAppGroupSettings.setCardColor, "card color changed")) {
                    Text("Off").tag(false)
                    Text("BG color").tag(true)
                }
                Toggle("Graph", isOn: setting($lockScreenGraph, LAAppGroupSettings.setLockScreenGraph, "graph changed"))
            }

            Section(
                header: Text(style == .slim ? "Slim Slots - Lock Screen" : "Slots - Expanded Dynamic Island"),
                footer: Text(style == .slim
                    ? "The expanded Dynamic Island (long-press) shows the same data: the top row, then the bottom bar. So do CarPlay and the watch Smart Stack."
                    : "Long-press the island to see it: the top row, then the bottom bar. The Slim lock screen, CarPlay and the watch Smart Stack use these too.")
            ) {
                ForEach(0 ..< slimLockScreenSlots.count, id: \.self) { index in
                    slimPicker(slimLockScreenLabels[index], selection: Binding(
                        get: { slimLockScreenSlots[index] },
                        set: { newValue in
                            slimLockScreenSlots[index] = newValue
                            LAAppGroupSettings.setSlimLockScreenSlots(slimLockScreenSlots)
                            refresh("slim slots changed")
                        }
                    ))
                }
            }

            Section(
                header: Text("Expanded Dynamic Island"),
                footer: Text("Long-press the island to see it. Graph is the watch complication's, over the last 3 hours."
                    + " The bottom bar shows the profile name, or the override in purple while one is on.")
            ) {
                Toggle("Graph", isOn: setting($islandGraph, LAAppGroupSettings.setIslandGraph, "island graph changed"))
            }

            Section(
                header: Text("Slots - Dynamic Island"),
                footer: Text("Shown when LoopFollow is the only Live Activity running. The arrow is hidden when BG, arrow and value don't fit.")
            ) {
                Toggle("Arrow after BG", isOn: setting($slimCompactArrow, LAAppGroupSettings.setSlimCompactArrow, "slim arrow changed"))
                ForEach(0 ..< slimDynamicIslandSlots.count, id: \.self) { index in
                    slimPicker(slimDynamicIslandLabels[index], selection: Binding(
                        get: { slimDynamicIslandSlots[index] },
                        set: { newValue in
                            slimDynamicIslandSlots[index] = newValue
                            LAAppGroupSettings.setSlimDynamicIslandSlots(slimDynamicIslandSlots)
                            refresh("slim slots changed")
                        }
                    ))
                }
            }

            Section(
                header: Text("CarPlay and Watch"),
                footer: Text("Shown on the CarPlay Dashboard and in the watch Smart Stack, the same with any style:"
                    + " BG, arrow and the Next to arrow slot on top, the other slots under them, as large as"
                    + " the space allows, in the card color. The slots are set in "
                    + (style == .slim ? "Slim Slots - Lock Screen." : "Slots - Expanded Dynamic Island.")
                    + " Graph draws behind it in BG colors, over the last 3 hours.")
            ) {
                Toggle("Graph", isOn: setting($carPlayGraph, LAAppGroupSettings.setCarPlayGraph, "carplay graph changed"))
            }

            Section(
                header: Text("Watch Face"),
                footer: Text(watchFaceSimple
                    ? "The large complication shows BG, arrow, delta and the graph at their full size."
                    : "The large complication shows the first three Grid Slots - Live Activity in chips under a smaller BG and graph."
                        + " Slots the watch cannot read for itself are left out.")
            ) {
                Picker("Large complication", selection: $watchFaceSimple) {
                    Text("With grid slots").tag(false)
                    Text("Simple").tag(true)
                }
                .onChange(of: watchFaceSimple) { _ in
                    PhoneSessionManager.shared.sendConfig()
                }
            }

            Section(footer: Text("Used by Time of last reading. Time until next reading counts down from 5:00 after each reading.")) {
                Picker("Clock", selection: setting($slimClock24h, LAAppGroupSettings.setSlimClock24h, "slim clock changed")) {
                    Text("12-hour").tag(false)
                    Text("24-hour").tag(true)
                }
            }
        }

        /// A binding that saves the new value to the App Group and re-renders the Live Activity.
        private func setting<Value>(_ state: Binding<Value>, _ save: @escaping (Value) -> Void,
                                    _ reason: String) -> Binding<Value>
        {
            Binding(
                get: { state.wrappedValue },
                set: { newValue in
                    state.wrappedValue = newValue
                    save(newValue)
                    refresh(reason)
                }
            )
        }

        private func refresh(_ reason: String) {
            // With LF Hub, the app does not draw the activity on a refresh unless it has a
            // newer reading, so the change would wait for the hub's next update.
            HubLiveActivityRepair.redraw()
            LiveActivityManager.shared.refreshFromCurrentState(reason: reason)
        }

        private func slimPicker(_ label: String, selection: Binding<SlimSlotOption>) -> some View {
            Picker(label, selection: selection) {
                ForEach(SlimSlotOption.allOptions, id: \.self) { option in
                    Text(option.displayName).tag(option)
                }
            }
        }
    }

    extension View {
        /// Hides a Standard-only settings section while the Slim style is selected.
        func liveActivityStandardOnly() -> some View {
            modifier(LiveActivityStandardOnly())
        }

        /// Hides a settings section that changes nothing here: CarPlay and the watch
        /// Smart Stack have one layout for both styles.
        func liveActivityNotUsed() -> some View {
            EmptyView()
        }
    }

    private struct LiveActivityStandardOnly: ViewModifier {
        @AppStorage(LAAppGroupSettings.SlimKeys.style, store: LAAppGroupSettings.slimStore)
        private var style: LiveActivityStyle = .standard

        @ViewBuilder
        func body(content: Content) -> some View {
            if style.usesStandardCard {
                content
            }
        }
    }
#endif

/// The look of the watch face's large complication, chosen on the iPhone and sent to its watch.
enum WatchComplicationLook {
    static let simpleKey = "watch.complicationSimple"

    /// As it was before the chips: BG and graph at full size, nothing under them.
    static var simple: Bool {
        UserDefaults(suiteName: AppGroupID.current())?.bool(forKey: simpleKey) ?? false
    }
}

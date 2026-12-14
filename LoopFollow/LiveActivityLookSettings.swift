// LoopFollow
// LiveActivityLookSettings.swift

// Fork-only Live Activity settings: style, card color and the Slim options.
// LiveActivitySettingsView.swift only places these sections, so upstream
// changes there merge cleanly.

#if !targetEnvironment(macCatalyst)

    import SwiftUI

    /// Style, card color and, for Slim, its slots, graphs and clock.
    struct LiveActivityLookSections: View {
        @AppStorage(LAAppGroupSettings.SlimKeys.style, store: LAAppGroupSettings.slimStore)
        private var style: LiveActivityStyle = .standard

        @State private var cardColor: Bool = LAAppGroupSettings.cardColor()
        @State private var slimLockScreenSlots: [SlimSlotOption] = LAAppGroupSettings.slimLockScreenSlots()
        @State private var slimDynamicIslandSlots: [SlimSlotOption] = LAAppGroupSettings.slimDynamicIslandSlots()
        @State private var slimClock24h: Bool = LAAppGroupSettings.slimClock24h()
        @State private var lockScreenGraph: Bool = LAAppGroupSettings.lockScreenGraph()
        @State private var islandGraphStyle: IslandGraphStyle = LAAppGroupSettings.islandGraphStyle()
        @State private var slimCompactArrow: Bool = LAAppGroupSettings.slimCompactArrow()
        @State private var slimIslandLabel: String = LAAppGroupSettings.slimIslandLabel()

        private let slimLockScreenLabels = ["Next to arrow", "Top right", "Bottom right, first", "Bottom right, second"]
        private let slimDynamicIslandLabels = ["Left, after BG", "Right, first", "Right, second"]

        var body: some View {
            Section(
                header: Text("Style"),
                footer: Text(style == .slim
                    ? "One row on the lock screen. Pick the data for each spot below."
                    : "Large BG with a grid of four values.")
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

            if style == .slim {
                Section(
                    header: Text("Slim Slots - Lock Screen"),
                    footer: Text("The expanded Dynamic Island (long-press) shows the same data: the top row, then the bottom bar.")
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
            }

            Section(
                header: Text("Expanded Dynamic Island"),
                footer: Text("Long-press the island to see it. LoopFollow draws the watch complication's graph over the last 3 hours. Sweet Dreams draws a blue line over the last 25 minutes."
                    + (style == .slim ? " Clear the bar label to hide it." : ""))
            ) {
                Picker("Graph", selection: setting($islandGraphStyle, LAAppGroupSettings.setIslandGraphStyle, "island graph changed")) {
                    ForEach(IslandGraphStyle.allCases, id: \.self) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                if style == .slim {
                    HStack {
                        Text("Bar label")
                        Spacer()
                        TextField(LAAppGroupSettings.defaultSlimIslandLabel,
                                  text: setting($slimIslandLabel, LAAppGroupSettings.setSlimIslandLabel, "slim label changed"))
                            .multilineTextAlignment(.trailing)
                    }
                }
            }

            if style == .slim {
                Section(
                    header: Text("Slim Slots - Dynamic Island"),
                    footer: Text("Shown when LoopFollow is the only Live Activity running. The left side shrinks to fit when BG, arrow and value run wide.")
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

                Section(footer: Text("Used by Time of last reading. Time until next reading counts down from 5:00 after each reading.")) {
                    Picker("Clock", selection: setting($slimClock24h, LAAppGroupSettings.setSlimClock24h, "slim clock changed")) {
                        Text("12-hour").tag(false)
                        Text("24-hour").tag(true)
                    }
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
    }

    private struct LiveActivityStandardOnly: ViewModifier {
        @AppStorage(LAAppGroupSettings.SlimKeys.style, store: LAAppGroupSettings.slimStore)
        private var style: LiveActivityStyle = .standard

        @ViewBuilder
        func body(content: Content) -> some View {
            if style == .standard {
                content
            }
        }
    }
#endif

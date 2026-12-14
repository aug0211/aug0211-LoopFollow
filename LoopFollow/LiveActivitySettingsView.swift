// LoopFollow
// LiveActivitySettingsView.swift

#if !targetEnvironment(macCatalyst)

    import SwiftUI

    struct LiveActivitySettingsView: View {
        @State private var laEnabled: Bool = Storage.shared.laEnabled.value
        @State private var restartConfirmed = false
        @State private var slots: [LiveActivitySlotOption] = LAAppGroupSettings.slots()
        @State private var smallWidgetSlot: LiveActivitySlotOption = LAAppGroupSettings.smallWidgetSlot()
        @State private var keyId: String = Storage.shared.lfKeyId.value
        @State private var apnsKey: String = Storage.shared.lfApnsKey.value
        @State private var style: LiveActivityStyle = LAAppGroupSettings.style()
        @State private var slimLockScreenSlots: [SlimSlotOption] = LAAppGroupSettings.slimLockScreenSlots()
        @State private var slimDynamicIslandSlots: [SlimSlotOption] = LAAppGroupSettings.slimDynamicIslandSlots()
        @State private var slimClock24h: Bool = LAAppGroupSettings.slimClock24h()
        @State private var slimCardColor: Bool = LAAppGroupSettings.slimCardColor()
        @State private var slimLockScreenGraph: Bool = LAAppGroupSettings.slimLockScreenGraph()
        @State private var slimIslandGraphStyle: SlimGraphStyle = LAAppGroupSettings.slimIslandGraphStyle()
        @State private var slimIslandLabel: String = LAAppGroupSettings.slimIslandLabel()

        private let slotLabels = ["Top left", "Top right", "Bottom left", "Bottom right"]
        private let slimLockScreenLabels = ["Next to arrow", "Top right", "Bottom right, first", "Bottom right, second"]
        private let slimDynamicIslandLabels = ["Left, after BG", "Right, first", "Right, second"]

        /// This app's own APN key, or in Hub mode the key an admin shares through LF Hub,
        /// with which the hub updates the Live Activity.
        private var apnsConfigured: Bool {
            APNsCredentialValidator.isFullyConfigured(keyId: keyId, apnsKey: apnsKey)
                || HubClient.shared.liveActivityUsesSharedKey
        }

        var body: some View {
            Form {
                Section(
                    header: Text("Live Activity"),
                    footer: Text("Live Activity updates require APNs credentials. Configure them in Settings → APN.")
                ) {
                    Toggle("Enable Live Activity", isOn: $laEnabled)
                }

                if laEnabled {
                    if !apnsConfigured {
                        Section {
                            Label {
                                Text("APNs credentials are missing or invalid — Live Activity updates will not work. Open Settings → APN to fix.")
                                    .font(.callout)
                            } icon: {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundColor(.orange)
                            }
                        }
                    }

                    Section {
                        Button(restartConfirmed ? "Live Activity Restarted" : "Restart Live Activity") {
                            LiveActivityManager.shared.forceRestart()
                            restartConfirmed = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                restartConfirmed = false
                            }
                        }
                        .disabled(restartConfirmed)
                    }
                }

                Section(
                    header: Text("Style"),
                    footer: Text(style == .slim
                        ? "One row on the lock screen. Pick the data for each spot below."
                        : "Large BG with a grid of four values.")
                ) {
                    Picker("Style", selection: Binding(
                        get: { style },
                        set: { newValue in
                            style = newValue
                            LAAppGroupSettings.setStyle(newValue)
                            LiveActivityManager.shared.refreshFromCurrentState(reason: "style changed")
                        }
                    )) {
                        ForEach(LiveActivityStyle.allCases, id: \.self) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if style == .slim {
                    Section(
                        header: Text("Slim Lock Screen"),
                        footer: Text("Color uses LoopFollow's BG colors: dynamic when Dynamic BG Color is on in General settings, otherwise green, yellow and red. The graph is the watch complication's, between the left values and the right column.")
                    ) {
                        Picker("Card color", selection: Binding(
                            get: { slimCardColor },
                            set: { newValue in
                                slimCardColor = newValue
                                LAAppGroupSettings.setSlimCardColor(newValue)
                                LiveActivityManager.shared.refreshFromCurrentState(reason: "slim card color changed")
                            }
                        )) {
                            Text("Off").tag(false)
                            Text("BG color").tag(true)
                        }
                        Toggle("Graph", isOn: Binding(
                            get: { slimLockScreenGraph },
                            set: { newValue in
                                slimLockScreenGraph = newValue
                                LAAppGroupSettings.setSlimLockScreenGraph(newValue)
                                LiveActivityManager.shared.refreshFromCurrentState(reason: "slim graph changed")
                            }
                        ))
                    }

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
                                    LiveActivityManager.shared.refreshFromCurrentState(reason: "slim slots changed")
                                }
                            ))
                        }
                    }

                    Section(
                        header: Text("Slim Expanded Dynamic Island"),
                        footer: Text("LoopFollow draws the watch complication's graph over 3 hours. Sweet Dreams draws a blue line over 25 minutes. Clear the label to hide it.")
                    ) {
                        Picker("Graph", selection: Binding(
                            get: { slimIslandGraphStyle },
                            set: { newValue in
                                slimIslandGraphStyle = newValue
                                LAAppGroupSettings.setSlimIslandGraphStyle(newValue)
                                LiveActivityManager.shared.refreshFromCurrentState(reason: "slim graph style changed")
                            }
                        )) {
                            ForEach(SlimGraphStyle.allCases, id: \.self) { option in
                                Text(option.displayName).tag(option)
                            }
                        }
                        HStack {
                            Text("Bar label")
                            Spacer()
                            TextField(LAAppGroupSettings.defaultSlimIslandLabel, text: Binding(
                                get: { slimIslandLabel },
                                set: { newValue in
                                    slimIslandLabel = newValue
                                    LAAppGroupSettings.setSlimIslandLabel(newValue)
                                    LiveActivityManager.shared.refreshFromCurrentState(reason: "slim label changed")
                                }
                            ))
                            .multilineTextAlignment(.trailing)
                        }
                    }

                    Section(
                        header: Text("Slim Slots - Dynamic Island"),
                        footer: Text("Shown when LoopFollow is the only Live Activity running.")
                    ) {
                        ForEach(0 ..< slimDynamicIslandSlots.count, id: \.self) { index in
                            slimPicker(slimDynamicIslandLabels[index], selection: Binding(
                                get: { slimDynamicIslandSlots[index] },
                                set: { newValue in
                                    slimDynamicIslandSlots[index] = newValue
                                    LAAppGroupSettings.setSlimDynamicIslandSlots(slimDynamicIslandSlots)
                                    LiveActivityManager.shared.refreshFromCurrentState(reason: "slim slots changed")
                                }
                            ))
                        }
                    }

                    Section(footer: Text("Used by Time of last reading. Time until next reading counts down from 5:00 after each reading.")) {
                        Picker("Clock", selection: Binding(
                            get: { slimClock24h },
                            set: { newValue in
                                slimClock24h = newValue
                                LAAppGroupSettings.setSlimClock24h(newValue)
                                LiveActivityManager.shared.refreshFromCurrentState(reason: "slim clock changed")
                            }
                        )) {
                            Text("12-hour").tag(false)
                            Text("24-hour").tag(true)
                        }
                    }
                } else {
                    Section(header: Text("Grid Slots - Live Activity")) {
                        ForEach(0 ..< 4, id: \.self) { index in
                            Picker(slotLabels[index], selection: Binding(
                                get: { slots[index] },
                                set: { selectSlot($0, at: index) }
                            )) {
                                ForEach(LiveActivitySlotOption.gridCases, id: \.self) { option in
                                    Text(option.displayName).tag(option)
                                }
                            }
                        }
                    }
                }

                Section(header: Text("Grid Slot - CarPlay / Watch")) {
                    Picker("Right slot", selection: Binding(
                        get: { smallWidgetSlot },
                        set: { newValue in
                            smallWidgetSlot = newValue
                            LAAppGroupSettings.setSmallWidgetSlot(newValue)
                            LiveActivityManager.shared.refreshFromCurrentState(reason: "small widget slot changed")
                        }
                    )) {
                        ForEach(LiveActivitySlotOption.allCases, id: \.self) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                }
            }
            .onReceive(Storage.shared.laEnabled.$value) { newValue in
                if newValue != laEnabled { laEnabled = newValue }
            }
            .onReceive(Storage.shared.lfKeyId.$value) { newValue in
                if newValue != keyId { keyId = newValue }
            }
            .onReceive(Storage.shared.lfApnsKey.$value) { newValue in
                if newValue != apnsKey { apnsKey = newValue }
            }
            .onChange(of: laEnabled) { newValue in
                Storage.shared.laEnabled.value = newValue
                if newValue {
                    LiveActivityManager.shared.forceRestart()
                } else {
                    LiveActivityManager.shared.end(dismissalPolicy: .immediate)
                }
            }
            .preferredColorScheme(Storage.shared.appearanceMode.value.colorScheme)
            .navigationTitle("Live Activity")
            .navigationBarTitleDisplayMode(.inline)
        }

        private func slimPicker(_ label: String, selection: Binding<SlimSlotOption>) -> some View {
            Picker(label, selection: selection) {
                ForEach(SlimSlotOption.allOptions, id: \.self) { option in
                    Text(option.displayName).tag(option)
                }
            }
        }

        /// Selects an option for the given slot index, enforcing uniqueness:
        /// if the chosen option is already in another slot, that slot is cleared to `.none`.
        private func selectSlot(_ option: LiveActivitySlotOption, at index: Int) {
            if option != .none {
                for i in 0 ..< slots.count where i != index && slots[i] == option {
                    slots[i] = .none
                }
            }
            slots[index] = option
            LAAppGroupSettings.setSlots(slots)
            LiveActivityManager.shared.refreshFromCurrentState(reason: "slot config changed")
        }
    }
#endif

// LoopFollow
// HorizonHomeView.swift

import SwiftUI

/// The Horizon Home: the tunnel with the reading over it, and under it every row of the
/// information table and the statistics, the same values the Classic Home shows.
struct HorizonHomeView: View {
    let chartModel: BGChartModel
    @ObservedObject var infoManager: InfoManager
    @ObservedObject var statsModel: StatsDisplayModel
    var onRefresh: (() -> Void)?
    var onStatsTap: (() -> Void)?

    @ObservedObject private var showStats = Storage.shared.showStats
    @ObservedObject private var showTIRBand = Storage.shared.showTIRBand
    @ObservedObject private var hideInfoTable = Storage.shared.hideInfoTable
    @ObservedObject private var url = Storage.shared.url

    @State private var showGarage = false
    @State private var showNight = false
    /// Looking back: hold on the tunnel, then slide.
    @StateObject private var rewind = HorizonRewind()
    /// True while a finger is on the tunnel; falls back when the touch ends or is taken away.
    @GestureState private var pressing = false
    @Environment(\.scenePhase) private var scenePhase

    private let palette = HorizonPalette.day

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 0) {
                    HorizonHeader(palette: palette)
                    HorizonRuleTape(model: chartModel)
                    scene(width: geo.size.width)
                        .frame(height: sceneHeight(available: geo.size.height))
                    HorizonButtonRow(palette: palette, showGarage: $showGarage, showNight: $showNight)
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                    if !url.value.isEmpty, !hideInfoTable.value {
                        HorizonInfoGrid(infoManager: infoManager, palette: palette)
                            .padding(.horizontal, 16)
                            .padding(.top, 10)
                    }
                    if showStats.value {
                        Group {
                            if showTIRBand.value {
                                TIRBandView(model: statsModel, onTap: onStatsTap)
                            } else {
                                StatsDisplayView(model: statsModel, onTap: onStatsTap)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.top, 10)
                    }
                    Spacer(minLength: 12)
                }
            }
            .refreshable { onRefresh?() }
            // The page stays put while the finger moves through time.
            .scrollDisabled(rewind.isHeld)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { rewind.end() }
        }
        .onDisappear { rewind.end() }
        .background(palette.ground.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .sheet(isPresented: $showGarage) {
            GarageView()
        }
        .fullScreenCover(isPresented: $showNight) {
            HorizonNightView(model: chartModel)
        }
    }

    /// The tunnel takes a little over half the screen, within limits that keep it readable.
    private func sceneHeight(available: CGFloat) -> CGFloat {
        min(max(available * 0.56, 300), 480)
    }

    private func scene(width: CGFloat) -> some View {
        ZStack(alignment: .top) {
            HorizonSceneView(model: chartModel, palette: palette, rewind: rewind.date)
            // The reading stays readable over the far end of the tunnel.
            LinearGradient(
                colors: [palette.ground, palette.ground.opacity(0.85), palette.ground.opacity(0)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 124)
            .allowsHitTesting(false)
            HStack(alignment: .top, spacing: 8) {
                HorizonReading(palette: palette)
                Spacer(minLength: 0)
                if !rewind.isHeld {
                    VStack(alignment: .trailing, spacing: 3) {
                        HorizonRearView(model: chartModel, palette: palette)
                            .frame(width: 108, height: 44)
                            .padding(4)
                            .background(RoundedRectangle(cornerRadius: 8).fill(palette.flag.opacity(0.85)))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.rule, lineWidth: 1))
                        Text("REAR VIEW · 3 H")
                            .font(HorizonFont.mono(9))
                            .foregroundColor(palette.dim)
                        Text("HOLD TO REWIND")
                            .font(HorizonFont.mono(8))
                            .foregroundColor(palette.dim.opacity(0.8))
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 2)
            VStack {
                Spacer()
                if rewind.isHeld {
                    HorizonRewindStrip(rewind: rewind, model: chartModel, palette: palette)
                        .padding(.bottom, 6)
                } else {
                    HorizonLegend(model: chartModel, palette: palette)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 6)
                }
            }
        }
        .clipped()
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    rewind.touch(x: value.location.x, moved: value.translation, width: width, model: chartModel)
                }
                .onEnded { _ in rewind.end() }
                .updating($pressing) { _, state, _ in state = true }
        )
        .onChange(of: pressing) { _, down in
            if !down { rewind.end() }
        }
        .accessibilityAction(named: "Back five minutes") { rewind.step(-1, model: chartModel) }
        .accessibilityAction(named: "Forward five minutes") { rewind.step(1, model: chartModel) }
        .accessibilityAction(named: "Back to now") { rewind.end() }
    }
}

/// Where the data comes from, and how old it is.
private struct HorizonHeader: View {
    let palette: HorizonPalette
    @ObservedObject private var serverText = Observable.shared.serverText
    @ObservedObject private var minAgoText = Observable.shared.minAgoText
    @ObservedObject private var retro = RetroSelection.shared

    var body: some View {
        HStack(spacing: 6) {
            HubIndicator()
                .font(.system(size: 11))
            Text(serverText.value.uppercased())
                .foregroundColor(palette.text)
            Spacer()
            if let past = retro.snapshot {
                Text("LOOKING BACK · " + past.timeText.uppercased())
                    .foregroundColor(palette.text)
            } else {
                Text(minAgoText.value.uppercased())
                    .foregroundColor(palette.dim)
            }
        }
        .font(HorizonFont.mono(10))
        .lineLimit(1)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }
}

/// The reading: the number, its trend and change, and the loop's line under it.
private struct HorizonReading: View {
    let palette: HorizonPalette
    @ObservedObject private var bgText = Observable.shared.bgText
    @ObservedObject private var bgTextColor = Observable.shared.bgTextColor
    @ObservedObject private var bgStale = Observable.shared.bgStale
    @ObservedObject private var directionText = Observable.shared.directionText
    @ObservedObject private var deltaText = Observable.shared.deltaText
    @ObservedObject private var loopStatusText = Observable.shared.loopStatusText
    @ObservedObject private var loopStatusColor = Observable.shared.loopStatusColor
    @ObservedObject private var predictionText = Observable.shared.predictionText
    @ObservedObject private var predictionColor = Observable.shared.predictionColor
    @ObservedObject private var isNotLooping = Observable.shared.isNotLooping
    @ObservedObject private var cgmSensorState = Observable.shared.cgmSensorState
    /// The values at a past time while looking back, as the Classic Home shows them.
    @ObservedObject private var retro = RetroSelection.shared

    var body: some View {
        let past = retro.snapshot
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(past?.bgText ?? bgText.value)
                    .font(.system(size: 74, weight: .light, design: .rounded))
                    .foregroundColor(past?.bgColor ?? bgTextColor.value)
                    .strikethrough(past == nil && bgStale.value, color: .red)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(past?.directionText ?? directionText.value)
                    .font(.system(size: 30, weight: .regular))
                    .foregroundColor(palette.text)
                Text(past?.deltaText ?? deltaText.value)
                    .font(.system(size: 24, weight: .regular, design: .rounded))
                    .foregroundColor(palette.text)
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { BGCheckEntryPresenter.shared.open() }
            .accessibilityAction(named: "Log a fingerstick") { BGCheckEntryPresenter.shared.open() }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { BGCheckEntryPresenter.shared.trendBottom = $0 }

            HStack(spacing: 6) {
                if let past {
                    Text(past.timeText.uppercased())
                        .foregroundColor(.black)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 3).fill(palette.text))
                    Text(past.predictionText)
                        .foregroundColor(past.predictionColor)
                } else {
                    Text(loopStatusText.value)
                        .foregroundColor(loopStatusColor.value)
                    if !isNotLooping.value {
                        Text(predictionText.value)
                            .foregroundColor(predictionColor.value)
                    }
                }
            }
            .font(HorizonFont.mono(11, .medium))
            .lineLimit(1)

            if let state = cgmSensorState.value {
                Text("CGM: \(state.summary)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.orange)
            }
            RawBGUnavailableNote()
        }
    }
}

/// A band under the header while an override or a temp target runs: what, and until when.
private struct HorizonRuleTape: View {
    let model: BGChartModel
    @ObservedObject private var overrideName = Observable.shared.override
    @ObservedObject private var overrideEndAt = Observable.shared.overrideEndAt
    @ObservedObject private var tempTarget = Observable.shared.tempTarget
    @ObservedObject private var tempTargetEndAt = Observable.shared.tempTargetEndAt

    var body: some View {
        VStack(spacing: 2) {
            if let name = overrideName.value {
                tape(
                    left: "OVERRIDE ON · " + name.uppercased(),
                    right: endText(overrideEndAt.value),
                    color: model.overrideColor
                )
            }
            if let target = tempTarget.value {
                tape(
                    left: "TEMP TARGET " + Localizer.formatQuantity(target),
                    right: endText(tempTargetEndAt.value),
                    color: model.tempTargetColor
                )
            }
        }
    }

    private func endText(_ end: TimeInterval?) -> String {
        guard let end else { return "" }
        let date = Date(timeIntervalSince1970: end)
        let minutes = Int((date.timeIntervalSinceNow / 60).rounded())
        if minutes <= 0 { return "" }
        return "ENDS " + HorizonFormat.clock(date) + " · \(minutes) MIN"
    }

    private func tape(left: String, right: String, color: Color) -> some View {
        HStack {
            Text(left)
            Spacer()
            Text(right)
        }
        .font(HorizonFont.mono(10.5, .bold))
        .foregroundColor(.black)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 12)
        .frame(height: 22)
        .background(color)
        .accessibilityElement(children: .combine)
    }
}

/// What the lines in the tunnel are.
private struct HorizonLegend: View {
    @ObservedObject var model: BGChartModel
    let palette: HorizonPalette

    var body: some View {
        HStack(spacing: 10) {
            item("LOOP'S PATH", palette.mint)
            if !model.iobPrediction.isEmpty { item("IOB", palette.insulin) }
            if !model.cobPrediction.isEmpty { item("COB", palette.carb) }
            if !model.uamPrediction.isEmpty { item("UAM", palette.uam) }
            if !model.ztPrediction.isEmpty { item("ZT", palette.zt) }
            Spacer(minLength: 0)
        }
        .font(HorizonFont.mono(9))
        .foregroundColor(palette.dim)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 7).fill(palette.ground.opacity(0.78)))
        .accessibilityHidden(true)
    }

    private func item(_ name: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(color)
                .frame(width: 8, height: 8)
            Text(name)
        }
    }
}

/// Night, Remote and the Garage.
private struct HorizonButtonRow: View {
    let palette: HorizonPalette
    @Binding var showGarage: Bool
    @Binding var showNight: Bool

    private var remoteTab: Int? {
        Array(Storage.shared.orderedTabBarItems().prefix(4)).firstIndex(of: .remote)
    }

    var body: some View {
        HStack(spacing: 8) {
            button("Night", "moon") { showNight = true }
            if let remoteTab {
                button("Remote", "bolt") { Observable.shared.selectedTabIndex.value = remoteTab }
            }
            button("Garage", "car.side") { showGarage = true }
        }
    }

    private func button(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                Text(title)
                    .font(.system(size: 15, weight: .medium))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .foregroundColor(palette.text)
            .background(RoundedRectangle(cornerRadius: 22).stroke(palette.rule, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Every row the information table is set to show, three across.
private struct HorizonInfoGrid: View {
    @ObservedObject var infoManager: InfoManager
    let palette: HorizonPalette
    @ObservedObject private var retro = RetroSelection.shared

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    /// A row's value: at the time looked at while looking back, and a dash where none is known.
    private func value(_ row: InfoData) -> String {
        if let past = retro.snapshot {
            return InfoType(rawValue: row.id).flatMap { past.rows[$0] }?.value ?? ""
        }
        return row.value
    }

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
            ForEach(infoManager.visibleRows) { row in
                let shown = value(row)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name.uppercased())
                        .font(HorizonFont.mono(9))
                        .foregroundColor(palette.dim)
                    Text(shown.isEmpty ? "–" : shown)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(palette.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.top, 10)
        .overlay(alignment: .top) {
            Rectangle().fill(palette.rule).frame(height: 1)
        }
    }
}

/// A dark, red-only display for the bedside: the reading large, and the road under it.
struct HorizonNightView: View {
    @ObservedObject var model: BGChartModel
    @Environment(\.dismiss) private var dismiss

    @ObservedObject private var bgText = Observable.shared.bgText
    @ObservedObject private var bgStale = Observable.shared.bgStale
    @ObservedObject private var directionText = Observable.shared.directionText
    @ObservedObject private var deltaText = Observable.shared.deltaText
    @ObservedObject private var minAgoText = Observable.shared.minAgoText

    private let palette = HorizonPalette.night

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                TimelineView(.periodic(from: Date(), by: 20)) { timeline in
                    Text(HorizonFormat.clock(timeline.date))
                        .font(.system(size: 22, weight: .regular, design: .rounded))
                        .foregroundColor(palette.dim)
                }
                .padding(.top, 24)
                Text(bgText.value)
                    .font(.system(size: 150, weight: .light, design: .rounded))
                    .foregroundColor(palette.text)
                    .strikethrough(bgStale.value, color: palette.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .padding(.horizontal, 16)
                HStack(spacing: 12) {
                    Text(directionText.value)
                    Text(deltaText.value)
                }
                .font(.system(size: 40, weight: .regular, design: .rounded))
                .foregroundColor(palette.text)
                Text(minAgoText.value.uppercased())
                    .font(HorizonFont.mono(12))
                    .foregroundColor(palette.dim)
                    .padding(.top, 6)
                HorizonSceneView(model: model, palette: palette, showLabels: false, centerYFraction: 0.5)
                    .frame(maxHeight: 320)
                    .padding(.top, 8)
                Spacer(minLength: 0)
                Text("TAP TO CLOSE")
                    .font(HorizonFont.mono(10))
                    .foregroundColor(palette.dim.opacity(0.7))
                    .padding(.bottom, 16)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { dismiss() }
        .accessibilityAction(named: "Close") { dismiss() }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .environment(\.colorScheme, .dark)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = Storage.shared.screenlockSwitchState.value }
    }
}

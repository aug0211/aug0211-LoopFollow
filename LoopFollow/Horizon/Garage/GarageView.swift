// LoopFollow
// GarageView.swift

import SwiftUI
import UIKit

/// The Garage: pick a car, build it in 3D, and drive it on the Horizon Home in place of the
/// arrow. A bonus for the fun of it: every part is cosmetic and nothing has to be earned.
struct GarageView: View {
    @Environment(\.dismiss) private var dismiss

    @StateObject private var controller = GarageSceneController()
    @State private var build: GarageBuild = HorizonSettings.build.value
    @State private var category: Category = .car
    @State private var pickingPaint = false
    @State private var note: String?

    private let palette = HorizonPalette.day

    enum Category: String, CaseIterable, Identifiable {
        case car
        case paint
        case wheels
        case stance
        case aero
        case credits

        var id: String { rawValue }

        var title: String {
            switch self {
            case .car: return "Car"
            case .paint: return "Paint"
            case .wheels: return "Wheels"
            case .stance: return "Stance"
            case .aero: return "Aero"
            case .credits: return "Credits"
            }
        }

        var symbol: String {
            switch self {
            case .car: return "car.side"
            case .paint: return "drop"
            case .wheels: return "circle.circle"
            case .stance: return "arrow.up.and.down"
            case .aero: return "wind"
            case .credits: return "info.circle"
            }
        }
    }

    private var car: GarageCar { GarageCatalog.car(build.carID) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                stage
                rail
                ScrollView {
                    panel
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                }
                footer
            }
            .background(palette.ground.ignoresSafeArea())
            .navigationTitle("Garage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .onAppear {
            controller.load(car)
            controller.apply(build)
        }
        .onChange(of: build) { newBuild in
            if controller.car?.id != newBuild.carID {
                controller.load(GarageCatalog.car(newBuild.carID))
            }
            controller.apply(newBuild)
        }
    }

    // MARK: - Pieces

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text((car.year + " · " + car.make).uppercased())
                .font(HorizonFont.mono(10))
                .foregroundColor(palette.dim)
            Text(car.name)
                .font(.system(size: 28, weight: .light))
                .foregroundColor(palette.text)
            Text(subtitle)
                .font(.system(size: 12.5))
                .foregroundColor(palette.dim)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var subtitle: String {
        var parts: [String] = []
        let count = build.partCount
        parts.append(count == 1 ? "1 part fitted" : "\(count) parts fitted")
        if !car.note.isEmpty { parts.append(car.note) }
        return parts.joined(separator: " · ")
    }

    private var stage: some View {
        ZStack(alignment: .bottom) {
            GarageSceneContainer(controller: controller) { point in
                guard pickingPaint, let name = controller.materialName(at: point) else { return }
                if let index = build.paintMaterials.firstIndex(of: name) {
                    build.paintMaterials.remove(at: index)
                } else {
                    build.paintMaterials.append(name)
                }
            }
            if let error = controller.loadError {
                Text(error)
                    .font(.system(size: 14))
                    .foregroundColor(palette.dim)
                    .multilineTextAlignment(.center)
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(palette.ground)
            }
            HStack(spacing: 6) {
                ForEach(GarageSceneController.ViewPoint.allCases, id: \.self) { point in
                    Button(point.displayName) { controller.look(point) }
                        .font(HorizonFont.mono(10, .medium))
                        .foregroundColor(palette.text)
                        .frame(minWidth: 52, minHeight: 44)
                        .contentShape(Rectangle())
                }
            }
            .padding(.bottom, 2)
        }
        .frame(height: 250)
    }

    private var rail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Category.allCases) { item in
                    let on = item == category
                    Button {
                        category = item
                        pickingPaint = false
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: item.symbol)
                                .font(.system(size: 18))
                            Text(item.title.uppercased())
                                .font(HorizonFont.mono(8.5))
                        }
                        .frame(width: 60, height: 60)
                        .foregroundColor(on ? palette.mint : palette.text)
                        .background(RoundedRectangle(cornerRadius: 16).fill(on ? palette.mint.opacity(0.12) : Color.clear))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(on ? palette.mint : palette.rule, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }

    @ViewBuilder
    private var panel: some View {
        switch category {
        case .car: carPanel
        case .paint: paintPanel
        case .wheels: wheelsPanel
        case .stance: stancePanel
        case .aero: aeroPanel
        case .credits: creditsPanel
        }
    }

    private func sectionTitle(_ text: String, _ trailing: String = "") -> some View {
        HStack {
            Text(text.uppercased())
                .font(HorizonFont.mono(10, .medium))
                .foregroundColor(palette.text)
            Spacer()
            Text(trailing.uppercased())
                .font(HorizonFont.mono(9))
                .foregroundColor(palette.dim)
        }
    }

    private func optionCard(_ title: String, _ detail: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(palette.text)
                    if !detail.isEmpty {
                        Text(detail.uppercased())
                            .font(HorizonFont.mono(9))
                            .foregroundColor(palette.dim)
                    }
                }
                Spacer(minLength: 4)
                if on {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(palette.mint)
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14).fill(on ? palette.mint.opacity(0.10) : Color.white.opacity(0.03)))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(on ? palette.mint : palette.rule, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private let twoColumns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    private var carPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Pick your car", "\(GarageCatalog.cars.count) cars")
            LazyVGrid(columns: twoColumns, spacing: 8) {
                ForEach(GarageCatalog.cars) { item in
                    optionCard(item.name, item.isInstalled ? item.year + " · " + item.tag : "Model not in this build", on: item.id == build.carID) {
                        selectCar(item)
                    }
                }
            }
        }
    }

    private func selectCar(_ item: GarageCar) {
        if item.id == build.carID { return }
        var saved = HorizonSettings.savedBuilds.value
        saved[build.carID] = build
        HorizonSettings.savedBuilds.value = saved
        if let earlier = saved[item.id] {
            build = earlier
        } else {
            var fresh = GarageBuild()
            fresh.carID = item.id
            build = fresh
        }
    }

    private func swatchRow(_ swatches: [(hex: UInt32, name: String)], selected: UInt32?, pick: @escaping (UInt32) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(swatches, id: \.hex) { swatch in
                    Button { pick(swatch.hex) } label: {
                        Circle()
                            .fill(Color(horizon: swatch.hex))
                            .frame(width: 30, height: 30)
                            .overlay(Circle().stroke(selected == swatch.hex ? palette.mint : palette.rule, lineWidth: selected == swatch.hex ? 3 : 1))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(swatch.name)
                    .accessibilityAddTraits(selected == swatch.hex ? .isSelected : [])
                }
            }
        }
    }

    private var paintPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Color")
            swatchRow(GaragePaint.swatches, selected: build.paintHex) { build.paintHex = $0 }
            ColorPicker("Any color", selection: Binding(
                get: { Color(horizon: build.paintHex) },
                set: { build.paintHex = GarageView.hex(of: $0) }
            ), supportsOpacity: false)
                .font(.system(size: 15))
                .foregroundColor(palette.text)
            sectionTitle("Finish")
            LazyVGrid(columns: twoColumns, spacing: 8) {
                ForEach(GarageFinish.allCases, id: \.self) { finish in
                    optionCard(finish.displayName, finish.detail, on: build.finish == finish) { build.finish = finish }
                }
            }
            sectionTitle("Glass tint")
            slider(value: $build.tint, range: 0 ... 1, step: 0.05, label: "Tint", text: "\(Int((build.tint * 100).rounded())) %")
            Toggle("Tap the car to choose what the color goes on", isOn: $pickingPaint)
                .font(.system(size: 14))
                .foregroundColor(palette.text)
            if !controller.knowsPaint, build.paintMaterials.isEmpty {
                Text("The Garage could not tell which parts of this model are paint. Turn the switch on and tap the body.")
                    .font(.system(size: 12.5))
                    .foregroundColor(palette.dim)
            }
            if !build.paintMaterials.isEmpty {
                Button("Forget the parts I tapped") { build.paintMaterials = [] }
                    .font(.system(size: 14))
                    .frame(minHeight: 44)
            }
        }
    }

    private var wheelsPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Wheels", "\(GarageWheelStyle.allCases.count) options")
            LazyVGrid(columns: twoColumns, spacing: 8) {
                ForEach(GarageWheelStyle.allCases, id: \.self) { style in
                    optionCard(style.displayName, style == .stock ? "As built" : "Garage wheel", on: build.wheelStyle == style) { build.wheelStyle = style }
                }
            }
            if !controller.hasSeparateWheels {
                Text("This model's wheels are part of its body, so only their color can change.")
                    .font(.system(size: 12.5))
                    .foregroundColor(palette.dim)
            }
            sectionTitle("Wheel color")
            swatchRow(GaragePaint.accents, selected: build.rimHex) { build.rimHex = build.rimHex == $0 ? nil : $0 }
            sectionTitle("Caliper color")
            swatchRow(GaragePaint.accents, selected: build.caliperHex) { build.caliperHex = build.caliperHex == $0 ? nil : $0 }
        }
    }

    private var stancePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Stance and suspension")
            slider(value: $build.rideHeight, range: -0.10 ... 0.15, step: 0.005, label: "Ride height", text: String(format: "%+.0f mm", build.rideHeight * 1000))
            slider(value: $build.camber, range: -6 ... 1, step: 0.25, label: "Camber", text: String(format: "%+.1f°", build.camber))
            slider(value: $build.track, range: -0.02 ... 0.08, step: 0.005, label: "Track width", text: String(format: "%+.0f mm", build.track * 1000))
            slider(value: $build.tireScale, range: 0.92 ... 1.25, step: 0.01, label: "Tire size", text: String(format: "%.0f %%", build.tireScale * 100))
            if !controller.hasSeparateWheels {
                Text("This model's wheels are part of its body, so its stance cannot change.")
                    .font(.system(size: 12.5))
                    .foregroundColor(palette.dim)
            }
            Button("Back to stock") {
                build.rideHeight = 0
                build.camber = 0
                build.track = 0
                build.tireScale = 1
            }
            .font(.system(size: 14))
            .frame(minHeight: 44)
        }
    }

    private var aeroPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Rear wing", "\(GarageWing.allCases.count) options")
            LazyVGrid(columns: twoColumns, spacing: 8) {
                ForEach(GarageWing.allCases, id: \.self) { wing in
                    optionCard(wing.displayName, "", on: build.wing == wing) { build.wing = wing }
                }
            }
            if let swap = car.frontSwap {
                sectionTitle("Front end", "2 options")
                LazyVGrid(columns: twoColumns, spacing: 8) {
                    optionCard(car.name, "Factory nose", on: build.frontEnd.isEmpty) { build.frontEnd = "" }
                    optionCard(swap.name, "Open grille", on: build.frontEnd == swap.donorID) { build.frontEnd = swap.donorID }
                }
            }
            sectionTitle("Body")
            LazyVGrid(columns: twoColumns, spacing: 8) {
                optionCard("Front splitter", "Carbon", on: build.splitter) { build.splitter.toggle() }
                optionCard("Side skirts", "Carbon", on: build.skirts) { build.skirts.toggle() }
                optionCard("Diffuser", "Five fins", on: build.diffuser) { build.diffuser.toggle() }
            }
        }
    }

    private var creditsPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Models")
            Text("The cars are 3D models shared on Sketchfab by their authors, used here under the license each one names.")
                .font(.system(size: 12.5))
                .foregroundColor(palette.dim)
            ForEach(GarageCatalog.cars) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.credit.title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(palette.text)
                    Text("by " + item.credit.author + " · " + item.credit.license)
                        .font(.system(size: 12))
                        .foregroundColor(palette.dim)
                    if let url = URL(string: item.credit.url) {
                        Link("View on Sketchfab", destination: url)
                            .font(.system(size: 12))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func slider(value: Binding<Double>, range: ClosedRange<Double>, step: Double, label: String, text: String) -> some View {
        HStack(spacing: 12) {
            Text(label.uppercased())
                .font(HorizonFont.mono(10))
                .foregroundColor(palette.dim)
                .frame(width: 96, alignment: .leading)
            Slider(value: value, in: range, step: step)
                .tint(palette.mint)
                .accessibilityLabel(label)
                .accessibilityValue(text)
            Text(text)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(palette.text)
                .frame(width: 66, alignment: .trailing)
        }
        .frame(minHeight: 44)
    }

    private var footer: some View {
        VStack(spacing: 6) {
            if let note {
                Text(note)
                    .font(.system(size: 12.5))
                    .foregroundColor(palette.dim)
            }
            HStack(spacing: 8) {
                Button {
                    save()
                    note = "Build saved."
                } label: {
                    Text("Save build")
                        .font(.system(size: 15, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .foregroundColor(palette.text)
                        .overlay(RoundedRectangle(cornerRadius: 24).stroke(palette.rule, lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button {
                    drive()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "flag.checkered")
                        Text("Drive it")
                    }
                    .font(.system(size: 15, weight: .bold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .foregroundColor(Color(horizon: 0x03241C))
                    .background(RoundedRectangle(cornerRadius: 24).fill(palette.mint))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!controller.loaded)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    // MARK: - Actions

    private func save() {
        HorizonSettings.build.value = build
        var saved = HorizonSettings.savedBuilds.value
        saved[build.carID] = build
        HorizonSettings.savedBuilds.value = saved
    }

    /// Saves the build, bakes the car's road picture and puts it on the Horizon Home.
    private func drive() {
        save()
        guard let image = controller.bakeSprite(), GarageSprite.shared.save(image) else {
            note = "The car's picture for the road could not be made. The arrow stays."
            return
        }
        HorizonSettings.spriteVersion.value += 1
        HorizonSettings.carOnRoad.value = true
        dismiss()
    }

    static func hex(of color: Color) -> UInt32 {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        let red = UInt32((min(max(r, 0), 1) * 255).rounded())
        let green = UInt32((min(max(g, 0), 1) * 255).rounded())
        let blue = UInt32((min(max(b, 0), 1) * 255).rounded())
        return (red << 16) | (green << 8) | blue
    }
}

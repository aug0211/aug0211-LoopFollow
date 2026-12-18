// LoopFollow
// BolusSenderViews.swift

import PhotosUI
import SwiftUI

/// Manual, and Remote or On looping phone, under a bolus amount.
struct BolusChips: View {
    let isRemote: Bool

    var body: some View {
        HStack(spacing: 6) {
            BolusChip(icon: "hand.tap.fill", text: "Manual", tint: nil)
            if isRemote {
                BolusChip(icon: "antenna.radiowaves.left.and.right", text: "Remote", tint: .blue)
            } else {
                BolusChip(icon: "iphone", text: "On looping phone", tint: nil)
            }
            Spacer()
        }
    }
}

private struct BolusChip: View {
    let icon: String
    let text: String
    let tint: Color?

    var body: some View {
        Label(text, systemImage: icon)
            .font(.caption.weight(.medium))
            .foregroundColor(tint ?? .primary.opacity(0.85))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill((tint ?? .gray).opacity(0.22)))
    }
}

/// Who sent a manual bolus, with their picture, the device and the times; or the app it was entered in.
struct BolusSourceSection: View {
    let remote: RemoteBolusAttribution.Record?
    let loggedBy: String?
    /// When the AID app logged the entry.
    let deliveredAt: TimeInterval
    var kind: TreatmentType = .bolusManual

    private var loggedLabel: String {
        let app = loggedBy ?? "the app"
        switch kind {
        case .carb: return "Logged by \(app)"
        case .override: return "Started in \(app)"
        default: return "Delivered by \(app)"
        }
    }

    var body: some View {
        if let remote {
            Section(header: Text("Sent By")) {
                SenderRow(name: remote.sender, size: 48, detail: "via LoopFollow", large: true)

                if let device = remote.device {
                    row("Device", device, icon: device.lowercased().contains("watch") ? "applewatch" : (device.lowercased().contains("mac") ? "laptopcomputer" : "iphone"))
                }
                row(remote.isEdit == true ? "Edited" : "Sent", time(remote.date.timeIntervalSince1970), icon: nil)
                if let entryDate = remote.entryDate, remote.isEdit != true {
                    row("Scheduled for", time(entryDate.timeIntervalSince1970), icon: nil)
                }
                row(loggedLabel, time(deliveredAt), icon: nil)
            }
        } else if let loggedBy {
            Section(header: Text("Entered By")) {
                HStack(spacing: 14) {
                    SenderAvatarView(name: loggedBy, size: 48, fallbackColor: Color(white: 0.35))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(loggedBy)
                            .font(.title3.weight(.bold))
                        Text("entered on the looping phone")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func row(_ label: String, _ value: String, icon: String?) -> some View {
        HStack {
            Text(label)
                .foregroundColor(.secondary)
            Spacer()
            if let icon {
                Image(systemName: icon)
                    .foregroundColor(.secondary)
            }
            Text(value)
        }
    }

    private func time(_ seconds: TimeInterval) -> String {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter.string(from: Date(timeIntervalSince1970: seconds))
    }
}

/// A sender's chosen emoji or photo, or their initial on a color picked from the name.
struct SenderAvatarView: View {
    let name: String
    var size: CGFloat = 40
    var fallbackColor: Color?

    @ObservedObject private var store = SenderAvatarStore.shared

    private static let palette: [Color] = [.indigo, .purple, .pink, .orange, .teal, .blue, .green, .brown]

    private var color: Color {
        if let fallbackColor { return fallbackColor }
        let sum = SenderAvatarStore.key(name).unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return Self.palette[sum % Self.palette.count]
    }

    var body: some View {
        ZStack {
            switch store.avatar(for: name) {
            case let .emoji(emoji)?:
                Circle().fill(Color.gray.opacity(0.25))
                Text(emoji)
                    .font(.system(size: size * 0.58))
            case .photo?:
                if let image = store.image(for: name) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    initial
                }
            case nil:
                if SenderAvatarStore.key(name) == "trio" {
                    // Entries Trio made itself show Trio's app icon.
                    Image("TrioLogo")
                        .resizable()
                        .scaledToFill()
                } else {
                    initial
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .id(store.revision)
    }

    private var initial: some View {
        ZStack {
            Circle().fill(color)
            Text(String(name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased())
                .font(.system(size: size * 0.42, weight: .bold))
                .foregroundColor(.white)
        }
    }
}

/// Picks an emoji or photo for a sender. Remembered on this device by name.
struct SenderAvatarEditor: View {
    let name: String

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = SenderAvatarStore.shared
    @State private var photoItem: PhotosPickerItem?
    /// A picked photo waiting to be cropped.
    @State private var photoToCrop: PickedPhoto?
    @State private var showPhotoPicker = false
    @State private var showPhotoActions = false

    private struct PickedPhoto: Identifiable {
        let id = UUID()
        let image: UIImage
        /// True for a newly picked photo, which becomes the kept original.
        let isNew: Bool
        var scale: CGFloat = 1
        var offset: CGSize = .zero
    }

    private var hasPhoto: Bool {
        if case .photo = store.avatar(for: name) { return true }
        return false
    }

    /// Crops the current photo again, from its original when it was kept.
    private func adjustPhoto() {
        guard let source = store.photoToRecrop(for: name) else { return }
        // A photo from before originals were kept becomes its own original.
        let isNew = store.sources[SenderAvatarStore.key(name)] == nil
        photoToCrop = PickedPhoto(image: source.image, isNew: isNew, scale: source.scale, offset: source.offset)
    }
    @State private var customEmoji = ""

    private static let emojis = [
        "👨", "👩", "🧔", "👱‍♀️", "👴", "👵", "🧑", "👦", "👧", "🧒",
        "👨‍🦰", "👩‍🦰", "👨‍🦱", "👩‍🦱", "👨‍🦳", "👩‍🦳", "🧑‍⚕️", "👩‍🏫", "👨‍🍳", "🦸",
        "🐶", "🐱", "🦊", "🐻", "🐼", "🦁", "🐯", "🐸", "🦄", "🐝",
        "⭐️", "❤️", "🌈", "⚽️", "🏀", "🎸", "🚀", "🌻", "🍕", "🎯",
    ]

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 6)

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Spacer()
                        VStack(spacing: 8) {
                            Button {
                                if hasPhoto { showPhotoActions = true } else { showPhotoPicker = true }
                            } label: {
                                SenderAvatarView(name: name, size: 88)
                                    .overlay(alignment: .bottomTrailing) {
                                        Image(systemName: hasPhoto ? "crop" : "camera.fill")
                                            .font(.caption.weight(.semibold))
                                            .foregroundColor(.white)
                                            .padding(6)
                                            .background(Circle().fill(Color.accentColor))
                                    }
                            }
                            .buttonStyle(.plain)
                            Text(name)
                                .font(.title2.weight(.bold))
                            if hasPhoto {
                                Text("Tap the photo to adjust it or choose another.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }

                Section(header: Text("Photo")) {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label("Choose a Photo", systemImage: "photo.on.rectangle")
                    }
                }

                Section(header: Text("Emoji")) {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(Self.emojis, id: \.self) { emoji in
                            Button {
                                store.setEmoji(emoji, for: name)
                            } label: {
                                Text(emoji)
                                    .font(.system(size: 30))
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10)
                                            .fill(store.avatar(for: name) == .emoji(emoji) ? Color.accentColor.opacity(0.3) : Color.clear)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)

                    HStack {
                        TextField("Any other emoji", text: $customEmoji)
                        Button("Use") {
                            if let emoji = Self.firstEmoji(customEmoji) {
                                store.setEmoji(emoji, for: name)
                                customEmoji = ""
                            }
                        }
                        .disabled(Self.firstEmoji(customEmoji) == nil)
                    }
                }

                if store.avatar(for: name) != nil {
                    Section(footer: Text("Pictures are kept on this device and matched by name, so every bolus \(name) sends shows it.")) {
                        Button("Use Initial Instead", role: .destructive) {
                            store.remove(for: name)
                        }
                    }
                }
            }
            .navigationTitle("Picture")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Photo", isPresented: $showPhotoActions) {
                Button("Adjust Photo") { adjustPhoto() }
                Button("Choose New Photo") { showPhotoPicker = true }
            }
            .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
            .fullScreenCover(item: $photoToCrop) { picked in
                SenderPhotoCropView(image: picked.image, initialScale: picked.scale, initialOffset: picked.offset) { cropped, scale, offset in
                    store.setPhoto(cropped, original: picked.isNew ? picked.image : nil, scale: scale, offset: offset, for: name)
                }
            }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        await MainActor.run { photoToCrop = PickedPhoto(image: image, isNew: true) }
                    }
                    await MainActor.run { photoItem = nil }
                }
            }
        }
    }

    /// The first emoji in `text`, or nil when it has none.
    static func firstEmoji(_ text: String) -> String? {
        text.first { character in
            character.unicodeScalars.contains { $0.properties.isEmojiPresentation }
                || (character.unicodeScalars.first?.properties.isEmoji == true && character.unicodeScalars.count > 1)
        }.map(String.init)
    }
}

/// Fork: a user's photo on LF Hub, chosen and cropped on one of their own devices or an admin's.
/// Every device of the hub shows it for them: in Settings → LF Hub → Users, in Pager's chats, and
/// beside the meals and boluses they send on the graph.
struct HubUserPhotoEditor: View {
    let user: HubClient.User
    var onChange: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = SenderAvatarStore.shared
    @State private var photoItem: PhotosPickerItem?
    @State private var picked: Picked?
    @State private var busy = false
    @State private var problem: String?
    @State private var hasPhoto: Bool
    /// A photo was chosen or removed here, which LF Hub has; else closing sends the one shown.
    @State private var changed = false
    @State private var closing = false

    init(user: HubClient.User, onChange: @escaping () -> Void = {}) {
        self.user = user
        self.onChange = onChange
        _hasPhoto = State(initialValue: user.photo != nil)
    }

    private struct Picked: Identifiable {
        let id = UUID()
        let image: UIImage
    }


    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Spacer()
                        VStack(spacing: 8) {
                            SenderAvatarView(name: user.name, size: 96)
                            Text(user.name)
                                .font(.title2.weight(.bold))
                        }
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }
                Section(footer: Text("Everyone on LF Hub sees this photo for \(user.name): in Pager’s chats, and beside the meals and boluses \(user.me ? "you send" : "they send") on the graph.")) {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label(hasPhoto ? "Choose a New Photo" : "Choose a Photo", systemImage: "photo.on.rectangle")
                    }
                    .disabled(busy)
                    if hasPhoto {
                        Button("Remove Photo", role: .destructive) {
                            Task { await remove() }
                        }
                        .disabled(busy)
                    }
                }
                if busy {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Saving…").foregroundColor(.secondary)
                        }
                    }
                }
                if let problem {
                    Section {
                        Text(problem).foregroundColor(.red)
                    }
                }
            }
            .navigationTitle("Photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    // Done with no new photo chosen sends LF Hub the one shown, as it was: a picture set
                    // on this device before goes to every device of the hub.
                    Button("Done") {
                        Task {
                            closing = true
                            if !changed, let image = HubPhotoSource.image(for: user) { await upload(image) }
                            closing = false
                            if problem == nil { dismiss() }
                        }
                    }
                    .disabled(busy || closing)
                }
            }
            .fullScreenCover(item: $picked) { picked in
                SenderPhotoCropView(image: picked.image) { cropped, _, _ in
                    Task { await upload(cropped) }
                }
            }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        await MainActor.run { picked = Picked(image: image) }
                    }
                    await MainActor.run { photoItem = nil }
                }
            }
        }
    }

    @MainActor
    private func upload(_ image: UIImage) async {
        guard let jpeg = SenderAvatarStore.hubJPEG(image) else { return }
        busy = true
        problem = nil
        do {
            try await HubClient.shared.setUserPhoto(user.id, jpeg: jpeg)
            // Shown at once for their name on LF Hub; the users read again then give it the rest of
            // their names (HubPeople.names).
            store.setHubPhoto(jpeg, version: Date().timeIntervalSince1970, for: [user.name])
            hasPhoto = true
            changed = true
            onChange()
        } catch {
            problem = "Couldn't save the photo: \(HubClient.userMessage(for: error))"
        }
        busy = false
    }

    @MainActor
    private func remove() async {
        busy = true
        problem = nil
        do {
            try await HubClient.shared.removeUserPhoto(user.id)
            store.removeHubPhoto(for: [user.name])
            hasPhoto = false
            changed = true
            onChange()
        } catch {
            problem = "Couldn't remove the photo: \(HubClient.userMessage(for: error))"
        }
        busy = false
    }
}

/// Fork: the picture this device shows for a user, as a photo LF Hub can keep: their photo, or their
/// emoji drawn in its circle; by their name on LF Hub, else the name they send remote commands under.
enum HubPhotoSource {
    @MainActor
    static func image(for user: HubClient.User) -> UIImage? {
        let names = [user.name] + (user.senderName.map { [$0] } ?? [])
        for name in names {
            switch SenderAvatarStore.shared.avatar(for: name) {
            case .photo?:
                if let image = SenderAvatarStore.shared.image(for: name) { return image }
            case .emoji?:
                let renderer = ImageRenderer(content: SenderAvatarView(name: name, size: 256))
                renderer.scale = 1
                if let image = renderer.uiImage { return image }
            case nil:
                continue
            }
        }
        return nil
    }
}

/// Everyone who has sent a remote bolus, to set their pictures.
struct SenderPicturesSection: View {
    @ObservedObject private var store = SenderAvatarStore.shared

    private var names: [String] {
        var seen = Set<String>()
        let user = Storage.shared.user.value.trimmingCharacters(in: .whitespacesAndNewlines)
        return ([user] + RemoteBolusAttribution.shared.knownSenders)
            .filter { !$0.isEmpty && seen.insert(SenderAvatarStore.key($0)).inserted }
    }

    var body: some View {
        if !names.isEmpty {
            Section(
                header: Text("Bolus Senders"),
                footer: Text("Shown on remote boluses. Tap a person to choose an emoji or photo.")
            ) {
                ForEach(names, id: \.self) { name in
                    SenderRow(name: name, size: 32, detail: nil, large: false)
                }
            }
        }
    }
}

/// A sender with their picture. Tapping it opens the picture picker.
struct SenderRow: View {
    let name: String
    let size: CGFloat
    let detail: String?
    let large: Bool

    @State private var showEditor = false

    var body: some View {
        Button {
            showEditor = true
        } label: {
            HStack(spacing: large ? 14 : 12) {
                SenderAvatarView(name: name, size: size)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(large ? .title3.weight(.bold) : .body)
                        .foregroundColor(.primary)
                    if let detail {
                        Text(detail)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                }
                Spacer()
                Image(systemName: large ? "pencil.circle" : "chevron.right")
                    .font(large ? .body : .caption)
                    .foregroundColor(.secondary)
            }
            .padding(.vertical, large ? 2 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showEditor) {
            SenderAvatarEditor(name: name)
        }
    }
}

/// Pinch to zoom and drag to choose the part of a photo shown in the circle.
struct SenderPhotoCropView: View {
    let image: UIImage
    /// The crop to start from; the offset is in fractions of the circle's width.
    var initialScale: CGFloat = 1
    var initialOffset: CGSize = .zero
    /// The cropped image, its zoom and its offset in fractions of the circle's width.
    let onDone: (UIImage, CGFloat, CGSize) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var didStart = false

    private static let maxScale: CGFloat = 6
    private static let outputSide: CGFloat = 256

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width - 40, 340)
            let display = displaySize(side: side)
            ZStack {
                Color.black.ignoresSafeArea()

                Image(uiImage: image)
                    .resizable()
                    .frame(width: display.width, height: display.height)
                    .offset(offset)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)

                // Dim everything outside the circle.
                Rectangle()
                    .fill(Color.black.opacity(0.6))
                    .mask(
                        Rectangle()
                            .overlay(Circle().frame(width: side, height: side).blendMode(.destinationOut))
                            .compositingGroup()
                    )
                    .allowsHitTesting(false)
                Circle()
                    .stroke(Color.white.opacity(0.9), lineWidth: 2)
                    .frame(width: side, height: side)
                    .allowsHitTesting(false)

                VStack {
                    Text("Move and Scale")
                        .font(.headline)
                        .foregroundColor(.white)
                        .padding(.top, 12)
                    Spacer()
                    HStack {
                        Button("Cancel") { dismiss() }
                        Spacer()
                        Button("Choose") {
                            onDone(cropped(side: side), scale, CGSize(width: offset.width / side, height: offset.height / side))
                            dismiss()
                        }
                        .fontWeight(.semibold)
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 16)
                }
            }
            .contentShape(Rectangle())
            .onAppear {
                guard !didStart else { return }
                didStart = true
                scale = min(max(initialScale, 1), Self.maxScale)
                lastScale = scale
                offset = clamped(CGSize(width: initialOffset.width * side, height: initialOffset.height * side), side: side)
                lastOffset = offset
            }
            .gesture(
                SimultaneousGesture(
                    MagnificationGesture()
                        .onChanged { value in
                            scale = min(max(lastScale * value, 1), Self.maxScale)
                            offset = clamped(offset, side: side)
                        }
                        .onEnded { _ in
                            lastScale = scale
                            offset = clamped(offset, side: side)
                            lastOffset = offset
                        },
                    DragGesture()
                        .onChanged { value in
                            offset = clamped(
                                CGSize(width: lastOffset.width + value.translation.width, height: lastOffset.height + value.translation.height),
                                side: side
                            )
                        }
                        .onEnded { _ in lastOffset = offset }
                )
            )
        }
    }

    /// The photo's size on screen: its shorter side fills the circle at scale 1.
    private func displaySize(side: CGFloat) -> CGSize {
        let size = image.size
        let fill = side / max(min(size.width, size.height), 1)
        return CGSize(width: size.width * fill * scale, height: size.height * fill * scale)
    }

    /// Keeps the photo covering the whole circle.
    private func clamped(_ offset: CGSize, side: CGFloat) -> CGSize {
        let display = displaySize(side: side)
        let maxX = max((display.width - side) / 2, 0)
        let maxY = max((display.height - side) / 2, 0)
        return CGSize(width: min(max(offset.width, -maxX), maxX), height: min(max(offset.height, -maxY), maxY))
    }

    /// The part of the photo inside the circle, as a square image.
    private func cropped(side: CGFloat) -> UIImage {
        let display = displaySize(side: side)
        // Points of the displayed photo per point of the original.
        let displayScale = display.width / max(image.size.width, 1)
        // The circle's square, in the original photo's points.
        let originX = (display.width / 2 - offset.width - side / 2) / displayScale
        let originY = (display.height / 2 - offset.height - side / 2) / displayScale
        let cropSide = side / displayScale
        let outputScale = Self.outputSide / cropSide
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: Self.outputSide, height: Self.outputSide), format: format).image { _ in
            image.draw(in: CGRect(
                x: -originX * outputScale,
                y: -originY * outputScale,
                width: image.size.width * outputScale,
                height: image.size.height * outputScale
            ))
        }
    }
}

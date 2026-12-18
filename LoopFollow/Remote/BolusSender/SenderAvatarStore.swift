// LoopFollow
// SenderAvatarStore.swift

import SwiftUI
import UIKit

/// The picture shown for each remote bolus sender, chosen on this device and remembered by name.
final class SenderAvatarStore: ObservableObject {
    static let shared = SenderAvatarStore()

    enum Avatar: Codable, Equatable {
        case emoji(String)
        /// A square JPEG in the avatars folder.
        case photo(fileName: String)
    }

    /// The uncropped photo behind a photo avatar and where it was cropped, so it can be cropped again.
    /// `offsetX` and `offsetY` are fractions of the crop circle's width.
    struct PhotoSource: Codable, Equatable {
        let fileName: String
        var scale: Double
        var offsetX: Double
        var offsetY: Double
    }

    @Published private(set) var avatars: [String: Avatar]
    @Published private(set) var sources: [String: PhotoSource]
    /// Bumped when a photo file changes, so views reload it.
    @Published private(set) var revision = 0

    private static let storageKey = "senderAvatars"
    private static let sourcesKey = "senderAvatarSources"
    private static let originalMaxSide: CGFloat = 2048
    private var imageCache: [String: UIImage] = [:]

    private init() {
        let data = UserDefaults.standard.data(forKey: Self.storageKey)
        avatars = data.flatMap { try? JSONDecoder().decode([String: Avatar].self, from: $0) } ?? [:]
        let sourceData = UserDefaults.standard.data(forKey: Self.sourcesKey)
        sources = sourceData.flatMap { try? JSONDecoder().decode([String: PhotoSource].self, from: $0) } ?? [:]
    }

    /// The photo to crop again and the crop it has: the original when it was kept, else the cropped photo itself.
    func photoToRecrop(for name: String) -> (image: UIImage, scale: CGFloat, offset: CGSize)? {
        if let source = sources[Self.key(name)],
           let original = UIImage(contentsOfFile: Self.folder.appendingPathComponent(source.fileName).path)
        {
            return (original, CGFloat(source.scale), CGSize(width: source.offsetX, height: source.offsetY))
        }
        guard let image = image(for: name) else { return nil }
        return (image, 1, .zero)
    }

    /// Saves a cropped photo. `original` is a newly picked photo; nil keeps the original from before (a re-crop).
    /// `offset` is in fractions of the crop circle's width.
    func setPhoto(_ cropped: UIImage, original: UIImage?, scale: CGFloat, offset: CGSize, for name: String) {
        clearHub(for: name)
        let key = Self.key(name)
        var source = sources[key]
        if let original {
            removeOriginal(for: name)
            source = nil
            if let data = Self.limited(original, maxSide: Self.originalMaxSide).jpegData(compressionQuality: 0.9) {
                let fileName = "original-" + UUID().uuidString + ".jpg"
                do {
                    try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                    try data.write(to: Self.folder.appendingPathComponent(fileName), options: .atomic)
                    source = PhotoSource(fileName: fileName, scale: 0, offsetX: 0, offsetY: 0)
                } catch {
                    LogManager.shared.log(category: .general, message: "Saving original sender photo failed: \(error.localizedDescription)")
                }
            }
        }
        if var source {
            source.scale = Double(scale)
            source.offsetX = Double(offset.width)
            source.offsetY = Double(offset.height)
            saveSource(source, for: key)
        }
        setPhoto(cropped, for: name)
    }

    /// Names match without regard to letter case or surrounding spaces.
    static func key(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    func avatar(for name: String) -> Avatar? {
        avatars[Self.key(name)]
    }

    func image(for name: String) -> UIImage? {
        guard case let .photo(fileName) = avatar(for: name) else { return nil }
        if let cached = imageCache[fileName] { return cached }
        guard let image = UIImage(contentsOfFile: Self.folder.appendingPathComponent(fileName).path) else { return nil }
        imageCache[fileName] = image
        return image
    }

    func setEmoji(_ emoji: String, for name: String) {
        clearHub(for: name)
        removePhotoFile(for: name)
        removeOriginal(for: name)
        set(.emoji(emoji), for: name)
    }

    /// Stores the photo cropped to a square and scaled down.
    private func setPhoto(_ image: UIImage, for name: String) {
        guard let data = Self.square(image, side: 256).jpegData(compressionQuality: 0.85) else { return }
        removePhotoFile(for: name)
        let fileName = UUID().uuidString + ".jpg"
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try data.write(to: Self.folder.appendingPathComponent(fileName), options: .atomic)
            set(.photo(fileName: fileName), for: name)
            revision += 1
        } catch {
            LogManager.shared.log(category: .general, message: "Saving sender photo failed: \(error.localizedDescription)")
        }
    }

    func remove(for name: String) {
        removePhotoFile(for: name)
        removeOriginal(for: name)
        var all = avatars
        all[Self.key(name)] = nil
        save(all)
    }

    private func saveSource(_ source: PhotoSource?, for key: String) {
        var all = sources
        all[key] = source
        sources = all
        if let data = try? JSONEncoder().encode(all) {
            UserDefaults.standard.set(data, forKey: Self.sourcesKey)
        }
    }

    private func removeOriginal(for name: String) {
        let key = Self.key(name)
        guard let source = sources[key] else { return }
        try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(source.fileName))
        saveSource(nil, for: key)
    }

    /// The photo scaled down so its longer side is at most `maxSide`.
    private static func limited(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let size = image.size
        let factor = min(1, maxSide / max(size.width, size.height, 1))
        let target = CGSize(width: (size.width * factor).rounded(), height: (size.height * factor).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    private func set(_ avatar: Avatar, for name: String) {
        var all = avatars
        all[Self.key(name)] = avatar
        save(all)
    }

    private func save(_ all: [String: Avatar]) {
        avatars = all
        if let data = try? JSONEncoder().encode(all) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }

    private func removePhotoFile(for name: String) {
        guard case let .photo(fileName) = avatar(for: name) else { return }
        imageCache[fileName] = nil
        try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(fileName))
    }

    // MARK: Fork: photos from LF Hub

    /// The names whose picture is a user's photo from LF Hub, with when it was set there.
    private static let hubVersionsKey = "senderAvatarHubVersions"

    private var hubVersions: [String: Double] {
        get { (UserDefaults.standard.dictionary(forKey: Self.hubVersionsKey) as? [String: Double]) ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: Self.hubVersionsKey) }
    }

    /// Whether each of `names` shows the LF Hub photo set at `version`, or a picture chosen here since.
    func hasHubPhoto(version: Double, for names: [String]) -> Bool {
        let versions = hubVersions
        return names.allSatisfy { versions[Self.key($0)] == version && avatar(for: $0) != nil }
    }

    /// A user's photo from LF Hub, a JPEG, as the picture for each of their names: their name on LF Hub
    /// and the name they send remote commands under.
    func setHubPhoto(_ data: Data, version: Double, for names: [String]) {
        guard let image = UIImage(data: data) else { return }
        var versions = hubVersions
        for name in names where !Self.key(name).isEmpty {
            removeOriginal(for: name)
            setPhoto(image, for: name)
            versions[Self.key(name)] = version
        }
        hubVersions = versions
    }

    /// The user has no photo on LF Hub now: those of their names that showed it go back to their initial.
    func removeHubPhoto(for names: [String]) {
        var versions = hubVersions
        for name in names where versions[Self.key(name)] != nil {
            remove(for: name)
            versions[Self.key(name)] = nil
        }
        hubVersions = versions
    }

    /// A picture chosen on this device is no longer LF Hub's.
    private func clearHub(for name: String) {
        var versions = hubVersions
        guard versions.removeValue(forKey: Self.key(name)) != nil else { return }
        hubVersions = versions
    }

    /// A photo as LF Hub keeps it: square, 256 pixels, JPEG.
    static func hubJPEG(_ image: UIImage) -> Data? {
        square(image, side: 256).jpegData(compressionQuality: 0.85)
    }

    private static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("SenderAvatars", isDirectory: true)
    }

    private static func square(_ image: UIImage, side: CGFloat) -> UIImage {
        let size = image.size
        let crop = min(size.width, size.height)
        let scale = side / max(crop, 1)
        let drawSize = CGSize(width: size.width * scale, height: size.height * scale)
        let origin = CGPoint(x: (side - drawSize.width) / 2, y: (side - drawSize.height) / 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            image.draw(in: CGRect(origin: origin, size: drawSize))
        }
    }
}

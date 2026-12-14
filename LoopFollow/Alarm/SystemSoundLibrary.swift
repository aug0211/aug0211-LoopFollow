// LoopFollow
// SystemSoundLibrary.swift

// Fork-only: the sound files iOS ships, offered as alarm tones. iOS has no API
// that lists them, so the folders they sit in are read directly. A folder or
// file the phone does not let LoopFollow read is simply left out, and an alarm
// whose iOS sound can no longer be read plays the fallback sound.

import Foundation

enum SystemSoundLibrary {
    struct Sound: Identifiable, Hashable {
        let path: String
        let name: String

        var id: String { path }
        var soundFile: SoundFile { .system(path) }
    }

    struct Folder: Identifiable {
        let title: String
        let sounds: [Sound]

        var id: String { title }
    }

    /// Folders read, in the order shown, with the title of each one's own files.
    private static let roots: [(path: String, title: String)] = [
        ("/Library/Ringtones", "Ringtones"),
        ("/System/Library/Audio/UISounds", "Alert Sounds"),
    ]

    private static let audioExtensions: Set<String> = ["caf", "m4r", "m4a", "aif", "aiff", "wav", "mp3"]

    /// Words always written in capitals.
    private static let acronyms: Set<String> = ["sms"]

    /// Read once per launch: listing the folders reads no audio.
    private static let library = scan()

    /// Every sound the phone lets LoopFollow read: each folder's own files, then each
    /// of its subfolders, sounds sorted by name.
    static var folders: [Folder] { library.folders }

    /// The file to play, or nil when it is gone or unreadable.
    static func url(for path: String) -> URL? {
        FileManager.default.isReadableFile(atPath: path) ? URL(fileURLWithPath: path) : nil
    }

    /// The tidied name shown in the picker: "sms-received1" reads "SMS Received 1".
    static func displayName(for path: String) -> String {
        library.names[path] ?? tidy(words(fileName(path)))
    }

    /// The path as a file name: letters and digits joined by dashes.
    static func fileSafeName(for path: String) -> String {
        path.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: "-")
    }

    // MARK: - Scan

    private static func scan() -> (folders: [Folder], names: [String: String]) {
        let fileManager = FileManager.default
        var folders: [Folder] = []
        var names: [String: String] = [:]

        for root in roots {
            guard let enumerator = fileManager.enumerator(atPath: root.path) else { continue }
            var byFolder: [String: [String]] = [:]
            while let relative = enumerator.nextObject() as? String {
                let ext = (relative as NSString).pathExtension.lowercased()
                guard audioExtensions.contains(ext) else { continue }
                let path = (root.path as NSString).appendingPathComponent(relative)
                guard fileManager.isReadableFile(atPath: path) else { continue }
                byFolder[(relative as NSString).deletingLastPathComponent, default: []].append(path)
            }

            // The folder's own files first, then its subfolders by name.
            for folder in byFolder.keys.sorted(by: { ($0.isEmpty ? 0 : 1, $0) < ($1.isEmpty ? 0 : 1, $1) }) {
                let paths = byFolder[folder] ?? []
                let sounds = tidyNames(paths)
                    .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                guard !sounds.isEmpty else { continue }
                for sound in sounds {
                    names[sound.path] = sound.name
                }
                let subtitle = folder.split(separator: "/").map { tidy(words(String($0))) }.joined(separator: " · ")
                folders.append(Folder(title: folder.isEmpty ? root.title : "\(root.title) · \(subtitle)", sounds: sounds))
            }
        }
        return (folders, names)
    }

    /// Names for one folder's files. Words every name starts with, such as "SMS Alert"
    /// in "SMS Alert Bamboo" and "SMS Alert Chord", are dropped.
    private static func tidyNames(_ paths: [String]) -> [Sound] {
        let wordLists = paths.map { words(fileName($0)) }
        var shared = 0
        if wordLists.count >= 3, let first = wordLists.first {
            while shared < first.count,
                  wordLists.allSatisfy({ $0.count > shared + 1 && $0[shared].lowercased() == first[shared].lowercased() })
            {
                shared += 1
            }
        }
        return zip(paths, wordLists).map { path, words in
            Sound(path: path, name: tidy(Array(words.dropFirst(shared))))
        }
    }

    // MARK: - Names

    private static func fileName(_ path: String) -> String {
        ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    /// Splits at underscores, dashes, spaces and dots, between a lowercase and an
    /// uppercase letter, between letters and digits, and before the last capital of
    /// a run of capitals that starts a word ("SIMToolkit" gives "SIM", "Toolkit").
    private static func words(_ name: String) -> [String] {
        let characters = Array(name)
        var result: [String] = []
        var current = ""
        for (index, character) in characters.enumerated() {
            if "_- .".contains(character) {
                if !current.isEmpty { result.append(current) }
                current = ""
                continue
            }
            if let last = current.last {
                let next = index + 1 < characters.count ? characters[index + 1] : nil
                let boundary = (last.isLowercase && character.isUppercase)
                    || (last.isLetter && character.isNumber)
                    || (last.isNumber && character.isLetter)
                    || (last.isUppercase && character.isUppercase && next?.isLowercase == true)
                if boundary {
                    result.append(current)
                    current = ""
                }
            }
            current.append(character)
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    /// Words capitalized and joined: acronyms and runs of capitals stay in capitals.
    private static func tidy(_ words: [String]) -> String {
        words.map { word in
            if acronyms.contains(word.lowercased()) { return word.uppercased() }
            if word.count > 1, word == word.uppercased() { return word }
            return word.prefix(1).uppercased() + word.dropFirst().lowercased()
        }
        .joined(separator: " ")
    }
}

// LoopFollow
// ToneLibrarySheet.swift

// Fork-only tone picker: LoopFollow's own sounds, the sounds iOS ships and
// imported sounds, each on its own screen. AlarmAudioSection.swift only
// presents it, so upstream changes there merge cleanly.

import SwiftUI
import UniformTypeIdentifiers

struct ToneLibrarySheet: View {
    @Binding var selected: SoundFile
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Text("Current")
                        Spacer()
                        Text(selected.displayName)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }

                Section {
                    NavigationLink {
                        ClassicTonesList(selected: $selected, close: close)
                    } label: {
                        libraryRow("Classic LoopFollow", systemImage: "bell", holdsCurrent: selected.isClassic)
                    }
                    NavigationLink {
                        IOSTonesList(selected: $selected, close: close)
                    } label: {
                        libraryRow("iOS Sounds", systemImage: "iphone", holdsCurrent: selected.isIOS)
                    }
                    NavigationLink {
                        MyTonesList(selected: $selected, close: close)
                    } label: {
                        libraryRow("My Sounds", systemImage: "waveform", holdsCurrent: selected.isMine)
                    }
                }
            }
            .navigationTitle("Choose Tone")
            .toneLibraryDone(close)
        }
    }

    private func close() {
        AlarmSound.stop()
        dismiss()
    }

    private func libraryRow(_ title: String, systemImage: String, holdsCurrent: Bool) -> some View {
        HStack {
            Label(title, systemImage: systemImage)
            Spacer()
            if holdsCurrent {
                Image(systemName: "checkmark")
                    .foregroundColor(.accentColor)
            }
        }
    }
}

// MARK: - Libraries

private struct ClassicTonesList: View {
    @Binding var selected: SoundFile
    let close: () -> Void

    var body: some View {
        ScrollViewReader { proxy in
            List {
                ForEach(SoundFile.allBuiltins) { tone in
                    ToneRow(tone: tone, label: tone.displayName, selected: $selected)
                        .id(tone)
                }
            }
            .onAppear { proxy.scrollTo(selected, anchor: .center) }
        }
        .navigationTitle("Classic LoopFollow")
        .toneLibraryDone(close)
        .onDisappear { AlarmSound.stop() }
    }
}

private struct IOSTonesList: View {
    @Binding var selected: SoundFile
    let close: () -> Void

    private let folders = SystemSoundLibrary.folders

    var body: some View {
        ScrollViewReader { proxy in
            List {
                if folders.isEmpty {
                    Text("This iPhone doesn't let LoopFollow read its built-in sounds.")
                        .foregroundColor(.secondary)
                }
                ForEach(folders) { folder in
                    Section(header: Text(folder.title)) {
                        ForEach(folder.sounds) { sound in
                            ToneRow(tone: sound.soundFile, label: sound.name, selected: $selected)
                                .id(sound.soundFile)
                        }
                    }
                }
                if !folders.isEmpty {
                    Section(footer: Text("The sounds iOS keeps on this iPhone. If a later iOS removes one, its alarm plays \(SoundFile.fallback.displayName) instead.")) {}
                }
            }
            .onAppear { proxy.scrollTo(selected, anchor: .center) }
        }
        .navigationTitle("iOS Sounds")
        .toneLibraryDone(close)
        .onDisappear { AlarmSound.stop() }
    }
}

/// Imported sounds, as the original picker's Custom section had them.
private struct MyTonesList: View {
    @Binding var selected: SoundFile
    let close: () -> Void

    @State private var customSounds: [CustomSound] = []
    @State private var showingImporter = false
    @State private var importError: String?

    var body: some View {
        List {
            Section {
                ForEach(customSounds) { sound in
                    ToneRow(tone: .custom(sound.id), label: sound.displayName, selected: $selected)
                }
                .onDelete(perform: deleteCustomSounds)

                Button {
                    showingImporter = true
                } label: {
                    Label("Import Sound…", systemImage: "plus.circle")
                }
            } footer: {
                Text("Custom sounds stay on this device and aren't included in settings export.")
            }
        }
        .navigationTitle("My Sounds")
        .toneLibraryDone(close)
        .onAppear { customSounds = CustomSoundStore.shared.list() }
        .onDisappear { AlarmSound.stop() }
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.audio],
            allowsMultipleSelection: false
        ) { result in
            handleImport(result)
        }
        .alert(
            "Import Failed",
            isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            ),
            actions: { Button("OK", role: .cancel) { importError = nil } },
            message: { Text(importError ?? "") }
        )
    }

    private func deleteCustomSounds(at offsets: IndexSet) {
        let deleted = offsets.map { customSounds[$0] }
        for sound in deleted {
            CustomSoundStore.shared.delete(sound.id)
        }
        // An alarm pointing at a deleted sound falls back to a built-in one.
        if deleted.contains(where: { SoundFile.custom($0.id) == selected }) {
            selected = .fallback
        }
        customSounds = CustomSoundStore.shared.list()
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case let .success(urls):
            guard let url = urls.first else { return }
            do {
                let imported = try CustomSoundStore.shared.importFile(at: url)
                customSounds = CustomSoundStore.shared.list()
                selected = .custom(imported.id)
                AlarmSound.setSoundFile(.custom(imported.id))
                AlarmSound.stop()
                AlarmSound.playTest()
            } catch {
                importError = error.localizedDescription
            }
        case let .failure(error):
            importError = error.localizedDescription
        }
    }
}

// MARK: - Rows

/// Selects the tone and plays it once.
private struct ToneRow: View {
    let tone: SoundFile
    let label: String
    @Binding var selected: SoundFile

    var body: some View {
        Button {
            selected = tone
            AlarmSound.setSoundFile(tone)
            AlarmSound.stop()
            AlarmSound.playTest()
        } label: {
            HStack {
                Text(label)
                if tone == selected {
                    Spacer()
                    Image(systemName: "checkmark")
                        .foregroundColor(.accentColor)
                }
            }
        }
    }
}

private extension View {
    /// The sheet's Done button, on every screen of the picker.
    func toneLibraryDone(_ close: @escaping () -> Void) -> some View {
        toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done", action: close)
            }
        }
    }
}

private extension SoundFile {
    var isClassic: Bool {
        if case .builtin = self { return true }
        return false
    }

    var isIOS: Bool {
        if case .system = self { return true }
        return false
    }

    var isMine: Bool {
        if case .custom = self { return true }
        return false
    }
}

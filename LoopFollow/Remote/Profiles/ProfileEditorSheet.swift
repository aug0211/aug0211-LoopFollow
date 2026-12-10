// LoopFollow
// ProfileEditorSheet.swift

import SwiftUI

/// Creates a profile from an existing one, or edits one, and leads to the review before sending.
struct ProfileEditorSheet: View {
    enum Mode: Equatable {
        case new(source: TherapyProfile)
        case edit(TherapyProfile)
    }

    let remote: ProfileRemote
    let mode: Mode
    let profileSet: TherapyProfileSet
    let onFinished: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var source: TherapyProfile
    @State private var draft: ProfileDraft

    init(remote: ProfileRemote, mode: Mode, profileSet: TherapyProfileSet, onFinished: @escaping () -> Void) {
        self.remote = remote
        self.mode = mode
        self.profileSet = profileSet
        self.onFinished = onFinished
        let source: TherapyProfile
        switch mode {
        case let .new(start): source = start
        case let .edit(profile): source = profile
        }
        _source = State(initialValue: source)
        _name = State(initialValue: "")
        _draft = State(initialValue: ProfileDraft(source.values, singleTarget: remote.hasSingleTarget))
    }

    private var isNew: Bool {
        if case .new = mode { return true }
        return false
    }

    private var limits: ProfileEditLimits? { profileSet.limits }

    private var blocker: String? {
        ProfileEditing.blocker(for: source, limits: limits, remote: remote)
    }

    private var editableLimits: ProfileEditLimits? {
        blocker == nil ? limits : nil
    }

    private var targetName: String {
        isNew ? ProfileValidation.normalizedName(name) : source.name
    }

    private var nameProblem: String? {
        guard isNew else { return nil }
        return ProfileValidation.countProblem(profileCount: profileSet.profiles.count)
            ?? ProfileValidation.nameProblem(name, existingNames: profileSet.profiles.map(\.name))
    }

    /// The schedules the draft changes; every schedule for a new profile.
    private var changedSchedules: Set<ProfileScheduleKind> {
        isNew ? Set(ProfileScheduleKind.allCases) : ProfileValidation.changedSchedules(from: source.values, to: draft.values, singleTarget: remote.hasSingleTarget)
    }

    private var problems: [String] {
        guard let limits = editableLimits else { return [] }
        return ProfileValidation.problems(draft.values, limits: limits, schedules: changedSchedules)
    }

    private var hasChanges: Bool {
        draft.values != ProfileDraft(source.values, singleTarget: remote.hasSingleTarget).values
    }

    private var isEditingActive: Bool {
        !isNew && profileSet.isActive(source)
    }

    private var canReview: Bool {
        editableLimits != nil && nameProblem == nil && problems.isEmpty && (isNew || hasChanges)
    }

    private var command: ProfileCommand {
        .save(name: targetName, original: isNew ? nil : source, values: draft.values)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let blocker {
                    Section {
                        Label(blocker, systemImage: "lock")
                            .foregroundColor(.secondary)
                    }
                }

                if isEditingActive {
                    Section {
                        ActiveProfileWarning(remote: remote)
                    }
                }

                if isNew {
                    Section(header: Text("Name"), footer: nameFooter) {
                        TextField("Profile name", text: $name)
                            .autocorrectionDisabled()
                    }
                    Section(header: Text("Start From"), footer: Text("The new profile starts with a copy of these values. Choosing another profile discards changes made below.")) {
                        Picker("Profile", selection: Binding(
                            get: { source.name },
                            set: { newName in
                                guard let profile = profileSet.profile(named: newName) else { return }
                                source = profile
                                draft = ProfileDraft(profile.values, singleTarget: remote.hasSingleTarget)
                            }
                        )) {
                            ForEach(profileSet.profiles) { profile in
                                Text(profile.name).tag(profile.name)
                            }
                        }
                    }
                }

                ForEach(ProfileScheduleKind.allCases) { kind in
                    ProfileValuesEditor(kind: kind, segments: Binding(get: { draft[kind] }, set: { draft[kind] = $0 }), units: draft.units, limits: editableLimits, singleTarget: remote.hasSingleTarget, isUnchanged: !changedSchedules.contains(kind), isActiveProfile: isEditingActive)
                }

                if !problems.isEmpty {
                    Section(header: Text("Fix Before Sending")) {
                        ForEach(problems, id: \.self) { problem in
                            Text(problem).foregroundColor(.red)
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "New Profile" : "Edit \(source.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    NavigationLink("Review") {
                        ProfileReviewView(
                            remote: remote,
                            command: command,
                            baseline: source,
                            isActive: isEditingActive,
                            limits: editableLimits,
                            onFinished: onFinished
                        )
                    }
                    .disabled(!canReview)
                }
            }
        }
        .interactiveDismissDisabled(hasChanges || !name.isEmpty)
    }

    private var nameFooter: some View {
        Group {
            if let nameProblem, !name.isEmpty {
                Text(nameProblem).foregroundColor(.red)
            } else {
                Text("Up to \(ProfileValidation.maxNameLength) characters. Not “Default”, no period (.), and not starting with $.")
            }
        }
    }
}

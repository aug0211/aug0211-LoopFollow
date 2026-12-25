// LoopFollow
// BGReadingDetail.swift

// Fork-only: a CGM reading tapped on the main graph opens its own page, as a bolus or a meal
// does, and a bogus one can be deleted from Nightscout there, so it is gone everywhere.
// BGChartView.swift and BGData.swift only call in here.

import SwiftUI

// MARK: - Opening the page

/// The reading a tapped pill opens.
struct BGReadingSelection: Identifiable, Equatable {
    let date: Date
    let mgdl: Double

    var id: TimeInterval { date.timeIntervalSince1970 }

    static func == (lhs: BGReadingSelection, rhs: BGReadingSelection) -> Bool {
        lhs.date == rhs.date && lhs.mgdl == rhs.mgdl
    }
}

/// Holds the reading whose page is open. The main graph's tap sets it; the main graph's sheet
/// shows it. One presenter for the app, so the small graph never opens a second sheet.
@MainActor
final class BGReadingDetailPresenter: ObservableObject {
    static let shared = BGReadingDetailPresenter()
    private init() {}

    @Published var selected: BGReadingSelection?

    func open(_ reading: BGReadingSelection) {
        selected = reading
    }
}

/// The reading's page as a sheet, on the main graph only.
struct BGReadingDetailSheet: ViewModifier {
    let enabled: Bool
    @ObservedObject private var presenter = BGReadingDetailPresenter.shared

    func body(content: Content) -> some View {
        if enabled {
            content.sheet(item: $presenter.selected) { reading in
                NavigationStack {
                    BGReadingDetailView(reading: reading)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { presenter.selected = nil }
                            }
                        }
                }
            }
        } else {
            content
        }
    }
}

// MARK: - The page

/// A CGM reading: its value, time, trend and change, and, for a Nightscout token allowed to
/// delete entries, Delete reading.
struct BGReadingDetailView: View {
    let reading: BGReadingSelection

    @Environment(\.dismiss) private var dismiss
    @State private var canDelete = false
    @State private var confirmDelete = false
    @State private var deleting = false
    @State private var failure: String?

    /// The reading as LoopFollow keeps it, with its direction, and the one before it.
    private var kept: (reading: ShareGlucoseData?, previous: ShareGlucoseData?) {
        let readings = MainViewController.shared?.bgData ?? []
        let at = reading.date.timeIntervalSince1970
        guard let index = readings.firstIndex(where: { abs($0.date - at) <= DeletedReadings.window }) else { return (nil, nil) }
        let previous = readings.indices.contains(index - 1) ? readings[index - 1] : nil
        return (readings[index], previous)
    }

    var body: some View {
        let (stored, previous) = kept
        List {
            Section {
                HStack {
                    Image(systemName: "drop.fill")
                        .foregroundColor(.red)
                        .frame(width: 24)
                    Text("BG reading")
                        .font(.headline)
                    Spacer()
                    Text(Self.bg(reading.mgdl))
                        .font(.title3.weight(.semibold))
                }
                LabeledValueRow(label: "Time", value: Self.time(reading.date))
                if let direction = stored?.direction, let arrow = MainViewController.shared?.bgDirectionGraphic(direction),
                   arrow != "-"
                {
                    LabeledValueRow(label: "Trend", value: arrow)
                }
                if let previous, let stored, stored.date - previous.date <= 15 * 60 {
                    LabeledValueRow(label: "Change", value: Self.change(stored.sgv - previous.sgv,
                                                                       minutes: Int(((stored.date - previous.date) / 60).rounded())))
                }
                // Trio smooths: the value above is the one it doses from; the sensor's own reading, greyed.
                if let raw = stored?.shownRawSgv {
                    LabeledValueRow(label: "Raw BG", value: Self.bg(Double(raw)))
                        .foregroundColor(.secondary)
                }
            }

            if canDelete {
                Section {
                    if deleting {
                        HStack {
                            ProgressView()
                            Text("Deleting…").foregroundColor(.secondary)
                        }
                    } else {
                        Button("Delete reading", role: .destructive) { confirmDelete = true }
                    }
                } footer: {
                    Text("For a reading you know is bogus. It is deleted from Nightscout, so it is gone from LoopFollow, LF Hub and everything else that reads Nightscout. Trio and Dexcom keep their own copies.")
                }
            }
        }
        .navigationTitle(Self.title(reading.date))
        .navigationBarTitleDisplayMode(.inline)
        .preferredColorScheme(Storage.shared.appearanceMode.value.colorScheme)
        .task { canDelete = await BGReadingDeletion.mayDelete() }
        .confirmationDialog("Delete this reading?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete reading", role: .destructive, action: delete)
        } message: {
            Text("\(Self.bg(reading.mgdl)) at \(Self.time(reading.date)). It is deleted from Nightscout and can't be brought back.")
        }
        .alert("Not deleted", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private func delete() {
        deleting = true
        Task {
            do {
                try await BGReadingDeletion.delete(at: reading.date)
                deleting = false
                dismiss()
            } catch {
                deleting = false
                failure = error.localizedDescription
            }
        }
    }

    // MARK: Text

    private static func bg(_ mgdl: Double) -> String {
        if Storage.shared.units.value == "mg/dL" { return "\(Int(mgdl.rounded())) mg/dL" }
        return String(format: "%.1f mmol\u{2060}/\u{2060}L", mgdl * GlucoseConversion.mgDlToMmolL)
    }

    /// "+12 mg/dL in 5 min".
    private static func change(_ mgdl: Int, minutes: Int) -> String {
        let value: String
        if Storage.shared.units.value == "mg/dL" {
            value = "\(mgdl >= 0 ? "+" : "")\(mgdl) mg/dL"
        } else {
            let mmol = Double(mgdl) * GlucoseConversion.mgDlToMmolL
            value = String(format: "%@%.1f mmol\u{2060}/\u{2060}L", mmol >= 0 ? "+" : "", mmol)
        }
        return "\(value) in \(minutes) min"
    }

    private static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .standard)
    }

    private static func title(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }
}

// MARK: - Deleting

/// Deletes a reading from Nightscout with this device's own Nightscout token, which removes it
/// from the database behind Nightscout, then tells LF Hub (which drops it from every source,
/// Dexcom Share's copy included) and keeps it out of LoopFollow's own readings.
enum BGReadingDeletion {
    enum Failure: LocalizedError {
        case notAllowed
        case stillThere
        case failed(Int)

        var errorDescription: String? {
            switch self {
            case .notAllowed: "This Nightscout token can't delete readings. It needs a role that may delete entries, such as admin."
            case .stillThere: "Nightscout still has the reading."
            case let .failed(code): "Nightscout answered \(code)."
            }
        }
    }

    /// Whether this device's Nightscout token may delete entries.
    static func mayDelete() async -> Bool {
        let url = Storage.shared.url.value
        guard !url.isEmpty, let request = NightscoutUtils.createURLRequest(url: url, token: Storage.shared.token.value,
                                                                            path: "/api/v1/status.json"),
            let answer = try? await URLSession.shared.data(for: request),
            (answer.1 as? HTTPURLResponse)?.statusCode == 200,
            let json = try? JSONSerialization.jsonObject(with: answer.0) as? [String: Any],
            let authorized = json["authorized"] as? [String: Any],
            let groups = authorized["permissionGroups"] as? [[String]]
        else { return false }
        return groups.joined().contains { permits($0, "api:entries:delete") }
    }

    /// Whether a granted Nightscout (Shiro) permission covers `required`: each part matches by
    /// "*", or by name within a comma list, and a granted permission with fewer parts covers the rest.
    static func permits(_ granted: String, _ required: String) -> Bool {
        let have = granted.split(separator: ":").map(String.init)
        let need = required.split(separator: ":").map(String.init)
        for (index, part) in need.enumerated() {
            guard index < have.count else { return true }
            let options = have[index].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if !options.contains("*"), !options.contains(part) { return false }
        }
        return true
    }

    static func delete(at date: Date) async throws {
        let jwt = try await NightscoutUtils.retrieveJWTToken()
        let ids = try await entryIDs(near: date, jwt: jwt)
        // With none there, Nightscout no longer has it (an earlier try deleted it) or never did
        // (Dexcom only): it still comes off this device and, through LF Hub, off the others.
        for id in ids {
            let code = try await send("DELETE", path: "/api/v1/entries/\(id)", jwt: jwt).code
            if code == 401 || code == 403 { throw Failure.notAllowed }
            guard (200 ..< 300).contains(code) else { throw Failure.failed(code) }
        }
        if !ids.isEmpty {
            // Nightscout can go on listing an entry for a moment after it took the delete, so
            // it is asked a few times before the delete counts as failed.
            var gone = false
            for attempt in 0 ..< 5 where !gone {
                if attempt > 0 { try await Task.sleep(nanoseconds: 1_500_000_000) }
                gone = try await entryIDs(near: date, jwt: jwt).isEmpty
            }
            guard gone else { throw Failure.stillThere }
        }

        DeletedReadings.add(date)
        LogManager.shared.log(category: .nightscout,
                              message: ids.isEmpty
                                  ? "BG reading at \(date): Nightscout has none there; kept off this device"
                                  : "BG reading at \(date) deleted from Nightscout (\(ids.count) entr\(ids.count == 1 ? "y" : "ies"))")
        if HubClient.shared.isConnected {
            do {
                try await HubClient.shared.readingDeleted(at: date)
            } catch {
                LogManager.shared.log(category: .hub, message: "LF Hub was not told of the deleted reading: \(error.localizedDescription)")
            }
        }
        await MainActor.run { TaskScheduler.shared.rescheduleTask(id: .fetchBG, to: Date()) }
    }

    /// The `_id`s of Nightscout's CGM entries within `DeletedReadings.window` of `date`.
    private static func entryIDs(near date: Date, jwt: String) async throws -> [String] {
        let ms = Int((date.timeIntervalSince1970 * 1000).rounded())
        let window = Int(DeletedReadings.window * 1000)
        let query = "find[date][$gte]=\(ms - window)&find[date][$lte]=\(ms + window)&find[type]=sgv&count=10"
        let (data, code) = try await send("GET", path: "/api/v1/entries.json?" + query, jwt: jwt)
        if code == 401 || code == 403 { throw Failure.notAllowed }
        guard code == 200 else { throw Failure.failed(code) }
        let entries = (try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
        return entries.compactMap { $0["_id"] as? String }
    }

    private static func send(_ method: String, path: String, jwt: String) async throws -> (data: Data, code: Int) {
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "[]$"))) ?? path
        guard let url = URL(string: Storage.shared.url.value + encoded) else { throw NightscoutUtils.NightscoutError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = method
        // Never an answer kept from before: the check after a delete asks the same address as
        // the look-up before it, and a kept answer would still list the deleted reading.
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("Bearer \(jwt)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

// MARK: - Kept out

/// Readings deleted from Nightscout on this device, kept out of LoopFollow's readings from every
/// source for a day, since Dexcom Share keeps its own copy. LF Hub does the same for its devices.
enum DeletedReadings {
    /// A reading within this of a deleted one is the deleted one.
    static let window: TimeInterval = 30
    /// Dexcom Share holds a day of readings.
    static let keepFor: TimeInterval = 25 * 3600

    private static let key = "deletedBGReadings"

    static func add(_ date: Date, now: Date = Date()) {
        UserDefaults.standard.set(dates(now: now) + [date.timeIntervalSince1970], forKey: key)
    }

    static func dates(now: Date = Date()) -> [TimeInterval] {
        let cutoff = now.timeIntervalSince1970 - keepFor
        return (UserDefaults.standard.array(forKey: key) as? [Double] ?? []).filter { $0 > cutoff }
    }

    /// `readings` without the deleted ones. Dates in seconds.
    static func without(_ readings: [ShareGlucoseData]) -> [ShareGlucoseData] {
        let deleted = dates()
        guard !deleted.isEmpty else { return readings }
        return readings.filter { reading in !deleted.contains { abs($0 - reading.date) <= window } }
    }
}

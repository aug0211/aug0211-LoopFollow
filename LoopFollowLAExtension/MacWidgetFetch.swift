// LoopFollow
// MacWidgetFetch.swift

// Fork-only: a Mac's BG widget fetches what it shows from LF Hub itself each time macOS reloads it, so it
// stays current while LoopFollow is closed on that Mac: the Live Activity snapshot the hub builds for the
// iPhone that claimed the Mac, the readings of the card's graph, and that phone's card look and meal
// reminder (GET /v1/widget). It reads with the Mac's widget token (MacWidgetHub), never the device key.
// With LoopFollow open on the Mac the app keeps the same things; the newer reading wins.

import Foundation

enum MacWidgetFetch {
    /// GET /v1/widget's answer.
    private struct Body: Decodable {
        let snapshot: GlucoseSnapshot
        let readings: [LARecentReadings.Reading]?
        let card: LACardLook?
        let meal: MealCountdown?
    }

    /// The longest a reload waits for the hub, so the widget still shows what it has when the hub
    /// does not answer.
    private static let timeout: TimeInterval = 10

    /// Fetches and keeps what the widget shows; nothing changes when the hub cannot be reached.
    static func refresh() async {
        guard BGWidgetSnapshot.onMac else { return }
        guard let access = MacWidgetHub.access else { return note("no access") }
        guard let url = URL(string: access.hubURL + "/v1/widget") else { return note("bad hub address") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue(access.token, forHTTPHeaderField: MacWidgetHub.tokenHeader)
        let answer: (Data, URLResponse)
        do {
            answer = try await URLSession.shared.data(for: request)
        } catch {
            let ns = error as NSError
            return note("error \(ns.domain) \(ns.code): \(ns.localizedDescription)")
        }
        let (data, response) = answer
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { return note("http \(code)") }
        guard let body = try? JSONDecoder().decode(Body.self, from: data) else { return note("unreadable answer") }
        note("ok")

        if BGWidgetSnapshot.load().map({ $0.updatedAt < body.snapshot.updatedAt }) ?? true {
            BGWidgetSnapshot.save(body.snapshot)
        }
        if let readings = body.readings { LARecentReadings.merge(readings) }
        _ = body.card?.apply()
        // As the Mac's own reminders have it: one set, hidden or answered here a moment ago may
        // not have reached the hub yet (MealCountdown.shown).
        _ = MealCountdown.keepForMacCard(MealCountdown.shown(body.meal))
    }

    /// How the fetch ended, for the widget's report (MacWidgetDiagnostics).
    private static func note(_ outcome: String) {
        MacWidgetDiagnostics.update { state in
            state.fetches += 1
            state.fetchAt = Date()
            state.fetch = String(outcome.prefix(200))
        }
    }
}

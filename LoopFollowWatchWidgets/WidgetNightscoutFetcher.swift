// LoopFollow
// WidgetNightscoutFetcher.swift

import Foundation

enum WidgetNightscoutFetcher {
    /// Result of a widget-side fetch attempt.
    enum FetchResult {
        case updated(WidgetData) // new reading(s) merged into cache
        case unchanged(WidgetData) // cache was already current
        case failed(WidgetData?) // network/parse error; returns cache if available
    }

    /// Fetch the latest 3 entries from Nightscout, merge into cached WidgetData,
    /// and return the result. Completes on an arbitrary queue.
    static func fetch(timeout: TimeInterval = 4, completion: @escaping (FetchResult) -> Void) {
        let shared = UserDefaults(suiteName: WidgetData.appGroupID) ?? .standard
        let nsURL = shared.string(forKey: "nsURL") ?? ""
        let nsToken = shared.string(forKey: "nsToken") ?? ""
        let trioSmoothing = shared.bool(forKey: "trioSmoothing")

        guard !nsURL.isEmpty else {
            completion(.failed(WidgetData.load()))
            return
        }

        var components = URLComponents(string: nsURL)
        components?.path = "/api/v1/entries.json"

        var queryItems = [URLQueryItem]()
        if !nsToken.isEmpty {
            queryItems.append(URLQueryItem(name: "token", value: nsToken))
        }
        queryItems.append(URLQueryItem(name: "count", value: "3"))
        queryItems.append(URLQueryItem(name: "find[type][$ne]", value: "cal"))
        components?.queryItems = queryItems

        guard let url = components?.url else {
            completion(.failed(WidgetData.load()))
            return
        }

        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = timeout

        // While Trio smooths, its newest loops too: the BG it uploads with each.
        let group = DispatchGroup()
        let loops = LoopsBox()
        if trioSmoothing, var loopComponents = URLComponents(string: nsURL) {
            loopComponents.path = "/api/v1/devicestatus.json"
            var loopItems = TrioSmoothing.loopQuery(count: 3)
            if !nsToken.isEmpty {
                loopItems.append(URLQueryItem(name: "token", value: nsToken))
            }
            loopComponents.queryItems = loopItems
            if let loopURL = loopComponents.url {
                var loopRequest = URLRequest(url: loopURL)
                loopRequest.cachePolicy = .reloadIgnoringLocalCacheData
                loopRequest.timeoutInterval = timeout
                group.enter()
                URLSession.shared.dataTask(with: loopRequest) { data, _, _ in
                    loops.value = data.map(TrioSmoothing.loops(fromDeviceStatus:))
                    group.leave()
                }.resume()
            }
        }

        URLSession.shared.dataTask(with: request) { data, _, error in
            if error != nil {
                completion(.failed(WidgetData.load()))
                return
            }

            guard let data = data else {
                completion(.failed(WidgetData.load()))
                return
            }

            group.notify(queue: .global()) {
                completion(mergeResponse(data: data, loops: loops.value))
            }
        }.resume()
    }

    /// Trio's loops, filled in by their request.
    private final class LoopsBox: @unchecked Sendable {
        var value: [TrioSmoothing.Loop]?
    }

    // MARK: - Parsing + merge

    private struct NSEntry: Decodable {
        var sgv: Double?
        var mbg: Double?
        var glucose: Double?
        var date: TimeInterval // epoch millis
        var direction: String?

        var bgValue: Int? {
            if let sgv = sgv { return Int(sgv.rounded()) }
            if let mbg = mbg { return Int(mbg.rounded()) }
            if let glucose = glucose { return Int(glucose.rounded()) }
            return nil
        }

        var timestamp: Date {
            Date(timeIntervalSince1970: date / 1000)
        }
    }

    private static let directionMap: [String: String] = [
        "DoubleUp": "↑↑", "SingleUp": "↑", "FortyFiveUp": "↗",
        "Flat": "→", "FortyFiveDown": "↘", "SingleDown": "↓",
        "DoubleDown": "↓↓", "NOT COMPUTABLE": "-", "RATE OUT OF RANGE": "-",
        "NONE": "-", "": "-",
    ]

    /// While the Trio device smooths, `loops` are its newest loops: the newest reading shows as
    /// Trio ran on it, with Trio's value, arrow and change.
    private static func mergeResponse(data: Data, loops: [TrioSmoothing.Loop]? = nil) -> FetchResult {
        let cache = WidgetData.load()

        guard let entries = try? JSONDecoder().decode([NSEntry].self, from: data),
              let latest = entries.first,
              var latestBG = latest.bgValue
        else {
            return .failed(cache)
        }

        var latestTimestamp = latest.timestamp
        var trio: (direction: String?, delta: Int?)?
        if let loops, !loops.isEmpty {
            let input = entries.compactMap { entry in
                entry.bgValue.map {
                    TrioSmoothing.Reading(date: entry.date / 1000, sgv: $0, isManual: entry.sgv == nil && entry.mbg != nil)
                }
            }
            if let newest = TrioSmoothing.newest(readings: input, loops: loops) {
                latestBG = newest.reading.sgv
                latestTimestamp = Date(timeIntervalSince1970: newest.reading.date)
                trio = (newest.direction, newest.delta)
            }
        }

        // If cache already has this reading (or newer), nothing to do.
        if let cache = cache, cache.bgTimestamp >= latestTimestamp {
            return .unchanged(cache)
        }

        // Compute delta from the 2nd entry if available, else from cache.
        let delta: Int?
        if let trio {
            delta = trio.delta
        } else if entries.count >= 2, let prevBG = entries[1].bgValue {
            delta = latestBG - prevBG
        } else if let cache = cache {
            delta = latestBG - cache.bgValue
        } else {
            delta = nil
        }

        let direction = directionMap[trio.map { $0.direction ?? "" } ?? latest.direction ?? ""] ?? "-"

        // Build new points from fetched entries.
        let newPoints = entries.compactMap { entry -> WidgetBGPoint? in
            guard let bg = entry.bgValue else { return nil }
            return WidgetBGPoint(value: bg, timestamp: entry.timestamp)
        }

        // Merge with cached history: new points + existing, dedupe by timestamp,
        // trim to 3.5 hours.
        let cutoff = Date().addingTimeInterval(-3.5 * 3600)
        let existingHistory = cache?.history ?? []

        // Combine, removing duplicates (same timestamp within 1s).
        var seen = Set<Int>() // epoch seconds as dedup key
        var merged: [WidgetBGPoint] = []
        for point in newPoints + existingHistory {
            let key = Int(point.timestamp.timeIntervalSince1970)
            if point.timestamp > cutoff && seen.insert(key).inserted {
                merged.append(point)
            }
        }
        merged.sort { $0.timestamp > $1.timestamp } // newest first

        let updated = WidgetData(
            bgValue: latestBG,
            direction: direction,
            delta: delta,
            bgTimestamp: latestTimestamp,
            iob: cache?.iob,
            cob: cache?.cob,
            basalRate: cache?.basalRate,
            scheduledBasal: cache?.scheduledBasal,
            history: merged,
            units: cache?.units ?? "mg/dL",
            updatedAt: Date()
        )
        updated.save()

        return .updated(updated)
    }
}

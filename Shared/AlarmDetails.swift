// LoopFollow
// AlarmDetails.swift

// Fork-only: the treatment details under an alarm's BG line.

#if !os(watchOS)

    import Foundation

    /// The line under an alarm's BG: "IOB 0.8 U · COB 67 g · Basal 1.3 → 0", and
    /// "Override: Exercise" on the next line while an override is on.
    enum AlarmDetails {
        /// Nil when the snapshot has none of these.
        static func text(_ s: GlucoseSnapshot, now: Date = Date()) -> String? {
            var values: [String] = []
            if let iob = s.iob { values.append("IOB " + String(format: "%.1f", iob) + " U") }
            if let cob = s.cob { values.append("COB \(Int(cob.rounded())) g") }
            if !s.basalRate.isEmpty { values.append("Basal \(s.basalRate)") }

            var lines: [String] = []
            if !values.isEmpty { lines.append(values.joined(separator: " · ")) }
            // A timed override past its end is stale data waiting for the next refresh.
            if let name = s.override, !name.isEmpty,
               s.overrideEndAt.map({ $0 > now.timeIntervalSince1970 }) ?? true
            {
                lines.append("Override: \(name)")
            }
            return lines.isEmpty ? nil : lines.joined(separator: "\n")
        }

        /// The details, with any body on the line below them.
        static func body(_ details: String?, adding body: String?) -> String? {
            guard let details else { return body }
            guard let body, !body.isEmpty else { return details }
            return details + "\n" + body
        }
    }
#endif

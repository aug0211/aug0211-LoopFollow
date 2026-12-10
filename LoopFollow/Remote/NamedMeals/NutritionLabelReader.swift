// LoopFollow
// NutritionLabelReader.swift

import Foundation
import UIKit
import Vision

/// What could be read from a nutrition label. Anything missing is left for the person to type.
struct NutritionLabelValues: Equatable {
    var servingLabel: String?
    var servingGrams: Double?
    var servingMilliliters: Double?
    var carbs: Double?
    var fat: Double?
    var protein: Double?

    var foundAnything: Bool {
        carbs != nil || fat != nil || protein != nil || servingGrams != nil || servingMilliliters != nil
    }

    /// An ingredient to review, with 0 for any macro that wasn't read.
    func draft(name: String) -> MealIngredient {
        MealIngredient(
            id: UUID().uuidString,
            name: name,
            servingLabel: servingLabel ?? "1 serving",
            servingGrams: servingGrams,
            servingMilliliters: servingMilliliters,
            carbs: carbs ?? 0,
            fat: fat ?? 0,
            protein: protein ?? 0,
            createdAt: Date(),
            nightscoutID: nil
        )
    }
}

/// Reads a nutrition facts label from a photo, on the phone.
enum NutritionLabelReader {
    /// The label's text as lines, reading across each row so a value printed in a column beside its name stays on
    /// the name's line.
    static func lines(in image: UIImage) async throws -> [String] {
        guard let cgImage = image.cgImage else { return [] }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = false
                do {
                    try VNImageRequestHandler(cgImage: cgImage, orientation: orientation).perform([request])
                    let pieces = (request.results ?? []).compactMap { observation -> TextPiece? in
                        guard let text = observation.topCandidates(1).first?.string else { return nil }
                        let box = observation.boundingBox
                        return TextPiece(text: text, minX: box.minX, midY: box.midY, height: box.height)
                    }
                    continuation.resume(returning: rows(pieces))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    struct TextPiece {
        var text: String
        var minX: CGFloat
        /// Vision's coordinates: 0 at the bottom.
        var midY: CGFloat
        var height: CGFloat
    }

    /// Joins pieces whose middles are within half a line of each other, top to bottom, left to right.
    static func rows(_ pieces: [TextPiece]) -> [String] {
        let sorted = pieces.sorted { $0.midY > $1.midY }
        var rows: [[TextPiece]] = []
        for piece in sorted {
            if let last = rows.last?.last, abs(last.midY - piece.midY) < max(last.height, piece.height) * 0.5 {
                rows[rows.count - 1].append(piece)
            } else {
                rows.append([piece])
            }
        }
        return rows.map { row in row.sorted { $0.minX < $1.minX }.map(\.text).joined(separator: " ") }
    }

    /// The serving, carbs, fat and protein in the label's text.
    static func parse(_ lines: [String]) -> NutritionLabelValues {
        // OCR often reads a 0 before g as the letter O.
        let lines = lines.map { $0.replacingOccurrences(of: #"\b[Oo](\s?g)\b"#, with: "0$1", options: .regularExpression) }
        var values = NutritionLabelValues()

        if let index = lines.firstIndex(where: { $0.range(of: "serving size", options: .caseInsensitive) != nil }) {
            var text = lines[index]
            if let range = text.range(of: "serving size", options: .caseInsensitive) {
                text = String(text[range.upperBound...])
            }
            // A size printed on the next row, as on labels with the amount right-aligned.
            if text.trimmingCharacters(in: .whitespaces).isEmpty, index + 1 < lines.count {
                text = lines[index + 1]
            }
            values.servingGrams = firstAmount(in: text, unit: #"g|gr|grams?"#)
            values.servingMilliliters = firstAmount(in: text, unit: #"ml|mL|ML"#)
            let label = text
                .split(separator: "(").first
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ":"))) } ?? ""
            let isAmountOnly = label.range(of: #"^\d+([.,]\d+)?\s*(g|gr|grams?|ml)$"#, options: [.regularExpression, .caseInsensitive]) != nil
            if !label.isEmpty, !isAmountOnly { values.servingLabel = label }
        }

        values.carbs = grams(after: [#"total\s+carb"#, #"carbohydrate"#, #"\bcarbs?\b"#], in: lines)
        values.fat = grams(after: [#"total\s+fat"#, #"^\s*fat\b"#], in: lines)
        values.protein = grams(after: [#"protein"#], in: lines)
        return values
    }

    /// The first grams value after any of `patterns`, on its line or at the start of the next.
    private static func grams(after patterns: [String], in lines: [String]) -> Double? {
        for pattern in patterns {
            for (index, line) in lines.enumerated() {
                guard let match = line.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { continue }
                let rest = String(line[match.upperBound...])
                if let value = gramsValue(in: rest) { return value }
                if index + 1 < lines.count, let value = gramsValue(in: lines[index + 1]),
                   lines[index + 1].range(of: #"^\s*<?\s*\d"#, options: .regularExpression) != nil
                {
                    return value
                }
            }
        }
        return nil
    }

    /// "22g", "3.5 g" or "<1g" (read as 0.5); not mg.
    static func gramsValue(in text: String) -> Double? {
        guard let range = text.range(of: #"(<\s*)?\d+([.,]\d+)?\s?g\b"#, options: .regularExpression) else { return nil }
        let match = String(text[range])
        let lessThan = match.hasPrefix("<")
        let number = match
            .replacingOccurrences(of: "<", with: "")
            .replacingOccurrences(of: "g", with: "")
            .replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespaces)
        guard let value = Double(number) else { return nil }
        return lessThan ? value / 2 : value
    }

    private static func firstAmount(in text: String, unit: String) -> Double? {
        let pattern = #"(\d+([.,]\d+)?)\s?("# + unit + #")\b"#
        guard let range = text.range(of: pattern, options: .regularExpression) else { return nil }
        let match = String(text[range])
        let digits = match.prefix { $0.isNumber || $0 == "." || $0 == "," }.replacingOccurrences(of: ",", with: ".")
        return Double(digits).flatMap { $0 > 0 ? $0 : nil }
    }
}

extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .upMirrored: self = .upMirrored
        case .down: self = .down
        case .downMirrored: self = .downMirrored
        case .left: self = .left
        case .leftMirrored: self = .leftMirrored
        case .right: self = .right
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}

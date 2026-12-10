// LoopFollow
// MealPhotoEstimator.swift

import Foundation
import UIKit

/// One item Claude saw in a photo of a meal.
struct MealPhotoItem: Identifiable, Equatable {
    let id = UUID().uuidString
    var name: String
    var grams: Double
    var carbs: Double
    var fat: Double
    var protein: Double
    /// "high", "medium" or "low".
    var confidence: String

    var estimate: MealEstimate {
        MealEstimate(name: name, grams: grams, carbs: carbs, fat: fat, protein: protein)
    }
}

struct MealPhotoResult: Equatable {
    var items: [MealPhotoItem]
    /// What Claude was unsure about, such as a hidden portion; may be empty.
    var note: String
}

enum MealPhotoError: LocalizedError {
    case noKey
    case rejectedKey
    case busy
    case refused
    case server(String)
    case unreadable

    var errorDescription: String? {
        let name = MealPhotoEstimator.providerName
        switch self {
        case .noKey: return "Add a Gemini, Claude or ChatGPT API key in Food Lookup settings to use photos."
        case .rejectedKey: return "\(name) rejected the API key. Check it in Food Lookup settings."
        case .busy: return "\(name) is busy right now. Try again in a minute."
        case .refused: return "\(name) declined to read this photo."
        case let .server(message): return message
        case .unreadable: return "\(name)'s answer could not be read. Try again."
        }
    }
}

/// The AI service that reads photos, each with its own API key.
enum PhotoAIProvider: String, CaseIterable, Identifiable {
    case claude
    case chatGPT
    case gemini

    var id: String { rawValue }

    var name: String {
        switch self {
        case .claude: return "Claude"
        case .chatGPT: return "ChatGPT"
        case .gemini: return "Gemini"
        }
    }

    var key: String? {
        switch self {
        case .claude: return FoodLookupKeys.anthropic
        case .chatGPT: return FoodLookupKeys.openAI
        case .gemini: return FoodLookupKeys.gemini
        }
    }
}

/// Estimates meals and reads labels from photos with Claude, ChatGPT or Gemini, using the API key kept on this phone. Each
/// photo costs a few cents on the key's account.
enum MealPhotoEstimator {
    static let model = "claude-opus-5-5"
    private static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    private static let openAIEndpoint = URL(string: "https://api.openai.com/v1/chat/completions")!
    private static let apiVersion = "2026-10-21"
    /// Lets the API answer with another model when this one declines, rather than returning nothing.
    private static let fallbackBeta = "server-side-fallback-2026-07-01"

    /// The chosen service when its key is saved, else whichever has a key.
    static var provider: PhotoAIProvider? {
        let preferred = PhotoAIProvider(rawValue: Storage.shared.photoAIProvider.value) ?? .claude
        if preferred.key != nil { return preferred }
        return PhotoAIProvider.allCases.first { $0.key != nil }
    }

    static var isAvailable: Bool { provider != nil }

    static var providerName: String { provider?.name ?? "AI" }

    // MARK: Plate photos

    private static let mealSystem = """
    You estimate the nutrition of food in a photo. The numbers are used to dose insulin for a child with type 1 \
    diabetes, so carbohydrate accuracy matters most.

    List each separate food or drink a person would eat or drink, with its estimated edible weight in grams as \
    served and its total carbohydrate, fat and protein in grams for that weight. Use standard nutrition data \
    (such as USDA values) and, when you recognize a restaurant or packaged item, that item's published \
    nutrition. Judge portion size from the plate, utensils, packaging and other cues. Leave out plates, \
    wrappers and garnish no one eats. If the person describes the meal, trust their description over the photo.

    Give your best single estimate for each number, not a range. Set confidence to "low" for any item whose \
    portion or contents you cannot see well, and say what you were unsure about in the note, briefly. If you \
    see no food, return no items and say so in the note.
    """

    private static let mealSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "items": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "name": ["type": "string"],
                        "grams": ["type": "number"],
                        "carbs": ["type": "number"],
                        "fat": ["type": "number"],
                        "protein": ["type": "number"],
                        "confidence": ["type": "string", "enum": ["high", "medium", "low"]],
                    ],
                    "required": ["name", "grams", "carbs", "fat", "protein", "confidence"],
                    "additionalProperties": false,
                ],
            ],
            "note": ["type": "string"],
        ],
        "required": ["items", "note"],
        "additionalProperties": false,
    ]

    /// The items in a photo of a meal. `description` is what the person typed about it, if anything.
    static func estimateMeal(_ image: UIImage, description: String) async throws -> MealPhotoResult {
        let described = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = described.isEmpty
            ? "Estimate the food in this photo."
            : "Estimate the food in this photo. The person says: \(described)"
        let object = try await send(image: image, system: mealSystem, prompt: prompt, schema: mealSchema)
        return try parseMeal(object)
    }

    static func parseMeal(_ object: [String: Any]) throws -> MealPhotoResult {
        guard let rows = object["items"] as? [[String: Any]] else { throw MealPhotoError.unreadable }
        let items = rows.compactMap { row -> MealPhotoItem? in
            guard let name = row["name"] as? String,
                  let carbs = FoodLookupFormat.number(row["carbs"])
            else { return nil }
            return MealPhotoItem(
                name: name,
                grams: max(0, FoodLookupFormat.number(row["grams"]) ?? 0),
                carbs: max(0, carbs),
                fat: max(0, FoodLookupFormat.number(row["fat"]) ?? 0),
                protein: max(0, FoodLookupFormat.number(row["protein"]) ?? 0),
                confidence: row["confidence"] as? String ?? "medium"
            )
        }
        return MealPhotoResult(items: items, note: object["note"] as? String ?? "")
    }

    // MARK: Label photos

    private static let labelSystem = """
    You read nutrition facts labels from photos. Copy the numbers exactly as printed for one serving. Use the \
    per-serving column, not per 100 g or per container, unless only per 100 g is printed, in which case report \
    a 100 g serving. Use 0 for a number that is not printed and for a weight or volume that is not given. \
    Carbs is total carbohydrate.
    """

    private static let labelSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "name": ["type": "string"],
            "servingLabel": ["type": "string"],
            "servingGrams": ["type": "number"],
            "servingMilliliters": ["type": "number"],
            "carbs": ["type": "number"],
            "fat": ["type": "number"],
            "protein": ["type": "number"],
        ],
        "required": ["name", "servingLabel", "servingGrams", "servingMilliliters", "carbs", "fat", "protein"],
        "additionalProperties": false,
    ]

    /// The label's serving and macros, and the product name when it shows.
    static func readLabel(_ image: UIImage) async throws -> (name: String, values: NutritionLabelValues) {
        let object = try await send(
            image: image,
            system: labelSystem,
            prompt: "Read this nutrition label. Give the product name if it shows, else an empty string.",
            schema: labelSchema
        )
        func positive(_ key: String) -> Double? {
            FoodLookupFormat.number(object[key]).flatMap { $0 > 0 ? $0 : nil }
        }
        let label = (object["servingLabel"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        let values = NutritionLabelValues(
            servingLabel: label.isEmpty ? nil : label,
            servingGrams: positive("servingGrams"),
            servingMilliliters: positive("servingMilliliters"),
            carbs: FoodLookupFormat.number(object["carbs"]),
            fat: FoodLookupFormat.number(object["fat"]),
            protein: FoodLookupFormat.number(object["protein"])
        )
        return (object["name"] as? String ?? "", values)
    }

    // MARK: Request

    /// Sends one photo and returns the JSON answer, which follows `schema`.
    private static func send(image: UIImage, system: String, prompt: String, schema: [String: Any]) async throws -> [String: Any] {
        guard let provider, let key = provider.key else { throw MealPhotoError.noKey }
        guard let jpeg = jpeg(image) else { throw MealPhotoError.server("The photo could not be prepared.") }
        switch provider {
        case .claude:
            return try await sendToClaude(jpeg: jpeg, key: key, system: system, prompt: prompt, schema: schema)
        case .chatGPT:
            return try await sendToChatGPT(jpeg: jpeg, key: key, system: system, prompt: prompt, schema: schema)
        case .gemini:
            return try await sendToGemini(jpeg: jpeg, key: key, system: system, prompt: prompt, schema: schema)
        }
    }

    private static func sendToClaude(jpeg: Data, key: String, system: String, prompt: String, schema: [String: Any]) async throws -> [String: Any] {

        let body: [String: Any] = [
            "model": model,
            "max_tokens": 16000,
            "system": system,
            "fallbacks": "default",
            "output_config": [
                "effort": "medium",
                "format": ["type": "json_schema", "schema": schema],
            ],
            "messages": [[
                "role": "user",
                "content": [
                    [
                        "type": "image",
                        "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()],
                    ],
                    ["type": "text", "text": prompt],
                ],
            ]],
        ]

        var request = URLRequest(url: endpoint, timeoutInterval: 180)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue(apiVersion, forHTTPHeaderField: "anthropic-version")
        request.setValue(fallbackBeta, forHTTPHeaderField: "anthropic-beta")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard status == 200 else {
            let message = (object?["error"] as? [String: Any])?["message"] as? String
            LogManager.shared.log(category: .general, message: "Claude photo request failed: \(status) \(message ?? "")")
            switch status {
            case 401, 403: throw MealPhotoError.rejectedKey
            case 429, 529: throw MealPhotoError.busy
            default: throw MealPhotoError.server(message.map { "Claude: \($0)" } ?? "Claude answered with error \(status).")
            }
        }
        return try answer(object)
    }

    private static func sendToChatGPT(jpeg: Data, key: String, system: String, prompt: String, schema: [String: Any]) async throws -> [String: Any] {
        let typedModel = Storage.shared.openAIModel.value.trimmingCharacters(in: .whitespacesAndNewlines)
        let body: [String: Any] = [
            "model": typedModel.isEmpty ? "gpt-5" : typedModel,
            "max_completion_tokens": 16000,
            "response_format": [
                "type": "json_schema",
                "json_schema": ["name": "answer", "strict": true, "schema": schema],
            ],
            "messages": [
                ["role": "system", "content": system],
                [
                    "role": "user",
                    "content": [
                        ["type": "text", "text": prompt],
                        [
                            "type": "image_url",
                            "image_url": ["url": "data:image/jpeg;base64," + jpeg.base64EncodedString(), "detail": "high"],
                        ],
                    ],
                ],
            ],
        ]

        var request = URLRequest(url: openAIEndpoint, timeoutInterval: 180)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard status == 200 else {
            let error = object?["error"] as? [String: Any]
            let message = error?["message"] as? String
            LogManager.shared.log(category: .general, message: "ChatGPT photo request failed: \(status) \(message ?? "")")
            switch status {
            case 401, 403: throw MealPhotoError.rejectedKey
            case 429 where error?["code"] as? String == "insufficient_quota":
                throw MealPhotoError.server("ChatGPT: the API account is out of credit. Add credit at platform.openai.com.")
            case 429, 500 ..< 600: throw MealPhotoError.busy
            default: throw MealPhotoError.server(message.map { "ChatGPT: \($0)" } ?? "ChatGPT answered with error \(status).")
            }
        }
        return try chatGPTAnswer(object)
    }

    private static func sendToGemini(jpeg: Data, key: String, system: String, prompt: String, schema: [String: Any]) async throws -> [String: Any] {
        let typedModel = Storage.shared.geminiModel.value.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = typedModel.isEmpty ? "gemini-flash-latest" : typedModel
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent") else {
            throw MealPhotoError.server("The Gemini model name isn't valid.")
        }
        let body: [String: Any] = [
            "systemInstruction": ["parts": [["text": system]]],
            "contents": [[
                "role": "user",
                "parts": [
                    ["text": prompt],
                    ["inlineData": ["mimeType": "image/jpeg", "data": jpeg.base64EncodedString()]],
                ],
            ]],
            "generationConfig": [
                "maxOutputTokens": 16000,
                "responseMimeType": "application/json",
                "responseSchema": geminiSchema(schema),
            ],
        ]

        var request = URLRequest(url: url, timeoutInterval: 180)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard status == 200 else {
            let error = object?["error"] as? [String: Any]
            let message = error?["message"] as? String ?? ""
            LogManager.shared.log(category: .general, message: "Gemini photo request failed: \(status) \(message)")
            if status == 401 || status == 403 || message.localizedCaseInsensitiveContains("api key") {
                throw MealPhotoError.rejectedKey
            }
            switch status {
            case 404: throw MealPhotoError.server("Gemini doesn't know the model “\(model)”. Check the model name in Food Lookup settings.")
            case 429: throw MealPhotoError.server("Gemini's free limit is used up for now. Try again later.")
            case 500 ..< 600: throw MealPhotoError.busy
            default: throw MealPhotoError.server(message.isEmpty ? "Gemini answered with error \(status)." : "Gemini: \(message)")
            }
        }
        return try geminiAnswer(object)
    }

    /// Gemini takes an OpenAPI-style schema: upper-case type names, and no additionalProperties.
    static func geminiSchema(_ schema: [String: Any]) -> [String: Any] {
        var converted: [String: Any] = [:]
        for (key, value) in schema where key != "additionalProperties" {
            switch key {
            case "type":
                converted[key] = (value as? String)?.uppercased() ?? value
            case "properties":
                let properties = value as? [String: Any] ?? [:]
                converted[key] = properties.mapValues { ($0 as? [String: Any]).map(geminiSchema) ?? $0 }
            case "items":
                converted[key] = (value as? [String: Any]).map(geminiSchema) ?? value
            default:
                converted[key] = value
            }
        }
        return converted
    }

    /// The JSON in a Gemini answer, after checking it finished normally.
    static func geminiAnswer(_ response: [String: Any]?) throws -> [String: Any] {
        if (response?["promptFeedback"] as? [String: Any])?["blockReason"] != nil { throw MealPhotoError.refused }
        guard let candidate = (response?["candidates"] as? [[String: Any]])?.first else { throw MealPhotoError.unreadable }
        switch candidate["finishReason"] as? String {
        case "SAFETY", "RECITATION", "PROHIBITED_CONTENT", "BLOCKLIST", "SPII": throw MealPhotoError.refused
        case "MAX_TOKENS": throw MealPhotoError.unreadable
        default: break
        }
        let parts = (candidate["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
        let text = parts.filter { ($0["thought"] as? Bool) != true }.compactMap { $0["text"] as? String }.joined()
        guard let data = text.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { throw MealPhotoError.unreadable }
        return object
    }

    /// The JSON in a Chat Completions answer, after checking it finished normally.
    static func chatGPTAnswer(_ response: [String: Any]?) throws -> [String: Any] {
        guard let choice = (response?["choices"] as? [[String: Any]])?.first,
              let message = choice["message"] as? [String: Any]
        else { throw MealPhotoError.unreadable }
        if let refusal = message["refusal"] as? String, !refusal.isEmpty { throw MealPhotoError.refused }
        if choice["finish_reason"] as? String == "length" { throw MealPhotoError.unreadable }
        guard let text = message["content"] as? String,
              let data = text.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { throw MealPhotoError.unreadable }
        return object
    }

    /// The JSON in the response's text, after checking it finished normally.
    static func answer(_ response: [String: Any]?) throws -> [String: Any] {
        guard let response else { throw MealPhotoError.unreadable }
        switch response["stop_reason"] as? String {
        case "refusal": throw MealPhotoError.refused
        case "max_tokens": throw MealPhotoError.unreadable
        default: break
        }
        let blocks = response["content"] as? [[String: Any]] ?? []
        let text = blocks
            .filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }
            .joined()
        guard let data = text.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { throw MealPhotoError.unreadable }
        return object
    }

    /// The photo at most 1568 points on its long side, which is as much detail as either service uses.
    private static func jpeg(_ image: UIImage) -> Data? {
        let maxSide: CGFloat = 1568
        let size = image.size
        let scale = min(1, maxSide / max(size.width, size.height))
        guard scale < 1 else { return image.jpegData(compressionQuality: 0.8) }
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: 0.8)
    }
}

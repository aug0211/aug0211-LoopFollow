// LoopFollow
// FoodLookup.swift

import Foundation
import Security

// MARK: - Results

/// Where a looked-up food came from.
enum FoodSource: String {
    case usda
    case openFoodFacts
    case label
    case ai

    var name: String {
        switch self {
        case .usda: return "USDA FoodData Central"
        case .openFoodFacts: return "Open Food Facts"
        case .label: return "the label photo"
        case .ai: return MealPhotoEstimator.providerName + ", from the photo"
        }
    }
}

/// One way to measure a looked-up food, such as "1 cup (148 g)" or "100 g", with the macros in that amount.
struct FoodServingOption: Identifiable, Equatable {
    let id: String
    var label: String
    var grams: Double?
    var milliliters: Double?
    var macros: MealMacros

    init(label: String, grams: Double? = nil, milliliters: Double? = nil, macros: MealMacros) {
        id = UUID().uuidString
        self.label = label
        self.grams = grams
        self.milliliters = milliliters
        self.macros = macros
    }

    /// "1 cup (148 g)", "100 g".
    var text: String {
        var parts: [String] = []
        if let grams { parts.append(MealAmountFormat.number(grams) + " g") }
        if let milliliters { parts.append(MealAmountFormat.number(milliliters) + " mL") }
        let amounts = parts.joined(separator: ", ")
        if amounts.isEmpty || label == amounts { return label }
        return "\(label) (\(amounts))"
    }
}

/// A food found by a search, a barcode or a label photo, with the servings it can be saved as.
struct FoodLookupResult: Identifiable, Equatable {
    let id: String
    var name: String
    var brand: String?
    var source: FoodSource
    /// Such as "Branded" or "Survey"; shown under the name.
    var detail: String?
    /// The first is the food's own serving when it has one.
    var servings: [FoodServingOption]
    /// The USDA food, so its other portions can be fetched when chosen.
    var usdaID: Int?

    /// "Honey Nut Cheerios · General Mills".
    var title: String {
        guard let brand, !brand.isEmpty, !name.localizedCaseInsensitiveContains(brand) else { return name }
        return "\(name) · \(brand)"
    }

    /// An ingredient to review and save, measured by `serving`.
    func draft(_ serving: FoodServingOption) -> MealIngredient {
        let label = serving.label.trimmingCharacters(in: .whitespacesAndNewlines)
        // "100 g" says nothing a weight doesn't, so the label then reads "100 g" with the weight beside it.
        return MealIngredient(
            id: UUID().uuidString,
            name: title,
            servingLabel: label.isEmpty ? "1 serving" : label,
            servingGrams: serving.grams.map(FoodLookupFormat.tenth),
            servingMilliliters: serving.milliliters.map(FoodLookupFormat.tenth),
            carbs: FoodLookupFormat.tenth(serving.macros.carbs),
            fat: FoodLookupFormat.tenth(serving.macros.fat),
            protein: FoodLookupFormat.tenth(serving.macros.protein),
            createdAt: Date(),
            nightscoutID: nil
        )
    }
}

enum FoodLookupError: LocalizedError {
    case notFound
    case rejectedKey(String)
    case rateLimited(String)
    case server(String)
    case unreadable

    var errorDescription: String? {
        switch self {
        case .notFound: return "Nothing was found."
        case let .rejectedKey(service): return "\(service) rejected the API key. Check it in Food Lookup settings."
        case let .rateLimited(service):
            return "\(service) is limiting requests right now. Try again in a while"
                + (service == USDAFoodData.name && FoodLookupKeys.usda == FoodLookupKeys.usdaDemoKey
                    ? ", or add a free key of your own in Food Lookup settings." : ".")
        case let .server(message): return message
        case .unreadable: return "The answer could not be read."
        }
    }
}

enum FoodLookupFormat {
    static func tenth(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }

    /// "HONEY NUT CHEERIOS" reads as "Honey Nut Cheerios"; other names are left alone.
    static func tidyName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let letters = trimmed.filter(\.isLetter)
        guard !letters.isEmpty, letters == letters.uppercased() else { return trimmed }
        return trimmed.capitalized
    }

    /// A number from JSON that may be a number or a numeric string.
    static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let text = value as? String { return Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) }
        return nil
    }

    /// Digits only, without leading zeros, so UPC-A, EAN-13 and GTIN-14 forms of one code compare equal.
    static func barcodeKey(_ code: String) -> String {
        let digits = code.filter(\.isNumber)
        let trimmed = digits.drop { $0 == "0" }
        return String(trimmed)
    }
}

// MARK: - Keys

/// The USDA, Anthropic, OpenAI and Google API keys, kept in this phone's Keychain only: not synced to Nightscout, not in settings
/// exports and not in backups.
enum FoodLookupKeys {
    private static let service = "LoopFollowFoodLookup"
    static let usdaAccount = "usdaKey"
    static let anthropicAccount = "anthropicKey"
    static let openAIAccount = "openAIKey"
    static let geminiAccount = "geminiKey"

    /// USDA's shared key for trying the API, limited to a few requests an hour.
    static let usdaDemoKey = "DEMO_KEY"

    static var usda: String {
        let saved = load(usdaAccount) ?? ""
        return saved.isEmpty ? usdaDemoKey : saved
    }

    static var anthropic: String? {
        let saved = load(anthropicAccount) ?? ""
        return saved.isEmpty ? nil : saved
    }

    static var openAI: String? {
        let saved = load(openAIAccount) ?? ""
        return saved.isEmpty ? nil : saved
    }

    static var gemini: String? {
        let saved = load(geminiAccount) ?? ""
        return saved.isEmpty ? nil : saved
    }

    private static func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func load(_ account: String) -> String? {
        var search = query(account)
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Saves the key, or removes it when empty.
    static func save(_ key: String, account: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            SecItemDelete(query(account) as CFDictionary)
            return
        }
        let attributes: [String: Any] = [
            kSecValueData as String: Data(trimmed.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(query(account) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(account).merging(attributes) { $1 } as CFDictionary, nil)
        }
        if status != errSecSuccess {
            LogManager.shared.log(category: .general, message: "Food lookup key save failed: \(status)")
        }
    }
}

// MARK: - Network

enum FoodLookupHTTP {
    static let userAgent: String = {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1"
        return "LoopFollow/\(version) (iOS)"
    }()

    /// A GET, or a POST of `body` as JSON.
    static func json(_ url: URL, service: String, timeout: TimeInterval = 20, body: [String: Any]? = nil) async throws -> Any {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 400 {
            let reason = serverMessage(data)
            LogManager.shared.log(category: .general, message: "\(service) rejected \(url.path): \(reason ?? "no reason given")")
            throw FoodLookupError.server("\(service) rejected the request" + (reason.map { ": \($0)" } ?? "."))
        }
        switch status {
        case 200 ..< 300: break
        case 401, 403: throw FoodLookupError.rejectedKey(service)
        case 404: throw FoodLookupError.notFound
        case 429: throw FoodLookupError.rateLimited(service)
        case 502, 503, 504: throw FoodLookupError.server("\(service) is overloaded right now.")
        default: throw FoodLookupError.server("\(service) answered with error \(status).")
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) else { throw FoodLookupError.unreadable }
        return object
    }

    /// The reason a service gave for an error, from its JSON or plain-text body.
    static func serverMessage(_ data: Data) -> String? {
        if let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            for key in ["message", "error_description", "detail"] {
                if let text = object[key] as? String, !text.isEmpty { return text }
            }
            if let error = object["error"] as? [String: Any], let text = error["message"] as? String { return text }
            if let text = object["error"] as? String, !text.isEmpty { return text }
            if let errors = object["errors"] { return String(describing: errors).prefix(200).description }
        }
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : String(text.prefix(200))
    }
}

// MARK: - USDA FoodData Central

enum USDAFoodData {
    static let name = "USDA FoodData Central"
    private static let base = "https://api.nal.usda.gov/fdc/v1"

    // Nutrient IDs: carbohydrate by difference, carbohydrate by summation, total fat, protein.
    private static let carbIDs = [1005, 1050]
    private static let fatID = 1004
    private static let proteinID = 1003

    static func search(_ query: String, brandedOnly: Bool = false) async throws -> [FoodLookupResult] {
        let words = searchWords(query)
        guard !words.isEmpty else { return [] }
        var components = URLComponents(string: base + "/foods/search")!
        components.queryItems = [URLQueryItem(name: "api_key", value: FoodLookupKeys.usda)]
        // Sent as JSON, which carries the data types as a list rather than one string in the address.
        let body: [String: Any] = [
            "query": words,
            "pageSize": 25,
            "dataType": brandedOnly ? ["Branded"] : ["Survey (FNDDS)", "Foundation", "SR Legacy", "Branded"],
        ]
        let object = try await FoodLookupHTTP.json(components.url!, service: name, body: body)
        return parseSearch(object)
    }

    /// The query as plain words. USDA reads characters such as & / " : ( - * as search operators and rejects a
    /// query they leave malformed, so "Ben & Jerry's" is sent as "Ben Jerrys".
    static func searchWords(_ query: String) -> String {
        let withoutApostrophes = query.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
        let spaced = String(withoutApostrophes.map { $0.isLetter || $0.isNumber ? $0 : " " })
        return spaced.split(separator: " ").joined(separator: " ")
    }

    /// The branded food with this barcode, or nil.
    static func barcode(_ code: String) async throws -> FoodLookupResult? {
        // USDA keeps most codes as 12-digit UPC-A; a scanner reads those as EAN-13 with a leading 0.
        let digits = code.filter(\.isNumber)
        let query = digits.count == 13 && digits.hasPrefix("0") ? String(digits.dropFirst()) : digits
        var components = URLComponents(string: base + "/foods/search")!
        components.queryItems = [
            URLQueryItem(name: "api_key", value: FoodLookupKeys.usda),
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "dataType", value: "Branded"),
            URLQueryItem(name: "pageSize", value: "10"),
        ]
        let object = try await FoodLookupHTTP.json(components.url!, service: name)
        let key = FoodLookupFormat.barcodeKey(code)
        guard let foods = (object as? [String: Any])?["foods"] as? [[String: Any]],
              let match = foods.first(where: { FoodLookupFormat.barcodeKey($0["gtinUpc"] as? String ?? "") == key })
        else { return nil }
        return parseFood(match)
    }

    /// The food's household portions, such as "1 cup" and "1 tbsp", from its full record.
    static func portions(_ id: Int, per100: MealMacros) async throws -> [FoodServingOption] {
        var components = URLComponents(string: base + "/food/\(id)")!
        components.queryItems = [URLQueryItem(name: "api_key", value: FoodLookupKeys.usda)]
        let object = try await FoodLookupHTTP.json(components.url!, service: name)
        return parsePortions(object, per100: per100)
    }

    static func parseSearch(_ object: Any) -> [FoodLookupResult] {
        guard let foods = (object as? [String: Any])?["foods"] as? [[String: Any]] else { return [] }
        return foods.compactMap(parseFood)
    }

    /// Search results give nutrients per 100 g (per 100 mL for some drinks).
    static func parseFood(_ food: [String: Any]) -> FoodLookupResult? {
        guard let id = (food["fdcId"] as? NSNumber)?.intValue,
              let description = food["description"] as? String,
              let per100 = macros(food["foodNutrients"])
        else { return nil }
        let dataType = food["dataType"] as? String
        let brand = (food["brandName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (food["brandOwner"] as? String)

        var servings: [FoodServingOption] = []
        let unit = (food["servingSizeUnit"] as? String ?? "").lowercased()
        let isVolume = unit == "ml" || unit == "mlt"
        if let size = FoodLookupFormat.number(food["servingSize"]), size > 0 {
            let household = (food["householdServingFullText"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            let amount = MealAmountFormat.number(size) + (isVolume ? " mL" : " g")
            servings.append(FoodServingOption(
                label: household.isEmpty ? amount : household.lowercased(),
                grams: isVolume ? nil : size,
                milliliters: isVolume ? size : nil,
                macros: per100.scaled(by: size / 100)
            ))
        }
        for measure in food["foodMeasures"] as? [[String: Any]] ?? [] {
            guard let grams = FoodLookupFormat.number(measure["gramWeight"]), grams > 0,
                  let text = measure["disseminationText"] as? String,
                  !text.isEmpty, text.lowercased() != "quantity not specified"
            else { continue }
            servings.append(FoodServingOption(label: text, grams: grams, macros: per100.scaled(by: grams / 100)))
        }
        servings.append(FoodServingOption(
            label: isVolume ? "100 mL" : "100 g",
            grams: isVolume ? nil : 100,
            milliliters: isVolume ? 100 : nil,
            macros: per100
        ))
        return FoodLookupResult(
            id: "usda-\(id)",
            name: FoodLookupFormat.tidyName(description),
            brand: brand.map(FoodLookupFormat.tidyName),
            source: .usda,
            detail: dataType.map { $0 == "Survey (FNDDS)" ? "Survey" : $0 },
            servings: servings,
            usdaID: id
        )
    }

    /// Carbs, fat and protein from a list of nutrients in either the search or the full-record form; nil
    /// without carbs.
    static func macros(_ value: Any?) -> MealMacros? {
        guard let nutrients = value as? [[String: Any]] else { return nil }
        var found: [Int: Double] = [:]
        for nutrient in nutrients {
            let inner = nutrient["nutrient"] as? [String: Any]
            guard let id = (nutrient["nutrientId"] as? NSNumber)?.intValue ?? (inner?["id"] as? NSNumber)?.intValue,
                  let amount = FoodLookupFormat.number(nutrient["value"]) ?? FoodLookupFormat.number(nutrient["amount"])
            else { continue }
            if found[id] == nil { found[id] = amount }
        }
        guard let carbs = carbIDs.lazy.compactMap({ found[$0] }).first else { return nil }
        return MealMacros(carbs: carbs, fat: found[fatID] ?? 0, protein: found[proteinID] ?? 0)
    }

    static func parsePortions(_ object: Any, per100: MealMacros) -> [FoodServingOption] {
        guard let portions = (object as? [String: Any])?["foodPortions"] as? [[String: Any]] else { return [] }
        return portions.compactMap { portion in
            guard let grams = FoodLookupFormat.number(portion["gramWeight"]), grams > 0 else { return nil }
            let description = (portion["portionDescription"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            var label = description
            if label.isEmpty || label.lowercased() == "quantity not specified" {
                let amount = FoodLookupFormat.number(portion["amount"]).map(MealAmountFormat.number) ?? "1"
                let unitName = ((portion["measureUnit"] as? [String: Any])?["name"] as? String) ?? ""
                let modifier = (portion["modifier"] as? String ?? "").trimmingCharacters(in: .whitespaces)
                let unit = unitName.isEmpty || unitName.lowercased() == "undetermined" ? modifier : [unitName, modifier]
                    .filter { !$0.isEmpty }.joined(separator: ", ")
                guard !unit.isEmpty else { return nil }
                label = "\(amount) \(unit)"
            }
            return FoodServingOption(label: label, grams: grams, macros: per100.scaled(by: grams / 100))
        }
    }
}

// MARK: - Open Food Facts

enum OpenFoodFacts {
    static let name = "Open Food Facts"
    private static let fields = "code,product_name,brands,serving_size,serving_quantity,serving_quantity_unit,nutriments"

    static func barcode(_ code: String) async throws -> FoodLookupResult? {
        let digits = code.filter(\.isNumber)
        guard !digits.isEmpty,
              let url = URL(string: "https://world.openfoodfacts.org/api/v2/product/\(digits).json?fields=\(fields)")
        else { return nil }
        do {
            let object = try await FoodLookupHTTP.json(url, service: name)
            guard let root = object as? [String: Any],
                  (root["status"] as? NSNumber)?.intValue == 1,
                  let product = root["product"] as? [String: Any]
            else { return nil }
            return parseProduct(product, code: digits)
        } catch FoodLookupError.notFound {
            return nil
        }
    }

    static func search(_ query: String) async throws -> [FoodLookupResult] {
        var components = URLComponents(string: "https://world.openfoodfacts.org/cgi/search.pl")!
        components.queryItems = [
            URLQueryItem(name: "search_terms", value: query),
            URLQueryItem(name: "search_simple", value: "1"),
            URLQueryItem(name: "action", value: "process"),
            URLQueryItem(name: "json", value: "1"),
            URLQueryItem(name: "page_size", value: "20"),
            URLQueryItem(name: "fields", value: fields),
        ]
        let object = try await FoodLookupHTTP.json(components.url!, service: name, timeout: 25)
        guard let products = (object as? [String: Any])?["products"] as? [[String: Any]] else { return [] }
        return products.compactMap { parseProduct($0, code: $0["code"] as? String ?? UUID().uuidString) }
    }

    /// A product, or nil without a name or carbs.
    static func parseProduct(_ product: [String: Any], code: String) -> FoodLookupResult? {
        let name = (product["product_name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let nutriments = product["nutriments"] as? [String: Any] else { return nil }
        func value(_ key: String) -> Double? { FoodLookupFormat.number(nutriments[key]) }

        let per100 = value("carbohydrates_100g").map {
            MealMacros(carbs: $0, fat: value("fat_100g") ?? 0, protein: value("proteins_100g") ?? 0)
        }
        let perServing = value("carbohydrates_serving").map {
            MealMacros(carbs: $0, fat: value("fat_serving") ?? 0, protein: value("proteins_serving") ?? 0)
        }
        guard per100 != nil || perServing != nil else { return nil }

        let servingText = (product["serving_size"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        let quantity = FoodLookupFormat.number(product["serving_quantity"])
        let unit = (product["serving_quantity_unit"] as? String)?.lowercased()
            ?? (servingText.lowercased().contains("ml") ? "ml" : "g")
        let isVolume = unit == "ml" || unit == "cl" || unit == "l"
        let size = quantity.map { unit == "cl" ? $0 * 10 : unit == "l" ? $0 * 1000 : $0 }

        var servings: [FoodServingOption] = []
        if let size, size > 0, let macros = perServing ?? per100?.scaled(by: size / 100) {
            servings.append(FoodServingOption(
                label: servingLabel(servingText) ?? MealAmountFormat.number(size) + (isVolume ? " mL" : " g"),
                grams: isVolume ? nil : size,
                milliliters: isVolume ? size : nil,
                macros: macros
            ))
        } else if let perServing {
            servings.append(FoodServingOption(label: servingLabel(servingText) ?? "1 serving", macros: perServing))
        }
        if let per100 {
            servings.append(FoodServingOption(
                label: isVolume ? "100 mL" : "100 g",
                grams: isVolume ? nil : 100,
                milliliters: isVolume ? 100 : nil,
                macros: per100
            ))
        }
        let brand = (product["brands"] as? String)?
            .split(separator: ",").first
            .map { $0.trimmingCharacters(in: .whitespaces) }
        return FoodLookupResult(
            id: "off-\(code)",
            name: name,
            brand: brand,
            source: .openFoodFacts,
            detail: nil,
            servings: servings,
            usdaID: nil
        )
    }

    /// "1 cup (30 g)" gives "1 cup"; a serving given only as a weight gives nil.
    static func servingLabel(_ text: String) -> String? {
        let base = text.split(separator: "(").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        guard !base.isEmpty else { return nil }
        let isWeightOnly = base.range(of: #"^\d+([.,]\d+)?\s*(g|gr|ml|cl|l|oz)$"#, options: [.regularExpression, .caseInsensitive]) != nil
        return isWeightOnly ? nil : base
    }
}

// MARK: - Combined

enum FoodLookup {
    /// Open Food Facts first, which covers most packaged foods, then USDA's branded foods.
    static func barcode(_ code: String) async throws -> FoodLookupResult {
        var failure: Error?
        do {
            if let found = try await OpenFoodFacts.barcode(code) { return found }
        } catch {
            failure = error
        }
        do {
            if let found = try await USDAFoodData.barcode(code) { return found }
        } catch {
            failure = failure ?? error
        }
        throw failure ?? FoodLookupError.notFound
    }

    /// USDA and Open Food Facts together. A source that fails is left out unless both fail.
    static func search(_ query: String) async -> (results: [FoodLookupResult], problems: [String]) {
        async let usda = capture { try await USDAFoodData.search(query) }
        // Open Food Facts' search is often briefly overloaded, so one failure gets one retry.
        async let off = capture {
            do {
                return try await OpenFoodFacts.search(query)
            } catch {
                try await Task.sleep(nanoseconds: 1_500_000_000)
                return try await OpenFoodFacts.search(query)
            }
        }
        let (usdaResult, offResult) = await (usda, off)
        var results: [FoodLookupResult] = []
        var problems: [String] = []
        switch usdaResult {
        case let .success(found): results += found
        case let .failure(error): problems.append(error.localizedDescription)
        }
        switch offResult {
        case let .success(found): results += found
        case let .failure(error): problems.append(error.localizedDescription)
        }
        return (results, problems)
    }

    private static func capture(_ work: () async throws -> [FoodLookupResult]) async -> Result<[FoodLookupResult], Error> {
        do {
            return try await .success(work())
        } catch {
            return .failure(error)
        }
    }
}

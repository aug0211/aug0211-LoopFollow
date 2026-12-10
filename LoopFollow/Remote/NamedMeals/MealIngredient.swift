// LoopFollow
// MealIngredient.swift

import Foundation

/// A food used to build saved meals, with its carbs, fat and protein for one serving. Shared across devices as a
/// Nightscout food record (`lfIngredientId`). Ingredients are not meals: they are not offered when entering a meal,
/// matched against entered macros or sent to the Watch.
struct MealIngredient: Codable, Equatable, Identifiable {
    let id: String
    var name: String
    /// How one serving is described, such as "1 cup" or "2 slices".
    var servingLabel: String
    /// The weight of one serving, when known, so amounts can be given in grams.
    var servingGrams: Double?
    /// The volume of one serving, for drinks and other liquids, so amounts can be given in mL or fl oz.
    var servingMilliliters: Double?
    var carbs: Double
    var fat: Double
    var protein: Double
    let createdAt: Date
    /// Nightscout `_id` of the matching food record, once uploaded.
    var nightscoutID: String?

    var macros: MealMacros {
        MealMacros(carbs: carbs, fat: fat, protein: protein)
    }

    /// "1 cup (148 g)", "8 fl oz (240 mL)" or "1 serving".
    var servingText: String {
        var parts: [String] = []
        if let servingGrams { parts.append(MealAmountFormat.number(servingGrams) + " g") }
        if let servingMilliliters { parts.append(MealAmountFormat.number(servingMilliliters) + " mL") }
        let label = servingLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = label.isEmpty ? "1 serving" : label
        return parts.isEmpty ? base : "\(base) (\(parts.joined(separator: ", ")))"
    }
}

/// Carbs, fat and protein in grams, unrounded so sums of many items stay exact.
struct MealMacros: Equatable {
    var carbs: Double
    var fat: Double
    var protein: Double

    static let zero = MealMacros(carbs: 0, fat: 0, protein: 0)

    static func + (lhs: MealMacros, rhs: MealMacros) -> MealMacros {
        MealMacros(carbs: lhs.carbs + rhs.carbs, fat: lhs.fat + rhs.fat, protein: lhs.protein + rhs.protein)
    }

    func scaled(by factor: Double) -> MealMacros {
        MealMacros(carbs: carbs * factor, fat: fat * factor, protein: protein * factor)
    }

    var roundedCarbs: Int { Int(carbs.rounded()) }
    var roundedFat: Int { Int(fat.rounded()) }
    var roundedProtein: Int { Int(protein.rounded()) }
}

/// How an amount of an item is given.
enum MealAmountUnit: String, Codable, CaseIterable, Identifiable {
    case servings
    case grams
    case milliliters
    case fluidOunces

    var id: String { rawValue }

    static let millilitersPerFluidOunce = 29.5735

    var shortName: String {
        switch self {
        case .servings: return "serving"
        case .grams: return "g"
        case .milliliters: return "mL"
        case .fluidOunces: return "fl oz"
        }
    }
}

/// An item worked out from a photo rather than kept as an ingredient: its name and the carbs, fat and protein in
/// `grams` of it, as estimated.
struct MealEstimate: Codable, Equatable {
    var name: String
    /// The weight the macros are for; 0 when no weight was estimated, so the item is measured in servings.
    var grams: Double
    var carbs: Double
    var fat: Double
    var protein: Double

    var macros: MealMacros {
        MealMacros(carbs: carbs, fat: fat, protein: protein)
    }
}

/// One item in a built meal: an ingredient, another saved meal, or an estimated item, and how much of it.
struct MealComponent: Codable, Equatable, Identifiable {
    /// Identifies the row; an item may appear more than once.
    let id: String
    /// The ingredient's or saved meal's ID; the row's own ID for an estimated item.
    var itemID: String
    /// True for a saved meal used as an item, which is measured in servings only.
    var isMeal: Bool
    var amount: Double
    var unit: MealAmountUnit
    /// Set for an item estimated from a photo, which carries its own macros.
    var estimate: MealEstimate?

    init(
        id: String = UUID().uuidString,
        itemID: String,
        isMeal: Bool,
        amount: Double,
        unit: MealAmountUnit,
        estimate: MealEstimate? = nil
    ) {
        self.id = id
        self.itemID = itemID
        self.isMeal = isMeal
        self.amount = amount
        self.unit = unit
        self.estimate = estimate
    }

    /// An estimated item at its estimated weight, or at 1 serving when no weight was estimated.
    static func estimated(_ estimate: MealEstimate) -> MealComponent {
        let id = UUID().uuidString
        return estimate.grams > 0
            ? MealComponent(id: id, itemID: id, isMeal: false, amount: estimate.grams, unit: .grams, estimate: estimate)
            : MealComponent(id: id, itemID: id, isMeal: false, amount: 1, unit: .servings, estimate: estimate)
    }
}

/// Totals and amounts for built meals.
enum MealComposition {
    /// Nesting deeper than this is treated as a loop.
    static let maxDepth = 6

    /// The units an estimated item can be measured in: grams when a weight was estimated, and servings, where one
    /// serving is the whole estimated amount.
    static func units(for estimate: MealEstimate) -> [MealAmountUnit] {
        estimate.grams > 0 ? [.grams, .servings] : [.servings]
    }

    /// The units an ingredient can be measured in: servings always, grams when a serving's weight is known, mL and
    /// fl oz when its volume is known.
    static func units(for ingredient: MealIngredient) -> [MealAmountUnit] {
        var units: [MealAmountUnit] = [.servings]
        if (ingredient.servingGrams ?? 0) > 0 { units.append(.grams) }
        if (ingredient.servingMilliliters ?? 0) > 0 { units += [.fluidOunces, .milliliters] }
        return units
    }

    /// How many servings `amount` in `unit` is, or nil when the ingredient can't be measured that way.
    static func servings(_ amount: Double, _ unit: MealAmountUnit, of ingredient: MealIngredient) -> Double? {
        switch unit {
        case .servings:
            return amount
        case .grams:
            guard let grams = ingredient.servingGrams, grams > 0 else { return nil }
            return amount / grams
        case .milliliters:
            guard let milliliters = ingredient.servingMilliliters, milliliters > 0 else { return nil }
            return amount / milliliters
        case .fluidOunces:
            guard let milliliters = ingredient.servingMilliliters, milliliters > 0 else { return nil }
            return amount * MealAmountUnit.millilitersPerFluidOunce / milliliters
        }
    }

    /// The amount in `unit` that is `servings` servings, or nil when the ingredient can't be measured that way.
    static func amount(servings: Double, in unit: MealAmountUnit, of ingredient: MealIngredient) -> Double? {
        guard let perUnit = self.servings(1, unit, of: ingredient), perUnit > 0 else { return nil }
        return servings / perUnit
    }

    /// The macros of one item, or nil when its ingredient or meal is missing or its amount can't be worked out.
    static func macros(
        of component: MealComponent,
        ingredients: [String: MealIngredient],
        meals: [String: NamedMeal],
        depth: Int = 0
    ) -> MealMacros? {
        guard component.amount >= 0, depth < maxDepth else { return nil }
        if let estimate = component.estimate {
            switch component.unit {
            case .grams where estimate.grams > 0:
                return estimate.macros.scaled(by: component.amount / estimate.grams)
            case .servings:
                return estimate.macros.scaled(by: component.amount)
            default:
                return nil
            }
        }
        if component.isMeal {
            guard let meal = meals[component.itemID], component.unit == .servings else { return nil }
            return mealMacros(meal, ingredients: ingredients, meals: meals, depth: depth + 1)?.scaled(by: component.amount)
        }
        guard let ingredient = ingredients[component.itemID],
              let servings = servings(component.amount, component.unit, of: ingredient)
        else { return nil }
        return ingredient.macros.scaled(by: servings)
    }

    /// A saved meal's macros: worked out from its items when it is built from them, else as saved.
    static func mealMacros(
        _ meal: NamedMeal,
        ingredients: [String: MealIngredient],
        meals: [String: NamedMeal],
        depth: Int = 0
    ) -> MealMacros? {
        guard let components = meal.components, !components.isEmpty else {
            return MealMacros(carbs: Double(meal.carbs), fat: Double(meal.fat), protein: Double(meal.protein))
        }
        return totals(components, ingredients: ingredients, meals: meals, depth: depth)
    }

    /// The sum of all items, or nil when any item can't be worked out.
    static func totals(
        _ components: [MealComponent],
        ingredients: [String: MealIngredient],
        meals: [String: NamedMeal],
        depth: Int = 0
    ) -> MealMacros? {
        var sum = MealMacros.zero
        for component in components {
            guard let macros = macros(of: component, ingredients: ingredients, meals: meals, depth: depth) else { return nil }
            sum = sum + macros
        }
        return sum
    }

    /// True when `mealID` is `components` themselves or appears anywhere inside them, so adding it would make a loop.
    static func contains(mealID: String, in components: [MealComponent], meals: [String: NamedMeal], depth: Int = 0) -> Bool {
        guard depth < maxDepth else { return true }
        for component in components where component.isMeal && component.estimate == nil {
            if component.itemID == mealID { return true }
            if let inner = meals[component.itemID]?.components,
               contains(mealID: mealID, in: inner, meals: meals, depth: depth + 1)
            {
                return true
            }
        }
        return false
    }

    /// True when any saved meal uses the item.
    static func isUsed(itemID: String, isMeal: Bool, in meals: [NamedMeal]) -> Bool {
        meals.contains { meal in
            (meal.components ?? []).contains { $0.estimate == nil && $0.itemID == itemID && $0.isMeal == isMeal }
        }
    }
}

enum MealAmountFormat {
    /// "1", "1.5", "0.25", "148": at most 2 decimals, none when whole.
    static func number(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 2
        formatter.minimumFractionDigits = 0
        formatter.locale = Locale.current
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    /// Reads a typed amount: "1.5", "1,5", "½", "1/2" or "1 1/2". Nil when it isn't a number.
    static func parse(_ text: String) -> Double? {
        var cleaned = text.trimmingCharacters(in: .whitespaces)
        let fractions: [String: String] = ["½": " 1/2", "⅓": " 1/3", "⅔": " 2/3", "¼": " 1/4", "¾": " 3/4", "⅛": " 1/8"]
        for (symbol, value) in fractions {
            cleaned = cleaned.replacingOccurrences(of: symbol, with: value)
        }
        cleaned = cleaned.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty else { return nil }
        var total = 0.0
        for part in cleaned.split(separator: " ") {
            if part.contains("/") {
                let pieces = part.split(separator: "/")
                guard pieces.count == 2, let top = Double(pieces[0]), let bottom = Double(pieces[1]), bottom > 0 else { return nil }
                total += top / bottom
            } else {
                guard let value = Double(part) else { return nil }
                total += value
            }
        }
        return total.isFinite && total >= 0 ? total : nil
    }

    /// "1.5 servings", "60 g", "8 fl oz".
    static func amount(_ amount: Double, _ unit: MealAmountUnit) -> String {
        let value = number(amount)
        if unit == .servings { return amount == 1 ? "1 serving" : "\(value) servings" }
        return "\(value) \(unit.shortName)"
    }
}

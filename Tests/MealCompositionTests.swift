// LoopFollow
// MealCompositionTests.swift

import Foundation
@testable import LoopFollow
import Testing

struct MealCompositionTests {
    private static let blueberries = MealIngredient(
        id: "b", name: "Blueberries", servingLabel: "1 cup", servingGrams: 148, servingMilliliters: nil,
        carbs: 21, fat: 0.5, protein: 1.1, createdAt: Date(), nightscoutID: nil
    )
    private static let milk = MealIngredient(
        id: "m", name: "Milk", servingLabel: "1 cup", servingGrams: nil, servingMilliliters: 240,
        carbs: 12, fat: 8, protein: 8, createdAt: Date(), nightscoutID: nil
    )

    @Test func unitsFollowTheServing() {
        #expect(MealComposition.units(for: Self.blueberries) == [.servings, .grams])
        #expect(MealComposition.units(for: Self.milk) == [.servings, .fluidOunces, .milliliters])
    }

    @Test func amountsConvertToServings() throws {
        #expect(MealComposition.servings(74, .grams, of: Self.blueberries) == 0.5)
        let ounces = try #require(MealComposition.servings(8, .fluidOunces, of: Self.milk))
        #expect(abs(ounces - 8 * 29.5735 / 240) < 1e-9)
        #expect(MealComposition.servings(10, .grams, of: Self.milk) == nil)
    }

    @Test func totalsAddUpIncludingSavedMeals() throws {
        let granola = NamedMeal(id: "g", name: "Granola", carbs: 30, fat: 6, protein: 4, createdAt: Date(), nightscoutID: nil)
        let components = [
            MealComponent(itemID: "b", isMeal: false, amount: 74, unit: .grams),
            MealComponent(itemID: "g", isMeal: true, amount: 0.5, unit: .servings),
        ]
        let totals = try #require(MealComposition.totals(components, ingredients: ["b": Self.blueberries], meals: ["g": granola]))
        #expect(abs(totals.carbs - 25.5) < 1e-9)
        #expect(totals.roundedCarbs == 26)
    }

    @Test func missingItemsMakeNoTotal() {
        let components = [MealComponent(itemID: "x", isMeal: false, amount: 1, unit: .servings)]
        #expect(MealComposition.totals(components, ingredients: [:], meals: [:]) == nil)
    }

    @Test func mealsCannotContainThemselves() {
        let inner = NamedMeal(id: "a", name: "A", carbs: 0, fat: 0, protein: 0, createdAt: Date(), nightscoutID: nil,
                              components: [MealComponent(itemID: "b", isMeal: true, amount: 1, unit: .servings)])
        #expect(MealComposition.contains(mealID: "b", in: inner.components ?? [], meals: ["a": inner]))
        #expect(!MealComposition.contains(mealID: "c", in: inner.components ?? [], meals: ["a": inner]))
    }

    @Test func typedAmounts() {
        #expect(MealAmountFormat.parse("1 1/2") == 1.5)
        #expect(MealAmountFormat.parse("½") == 0.5)
        #expect(MealAmountFormat.parse("0,75") == 0.75)
        #expect(MealAmountFormat.parse("abc") == nil)
    }

    @Test func impossibleServingIsCaught() {
        #expect(MealBuilderFormat.servingProblem(carbs: 30, fat: 5, protein: 5, grams: 20) != nil)
        #expect(MealBuilderFormat.servingProblem(carbs: 21, fat: 0.5, protein: 1.1, grams: 148) == nil)
    }
}

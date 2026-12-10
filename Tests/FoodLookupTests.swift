// LoopFollow
// FoodLookupTests.swift

import Foundation
@testable import LoopFollow
import Testing

struct FoodLookupTests {
    private func close(_ value: Double?, _ expected: Double) -> Bool {
        guard let value else { return false }
        return abs(value - expected) < 1e-6
    }

    // MARK: Label text

    @Test func readsAUSLabel() {
        let lines = [
            "Nutrition Facts",
            "8 servings per container",
            "Serving size 2/3 cup (55g)",
            "Calories 230",
            "Total Fat 8g 10%",
            "Saturated Fat 1g 5%",
            "Sodium 160mg 7%",
            "Total Carbohydrate 37g 13%",
            "Dietary Fiber 4g 14%",
            "Protein 3g",
        ]
        let values = NutritionLabelReader.parse(lines)
        #expect(values.servingLabel == "2/3 cup")
        #expect(values.servingGrams == 55)
        #expect(values.carbs == 37)
        #expect(values.fat == 8)
        #expect(values.protein == 3)
    }

    @Test func readsValuesOnTheNextLineAndLetterO() {
        let lines = [
            "Serving Size 1 bottle (355 mL)",
            "Total Fat Og",
            "Total Carb.",
            "<1g",
            "Protein 0 g",
        ]
        let values = NutritionLabelReader.parse(lines)
        #expect(values.servingLabel == "1 bottle")
        #expect(values.servingMilliliters == 355)
        #expect(values.fat == 0)
        #expect(values.carbs == 0.5)
        #expect(values.protein == 0)
    }

    @Test func ignoresMilligrams() {
        #expect(NutritionLabelReader.gramsValue(in: "Sodium 250mg") == nil)
        #expect(NutritionLabelReader.gramsValue(in: "Cholesterol 5 mg 2%") == nil)
        #expect(NutritionLabelReader.gramsValue(in: "Total Fat 3.5g") == 3.5)
    }

    @Test func rowsJoinColumnsLeftToRight() {
        let pieces = [
            NutritionLabelReader.TextPiece(text: "37g", minX: 0.7, midY: 0.501, height: 0.02),
            NutritionLabelReader.TextPiece(text: "Total Carbohydrate", minX: 0.1, midY: 0.5, height: 0.02),
            NutritionLabelReader.TextPiece(text: "Protein 3g", minX: 0.1, midY: 0.45, height: 0.02),
        ]
        #expect(NutritionLabelReader.rows(pieces) == ["Total Carbohydrate 37g", "Protein 3g"])
    }

    // MARK: Open Food Facts

    @Test func readsAnOpenFoodFactsProduct() throws {
        let product: [String: Any] = [
            "product_name": "Honey Nut Cheerios",
            "brands": "General Mills, Cheerios",
            "serving_size": "1 cup (37 g)",
            "serving_quantity": "37",
            "nutriments": [
                "carbohydrates_100g": 78.4,
                "fat_100g": 5.4,
                "proteins_100g": 8.1,
            ],
        ]
        let result = try #require(OpenFoodFacts.parseProduct(product, code: "016000275287"))
        #expect(result.title == "Honey Nut Cheerios · General Mills")
        #expect(result.servings.count == 2)
        let serving = result.servings[0]
        #expect(serving.label == "1 cup")
        #expect(serving.grams == 37)
        #expect(close(serving.macros.carbs, 78.4 * 0.37))
        #expect(result.servings[1].label == "100 g")
    }

    @Test func skipsProductsWithoutCarbs() {
        #expect(OpenFoodFacts.parseProduct(["product_name": "Water", "nutriments": [String: Any]()], code: "1") == nil)
        #expect(OpenFoodFacts.servingLabel("30 g") == nil)
        #expect(OpenFoodFacts.servingLabel("2 cookies (30 g)") == "2 cookies")
    }

    // MARK: USDA

    @Test func readsAUSDASearchResult() throws {
        let response: [String: Any] = [
            "foods": [[
                "fdcId": 2_345_678,
                "description": "BLUEBERRIES, RAW",
                "dataType": "Survey (FNDDS)",
                "foodNutrients": [
                    ["nutrientId": 1005, "value": 14.5],
                    ["nutrientId": 1004, "value": 0.33],
                    ["nutrientId": 1003, "value": 0.74],
                ],
                "foodMeasures": [
                    ["disseminationText": "1 cup", "gramWeight": 148],
                    ["disseminationText": "Quantity not specified", "gramWeight": 100],
                ],
            ]],
        ]
        let results = USDAFoodData.parseSearch(response)
        #expect(results.count == 1)
        let food = try #require(results.first)
        #expect(food.name == "Blueberries, Raw")
        #expect(food.detail == "Survey")
        #expect(food.servings.map(\.label) == ["1 cup", "100 g"])
        #expect(close(food.servings[0].macros.carbs, 14.5 * 1.48))
    }

    @Test func readsABrandedDrinkByVolume() throws {
        let food: [String: Any] = [
            "fdcId": 1,
            "description": "ORANGE JUICE",
            "dataType": "Branded",
            "brandOwner": "Tropicana",
            "servingSize": 240,
            "servingSizeUnit": "MLT",
            "householdServingFullText": "8 fl oz",
            "foodNutrients": [["nutrientId": 1005, "value": 10.8]],
        ]
        let result = try #require(USDAFoodData.parseFood(food))
        let serving = result.servings[0]
        #expect(serving.milliliters == 240)
        #expect(serving.grams == nil)
        #expect(close(serving.macros.carbs, 25.92))
        let draft = result.draft(serving)
        #expect(draft.servingMilliliters == 240)
        #expect(draft.carbs == 25.9)
    }

    @Test func readsUSDAPortions() {
        let record: [String: Any] = [
            "foodPortions": [
                ["gramWeight": 148, "amount": 1, "modifier": "cup", "measureUnit": ["name": "undetermined"]],
                ["gramWeight": 1.4, "portionDescription": "1 berry"],
            ],
        ]
        let portions = USDAFoodData.parsePortions(record, per100: MealMacros(carbs: 14.5, fat: 0, protein: 0))
        #expect(portions.map(\.label) == ["1 cup", "1 berry"])
    }

    @Test func usdaQueriesArePlainWords() {
        #expect(USDAFoodData.searchWords("Ben & Jerry's \"Half Baked\" 1/2 cup") == "Ben Jerrys Half Baked 1 2 cup")
        #expect(USDAFoodData.searchWords("pb&j") == "pb j")
        #expect(USDAFoodData.searchWords(" & ") == "")
    }

    @Test func barcodesCompareWithoutLeadingZeros() {
        #expect(FoodLookupFormat.barcodeKey("0016000275287") == FoodLookupFormat.barcodeKey("016000275287"))
    }

    // MARK: Photo estimates

    @Test func readsClaudesAnswer() throws {
        let response: [String: Any] = [
            "stop_reason": "end_turn",
            "content": [
                ["type": "thinking", "thinking": ""],
                ["type": "text", "text": #"{"items":[{"name":"Rice","grams":180,"carbs":50,"fat":0.5,"protein":4,"confidence":"medium"}],"note":""}"#],
            ],
        ]
        let result = try MealPhotoEstimator.parseMeal(MealPhotoEstimator.answer(response))
        #expect(result.items.count == 1)
        #expect(result.items[0].name == "Rice")
        #expect(result.items[0].grams == 180)
    }

    @Test func readsChatGPTsAnswer() throws {
        let response: [String: Any] = [
            "choices": [[
                "finish_reason": "stop",
                "message": ["role": "assistant", "content": #"{"items":[],"note":"No food."}"#],
            ]],
        ]
        let result = try MealPhotoEstimator.parseMeal(MealPhotoEstimator.chatGPTAnswer(response))
        #expect(result.items.isEmpty)
        #expect(result.note == "No food.")
        #expect(throws: MealPhotoError.self) {
            try MealPhotoEstimator.chatGPTAnswer(["choices": [["message": ["refusal": "Can't help."]]]])
        }
    }

    @Test func readsGeminisAnswer() throws {
        let response: [String: Any] = [
            "candidates": [[
                "finishReason": "STOP",
                "content": ["parts": [["text": #"{"items":[{"name":"Toast","grams":30,"carbs":14,"fat":1,"protein":3,"confidence":"high"}],"note":""}"#]]],
            ]],
        ]
        let result = try MealPhotoEstimator.parseMeal(MealPhotoEstimator.geminiAnswer(response))
        #expect(result.items.first?.carbs == 14)
        #expect(throws: MealPhotoError.self) {
            try MealPhotoEstimator.geminiAnswer(["candidates": [["finishReason": "SAFETY"]]])
        }
    }

    @Test func geminiSchemaDropsUnsupportedFields() throws {
        let schema: [String: Any] = [
            "type": "object",
            "properties": ["items": ["type": "array", "items": ["type": "object", "additionalProperties": false]]],
            "additionalProperties": false,
        ]
        let converted = MealPhotoEstimator.geminiSchema(schema)
        #expect(converted["type"] as? String == "OBJECT")
        #expect(converted["additionalProperties"] == nil)
        let items = try #require((converted["properties"] as? [String: Any])?["items"] as? [String: Any])
        let inner = try #require(items["items"] as? [String: Any])
        #expect(inner["type"] as? String == "OBJECT")
        #expect(inner["additionalProperties"] == nil)
    }

    @Test func refusalsAreReported() {
        #expect(throws: MealPhotoError.self) {
            try MealPhotoEstimator.answer(["stop_reason": "refusal", "content": [[String: Any]]()])
        }
    }

    @Test func estimatesScaleWithWeight() throws {
        let estimate = MealEstimate(name: "Fries", grams: 120, carbs: 48, fat: 18, protein: 4)
        var component = MealComponent.estimated(estimate)
        #expect(component.unit == .grams)
        component.amount = 60
        let macros = try #require(MealComposition.macros(of: component, ingredients: [:], meals: [:]))
        #expect(macros.carbs == 24)
        #expect(!MealComposition.isUsed(itemID: component.itemID, isMeal: false, in: [
            NamedMeal(id: "m", name: "Lunch", carbs: 24, fat: 9, protein: 2, createdAt: Date(), nightscoutID: nil),
        ]))
    }
}

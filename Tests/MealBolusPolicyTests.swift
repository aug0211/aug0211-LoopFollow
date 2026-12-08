// LoopFollow
// MealBolusPolicyTests.swift

import Foundation
@testable import LoopFollow
import Testing

struct MealBolusPolicyTests {
    @Test("A recommendation alone does not select insulin")
    func zeroSelection() {
        #expect(MealBolusPolicy.amountToSend(enteredAmount: 0, mealWithBolus: true) == 0)
        #expect(MealBolusPolicy.commandBolus(enteredAmount: 0) == nil)
    }

    @Test("Explicit calculator, manual, and Quick-Pick selections retain their exact amount")
    func explicitSelection() {
        for amount in [0.05, 1.5, 2.15, 3.25] {
            #expect(MealBolusPolicy.amountToSend(enteredAmount: amount, mealWithBolus: true) == amount)
            #expect(MealBolusPolicy.commandBolus(enteredAmount: amount) == Decimal(amount))
        }
    }

    @Test("Disabled meal boluses override any stale or saved positive amount")
    func disabledMealBolus() {
        #expect(MealBolusPolicy.amountToSend(enteredAmount: 2.15, mealWithBolus: false) == 0)
    }

    @Test("A meal with an adjusted time keeps its bolus_amount")
    func adjustedTimePayload() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let payload = CommandPayload(
            user: "Test", commandType: .meal, timestamp: 1_799_999_000,
            bolusAmount: MealBolusPolicy.commandBolus(enteredAmount: 2.15),
            carbs: 45, protein: 20, fat: 12, scheduledTime: date.timeIntervalSince1970
        )
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(payload)) as? [String: Any])
        let bolus = try #require((json["bolus_amount"] as? NSNumber)?.doubleValue)
        #expect(abs(bolus - 2.15) < 0.0001)
        #expect(json["carbs"] as? Int == 45)
        #expect(json["scheduled_time"] as? Double == date.timeIntervalSince1970)
    }

    @Test("Invalid amounts cannot become a command")
    func invalidAmounts() {
        for amount in [-1, Double.nan, Double.infinity] {
            #expect(MealBolusPolicy.commandBolus(enteredAmount: amount) == nil)
        }
    }
}

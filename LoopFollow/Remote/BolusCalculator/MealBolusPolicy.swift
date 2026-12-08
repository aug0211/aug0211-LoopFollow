// LoopFollow
// MealBolusPolicy.swift

import Foundation

/// The selected amount is the only source of insulin for a meal command.
/// A meal with an adjusted time keeps its bolus, which Trio enacts right away.
enum MealBolusPolicy {
    static func commandBolus(enteredAmount: Double) -> Decimal? {
        let amount = amountToSend(enteredAmount: enteredAmount, mealWithBolus: true)
        return amount > 0 ? Decimal(amount) : nil
    }

    static func amountToSend(enteredAmount: Double, mealWithBolus: Bool) -> Double {
        guard mealWithBolus, enteredAmount.isFinite, enteredAmount > 0 else { return 0 }
        return enteredAmount
    }
}

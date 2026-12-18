// LoopFollow
// NamedMealStore.swift

import Foundation

/// Named meals and the meals sent from LoopFollow, kept on the device and, when
/// the Nightscout token can write, shared through Nightscout:
/// - the meal library as Nightscout food records (`lfMealId`),
/// - each named meal as a Nightscout "Note" treatment (`lfOccurrenceId`).
/// The loop's own carb entry is never changed, and the note carries no `carbs`
/// field, so it can't be counted as carbs.
final class NamedMealStore {
    static let shared = NamedMealStore()

    private static let keepOccurrences: TimeInterval = 365 * 24 * 3600
    /// Every device sees meals eaten in the last 6 months, whoever entered them. The
    /// full 6 months are fetched at most every 12 hours; syncs in between fetch the
    /// last 30 days, which is where new and edited meals are.
    private static let fullSyncDays = 183
    private static let recentSyncDays = 30
    private static let fullSyncInterval: TimeInterval = 12 * 3600

    private init() {}

    var meals: [NamedMeal] {
        get { Storage.shared.namedMeals.value }
        set { Storage.shared.namedMeals.value = newValue }
    }

    var occurrences: [MealOccurrence] {
        get { Storage.shared.mealOccurrences.value }
        set { Storage.shared.mealOccurrences.value = newValue }
    }

    // MARK: - Local

    /// Records a meal just sent from LoopFollow and returns it for naming.
    @discardableResult
    func recordSentMeal(carbs: Double, fat: Double, protein: Double, mealTime: Date) -> MealOccurrence {
        let occurrence = MealOccurrence(
            id: UUID().uuidString,
            sentAt: Date(),
            mealTime: mealTime,
            carbs: Int(carbs.rounded()),
            fat: Int(fat.rounded()),
            protein: Int(protein.rounded())
        )
        let cutoff = Date().addingTimeInterval(-Self.keepOccurrences)
        occurrences = occurrences.filter { $0.sentAt >= cutoff } + [occurrence]
        return occurrence
    }

    func occurrence(id: String) -> MealOccurrence? {
        occurrences.first { $0.id == id }
    }

    /// The recorded meal behind a Trio meal entry, if it has one yet.
    func occurrence(for meal: TrioMealTreatment) -> MealOccurrence? {
        NamedMealMatcher.occurrence(
            trioMealID: meal.mealID.uuidString,
            for: Date(timeIntervalSince1970: meal.date),
            carbs: meal.carbsForEdit,
            fat: meal.fat,
            protein: meal.protein,
            in: occurrences
        )
    }

    /// The recorded meal for a Trio meal entry, created when the meal came from
    /// the Watch or Trio, and linked to Trio's meal ID.
    func ensureOccurrence(for meal: TrioMealTreatment) -> MealOccurrence {
        // Only called from editing, which requires Nightscout write access.
        let trioMealID = meal.mealID.uuidString
        if var existing = occurrence(for: meal) {
            if existing.trioMealID != trioMealID {
                existing.trioMealID = trioMealID
                replace(existing)
            }
            return existing
        }
        let mealTime = Date(timeIntervalSince1970: meal.date)
        let occurrence = MealOccurrence(
            id: UUID().uuidString,
            sentAt: mealTime,
            mealTime: mealTime,
            carbs: meal.carbsForEdit,
            fat: meal.fat,
            protein: meal.protein,
            trioMealID: trioMealID
        )
        occurrences = occurrences + [occurrence]
        return occurrence
    }

    func matches(for occurrence: MealOccurrence) -> [NamedMeal] {
        NamedMealMatcher.matches(
            carbs: occurrence.carbs,
            fat: occurrence.fat,
            protein: occurrence.protein,
            in: meals,
            tolerance: Storage.shared.mealMatchTolerance.value
        )
    }

    /// Names a sent meal (an existing saved meal, or a new one) and sets its pre-bolus.
    func save(occurrenceID: String, existingMealID: String?, newName: String?, prebolusMinutes: Int?) {
        // Editing is only offered with Nightscout write access; nothing is kept on the device alone.
        guard canWrite, var occurrence = occurrence(id: occurrenceID) else { return }

        let previousMealID = occurrence.mealID
        var meal: NamedMeal?
        /// Set when the entry's own saved meal is renamed in place (same ID).
        var renamed: (before: NamedMeal, after: NamedMeal)?
        if let existingMealID {
            meal = meals.first { $0.id == existingMealID }
        } else if let newName, !NamedMealFormat.nameKey(newName).isEmpty {
            if let previous = meals.first(where: { $0.id == previousMealID }),
               NamedMealMatcher.renamesInPlace(previous, to: newName, for: occurrence, meals: meals, occurrences: occurrences)
            {
                // The saved meal is only this entry's, so its name was wrong: keep its
                // ID and rename it rather than leave the old name behind.
                var updated = previous
                updated.name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                replace(updated)
                meal = updated
                renamed = (previous, updated)
            } else {
                meal = findOrCreateMeal(name: newName, for: occurrence)
            }
        }

        if let meal {
            occurrence.mealID = meal.id
            occurrence.mealName = meal.name
        }
        if occurrence.prebolusMinutes != prebolusMinutes {
            // The eating start moved, so work out the outcome again.
            occurrence.outcome = nil
        }
        occurrence.prebolusMinutes = prebolusMinutes
        replace(occurrence)

        let saved = occurrence
        Task {
            if let renamed {
                await self.finishRename(renamed, occurrence: saved)
            } else {
                await self.upload(occurrence: saved, meal: meal)
            }
            // Moving the entry to another saved meal can leave its old one unused.
            if let previousMealID, previousMealID != saved.mealID {
                await self.removeIfUnused(mealID: previousMealID, besides: saved.id)
            }
        }
    }

    /// Uploads an in-place rename, unless Nightscout shows the meal was eaten in
    /// entries this device doesn't have (older than its sync): then the old name is
    /// put back and this entry gets a saved meal of its own.
    private func finishRename(_ renamed: (before: NamedMeal, after: NamedMeal), occurrence: MealOccurrence) async {
        guard await hasOtherNotes(mealID: renamed.after.id, besides: occurrence.id) == false else {
            let moved: (MealOccurrence, NamedMeal)? = await MainActor.run {
                self.replace(renamed.before)
                guard var current = self.occurrence(id: occurrence.id) else { return nil }
                let own = self.findOrCreateMeal(name: renamed.after.name, for: current)
                current.mealID = own.id
                current.mealName = own.name
                self.replace(current)
                return (current, own)
            }
            if let moved { await upload(occurrence: moved.0, meal: moved.1) }
            return
        }
        do {
            if renamed.after.nightscoutID == nil {
                var uploaded = renamed.after
                uploaded.nightscoutID = try await createFood(renamed.after)
                let result = uploaded
                await MainActor.run { self.replace(result) }
            } else {
                try await updateFood(renamed.after)
            }
        } catch {
            LogManager.shared.log(category: .nightscout, message: "Saved meal rename failed: \(error.localizedDescription)")
        }
        await upload(occurrence: occurrence, meal: nil)
    }

    /// Deletes a saved meal nothing is eaten under any more, here or in Nightscout.
    private func removeIfUnused(mealID: String, besides occurrenceID: String) async {
        let usedHere = await MainActor.run { self.occurrences.contains { $0.mealID == mealID } }
        guard !usedHere, await hasOtherNotes(mealID: mealID, besides: occurrenceID) == false else { return }
        await MainActor.run { self.delete(mealID: mealID) }
    }

    /// Whether Nightscout has meal notes under `mealID` other than `occurrenceID`'s.
    /// Nil (treated as yes) when it can't be checked, so nothing is renamed or
    /// deleted on a guess.
    private func hasOtherNotes(mealID: String, besides occurrenceID: String) async -> Bool? {
        do {
            let notes = try await fetchArray(path: "/api/v1/treatments.json", query: [
                "find[eventType]": "Note",
                "find[lfMealId]": mealID,
                "count": "50",
            ])
            return notes.contains { ($0["lfOccurrenceId"] as? String) != occurrenceID }
        } catch {
            LogManager.shared.log(category: .nightscout, message: "Saved meal check failed: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - Managing saved meals

    /// Times eaten under each saved meal, from the meals on this device.
    func useCount(ofMeal mealID: String) -> Int {
        occurrences.filter { $0.mealID == mealID }.count
    }

    /// Other saved meals with the same items, in any order or case, such as
    /// "Bobo, P3, Grapes" and "Bobo, Grapes, P3".
    func sameItems(as meal: NamedMeal) -> [NamedMeal] {
        let key = NamedMealFormat.itemsKey(meal.name)
        return meals.filter { $0.id != meal.id && NamedMealFormat.itemsKey($0.name) == key }
    }

    /// Saved meals the meal being entered probably is; see `NamedMealMatcher.suggestions`.
    func suggestions(name: String, carbs: Int, fat: Int, protein: Int, includeFatProtein: Bool) -> [NamedMeal] {
        NamedMealMatcher.suggestions(
            name: name, carbs: carbs, fat: fat, protein: protein,
            in: meals, usage: NamedMealSearch.usage(from: occurrences),
            tolerance: Storage.shared.mealMatchTolerance.value,
            includeFatProtein: includeFatProtein
        )
    }

    /// When a saved meal was last eaten, from the meals on this device.
    func lastEaten(mealID: String) -> Date? {
        occurrences.filter { $0.mealID == mealID }.map(\.mealTime).max()
    }

    /// Renames a saved meal, and every meal eaten under it, for everyone.
    func rename(mealID: String, to newName: String) {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canWrite, !name.isEmpty, var meal = meals.first(where: { $0.id == mealID }), meal.name != name else { return }
        meal.name = name
        replace(meal)
        let changed = relabel(fromMeal: mealID, to: meal)
        let saved = meal
        Task {
            do {
                if saved.nightscoutID == nil {
                    var uploaded = saved
                    uploaded.nightscoutID = try await self.createFood(saved)
                    let result = uploaded
                    await MainActor.run { self.replace(result) }
                } else {
                    try await self.updateFood(saved)
                }
            } catch {
                LogManager.shared.log(category: .nightscout, message: "Saved meal rename failed: \(error.localizedDescription)")
            }
            await self.saveNotes(changed)
        }
    }

    /// Moves every meal eaten under `source` to `target` and removes `source`, for
    /// everyone. Each eaten meal keeps its own carbs, fat and protein.
    func merge(mealID source: String, into target: String) {
        guard canWrite, source != target,
              let targetMeal = meals.first(where: { $0.id == target }),
              let sourceMeal = meals.first(where: { $0.id == source })
        else { return }
        let changed = relabel(fromMeal: source, to: targetMeal)
        meals = meals.filter { $0.id != source }
        // Built meals that used the merged meal use the one it was merged into.
        var all = meals
        var rewired: [String] = []
        for index in all.indices {
            guard var components = all[index].components, components.contains(where: { $0.isMeal && $0.itemID == source }) else { continue }
            for row in components.indices where components[row].isMeal && components[row].itemID == source {
                components[row].itemID = target
            }
            all[index].components = components
            rewired.append(all[index].id)
        }
        if !rewired.isEmpty { meals = all }
        let updated = recalculateBuiltMeals() + rewired
        Task {
            await self.saveNotes(changed)
            await self.deleteFood(sourceMeal)
            await self.uploadMeals(ids: updated)
        }
    }

    /// Removes a saved meal nothing was eaten under, for everyone.
    func delete(mealID: String) {
        guard canWrite, useCount(ofMeal: mealID) == 0, !isUsedInBuiltMeal(mealID: mealID),
              let meal = meals.first(where: { $0.id == mealID })
        else { return }
        meals = meals.filter { $0.id != mealID }
        Task { await self.deleteFood(meal) }
    }

    /// Points every meal eaten under `mealID` at `meal`; returns the changed ones.
    private func relabel(fromMeal mealID: String, to meal: NamedMeal) -> [MealOccurrence] {
        var all = occurrences
        var changed: [MealOccurrence] = []
        for index in all.indices where all[index].mealID == mealID {
            all[index].mealID = meal.id
            all[index].mealName = meal.name
            changed.append(all[index])
        }
        if !changed.isEmpty { occurrences = all }
        return changed
    }

    private func saveNotes(_ changed: [MealOccurrence]) async {
        for occurrence in changed {
            do {
                let nightscoutID = try await saveNote(occurrence)
                if occurrence.nightscoutID == nil, let nightscoutID {
                    await MainActor.run {
                        if var current = self.occurrence(id: occurrence.id) {
                            current.nightscoutID = nightscoutID
                            self.replace(current)
                        }
                    }
                }
            } catch {
                LogManager.shared.log(category: .nightscout, message: "Meal note update failed: \(error.localizedDescription)")
            }
        }
    }

    /// Reuses a saved meal with the same name and macros instead of making a duplicate.
    private func findOrCreateMeal(name: String, for occurrence: MealOccurrence) -> NamedMeal {
        let key = NamedMealFormat.nameKey(name)
        if let existing = meals.first(where: {
            NamedMealFormat.nameKey($0.name) == key
                && $0.carbs == occurrence.carbs && $0.fat == occurrence.fat && $0.protein == occurrence.protein
        }) {
            return existing
        }
        let meal = NamedMeal(
            id: UUID().uuidString,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            carbs: occurrence.carbs,
            fat: occurrence.fat,
            protein: occurrence.protein,
            createdAt: Date(),
            nightscoutID: nil
        )
        meals.append(meal)
        return meal
    }

    private func replace(_ occurrence: MealOccurrence) {
        var all = occurrences
        if let index = all.firstIndex(where: { $0.id == occurrence.id }) {
            all[index] = occurrence
        } else {
            all.append(occurrence)
        }
        occurrences = all
    }

    private func replace(_ meal: NamedMeal) {
        var all = meals
        if let index = all.firstIndex(where: { $0.id == meal.id }) {
            all[index] = meal
        } else {
            all.append(meal)
        }
        meals = all
    }

    // MARK: - Ingredients and built meals

    var ingredients: [MealIngredient] {
        get { Storage.shared.mealIngredients.value }
        set { Storage.shared.mealIngredients.value = newValue }
    }

    private var ingredientsByID: [String: MealIngredient] {
        Dictionary(ingredients.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private var mealsByID: [String: NamedMeal] {
        Dictionary(meals.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// The totals of `components`, or nil when an item is missing or can't be measured as given.
    func totals(of components: [MealComponent]) -> MealMacros? {
        MealComposition.totals(components, ingredients: ingredientsByID, meals: mealsByID)
    }

    func macros(of component: MealComponent) -> MealMacros? {
        MealComposition.macros(of: component, ingredients: ingredientsByID, meals: mealsByID)
    }

    func ingredient(id: String) -> MealIngredient? {
        ingredients.first { $0.id == id }
    }

    /// The item's name, or nil when its ingredient or saved meal is missing.
    func itemName(of component: MealComponent) -> String? {
        if let estimate = component.estimate { return estimate.name }
        return component.isMeal ? mealsByID[component.itemID]?.name : ingredient(id: component.itemID)?.name
    }

    /// True when a built meal uses this saved meal as one of its items.
    func isUsedInBuiltMeal(mealID: String) -> Bool {
        MealComposition.isUsed(itemID: mealID, isMeal: true, in: meals)
    }

    func isUsed(ingredientID: String) -> Bool {
        MealComposition.isUsed(itemID: ingredientID, isMeal: false, in: meals)
    }

    /// True when adding `mealID` to the meal `builtMealID` would put a meal inside itself.
    func wouldLoop(adding mealID: String, to builtMealID: String?, components: [MealComponent]) -> Bool {
        guard let builtMealID else { return false }
        if mealID == builtMealID { return true }
        guard let inner = mealsByID[mealID]?.components else { return false }
        return MealComposition.contains(mealID: builtMealID, in: inner, meals: mealsByID)
    }

    /// Why an ingredient can't be saved under `name`, or nil when it can.
    func ingredientNameProblem(_ name: String, excluding id: String?) -> String? {
        let key = NamedMealFormat.nameKey(name)
        if key.isEmpty { return "Enter a name." }
        if ingredients.contains(where: { $0.id != id && NamedMealFormat.nameKey($0.name) == key }) {
            return "An ingredient with this name already exists."
        }
        return nil
    }

    /// Why a built meal can't be saved under `name`, or nil when it can.
    func mealNameProblem(_ name: String, excluding id: String?) -> String? {
        let key = NamedMealFormat.nameKey(name)
        if key.isEmpty { return "Enter a name." }
        if meals.contains(where: { $0.id != id && NamedMealFormat.nameKey($0.name) == key }) {
            return "A saved meal with this name already exists."
        }
        return nil
    }

    /// Adds or updates an ingredient for everyone, and works out again every meal built with it.
    func saveIngredient(_ ingredient: MealIngredient) {
        guard canWrite else { return }
        var all = ingredients
        if let index = all.firstIndex(where: { $0.id == ingredient.id }) {
            all[index] = ingredient
        } else {
            all.append(ingredient)
        }
        ingredients = all
        let changedMeals = recalculateBuiltMeals()
        Task {
            do {
                if ingredient.nightscoutID == nil {
                    let nightscoutID = try await self.createIngredientFood(ingredient)
                    await MainActor.run {
                        if var current = self.ingredient(id: ingredient.id) {
                            current.nightscoutID = nightscoutID
                            var all = self.ingredients
                            if let index = all.firstIndex(where: { $0.id == current.id }) { all[index] = current }
                            self.ingredients = all
                        }
                    }
                } else {
                    try await self.updateIngredientFood(ingredient)
                }
            } catch {
                LogManager.shared.log(category: .nightscout, message: "Ingredient upload failed: \(error.localizedDescription)")
            }
            await self.uploadMeals(ids: changedMeals)
        }
    }

    /// Removes an ingredient no saved meal uses, for everyone.
    func deleteIngredient(id: String) {
        guard canWrite, !isUsed(ingredientID: id), let ingredient = ingredient(id: id) else { return }
        ingredients = ingredients.filter { $0.id != id }
        guard let nightscoutID = ingredient.nightscoutID else { return }
        Task {
            do {
                _ = try await self.send(method: "DELETE", path: "/api/v1/food/\(nightscoutID)", body: nil)
            } catch {
                LogManager.shared.log(category: .nightscout, message: "Ingredient delete failed: \(error.localizedDescription)")
            }
        }
    }

    /// Saves a meal built from `components` under `name`: a new saved meal when `id` is nil, else an update of that
    /// one, renaming every meal eaten under it when the name changed. Returns the saved meal, or nil when it can't
    /// be saved.
    @discardableResult
    func saveBuiltMeal(id: String?, name: String, components: [MealComponent]) -> NamedMeal? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canWrite, !components.isEmpty, mealNameProblem(name, excluding: id) == nil,
              let totals = totals(of: components)
        else { return nil }

        var meal: NamedMeal
        var renamed = false
        if let id, let existing = meals.first(where: { $0.id == id }) {
            meal = existing
            renamed = existing.name != name
        } else {
            meal = NamedMeal(id: UUID().uuidString, name: name, carbs: 0, fat: 0, protein: 0, createdAt: Date(), nightscoutID: nil)
        }
        meal.name = name
        meal.components = components
        meal.carbs = totals.roundedCarbs
        meal.fat = totals.roundedFat
        meal.protein = totals.roundedProtein
        replace(meal)
        let relabeled = renamed ? relabel(fromMeal: meal.id, to: meal) : []
        let changedMeals = recalculateBuiltMeals()
        let saved = meal
        Task {
            await self.uploadMeals(ids: [saved.id] + changedMeals)
            await self.saveNotes(relabeled)
        }
        return saved
    }

    /// Saves a new meal from typed amounts, without sending anything. Nil when it can't be
    /// saved: no Nightscout write access, no amounts, or a saved meal already has the name.
    func saveNewMeal(name: String, carbs: Int, fat: Int, protein: Int) -> NamedMeal? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canWrite, carbs > 0 || fat > 0 || protein > 0, mealNameProblem(name, excluding: nil) == nil else { return nil }
        let meal = NamedMeal(id: UUID().uuidString, name: name, carbs: carbs, fat: fat, protein: protein, createdAt: Date(), nightscoutID: nil)
        replace(meal)
        Task { await self.uploadMeals(ids: [meal.id]) }
        return meal
    }

    /// Works out every built meal's totals again; returns the IDs of those that changed.
    @discardableResult
    private func recalculateBuiltMeals() -> [String] {
        var all = meals
        var changed: Set<String> = []
        // Meals inside meals settle within a few passes.
        for _ in 0 ..< MealComposition.maxDepth {
            var passChanged = false
            let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let ingredients = ingredientsByID
            for index in all.indices {
                guard let components = all[index].components, !components.isEmpty,
                      let totals = MealComposition.totals(components, ingredients: ingredients, meals: byID)
                else { continue }
                if all[index].carbs != totals.roundedCarbs || all[index].fat != totals.roundedFat || all[index].protein != totals.roundedProtein {
                    all[index].carbs = totals.roundedCarbs
                    all[index].fat = totals.roundedFat
                    all[index].protein = totals.roundedProtein
                    changed.insert(all[index].id)
                    passChanged = true
                }
            }
            if !passChanged { break }
        }
        if !changed.isEmpty { meals = all }
        return Array(changed)
    }

    /// Uploads the current version of each meal, creating its food record when it has none yet.
    private func uploadMeals(ids: [String]) async {
        for id in Set(ids) {
            guard let meal = await MainActor.run(body: { self.meals.first(where: { $0.id == id }) }) else { continue }
            do {
                if meal.nightscoutID == nil {
                    let nightscoutID = try await createFood(meal)
                    await MainActor.run {
                        if var current = self.meals.first(where: { $0.id == id }) {
                            current.nightscoutID = nightscoutID
                            self.replace(current)
                        }
                    }
                } else {
                    try await updateFood(meal)
                }
            } catch {
                LogManager.shared.log(category: .nightscout, message: "Saved meal upload failed: \(error.localizedDescription)")
            }
        }
    }

    private static func ingredientBody(_ ingredient: MealIngredient) -> [String: Any] {
        var body: [String: Any] = [
            "type": "food",
            "category": "LoopFollow Ingredients",
            "subcategory": "",
            "name": ingredient.name,
            "portion": ingredient.servingGrams ?? ingredient.servingMilliliters ?? 1,
            "unit": ingredient.servingGrams != nil ? "g" : (ingredient.servingMilliliters != nil ? "ml" : "serving"),
            "carbs": ingredient.carbs,
            "fat": ingredient.fat,
            "protein": ingredient.protein,
            "energy": 0,
            "gi": 2,
            "lfIngredientId": ingredient.id,
            "lfServingLabel": ingredient.servingLabel,
        ]
        if let servingGrams = ingredient.servingGrams { body["lfServingGrams"] = servingGrams }
        if let servingMilliliters = ingredient.servingMilliliters { body["lfServingMl"] = servingMilliliters }
        return body
    }

    private func createIngredientFood(_ ingredient: MealIngredient) async throws -> String? {
        let data = try await send(method: "POST", path: "/api/v1/food", body: Self.ingredientBody(ingredient))
        return Self.createdID(from: data)
    }

    private func updateIngredientFood(_ ingredient: MealIngredient) async throws {
        guard let nightscoutID = ingredient.nightscoutID else { return }
        var body = Self.ingredientBody(ingredient)
        body["_id"] = nightscoutID
        _ = try await send(method: "PUT", path: "/api/v1/food", body: body)
    }

    private func merge(ingredientFoods foods: [[String: Any]]) {
        var all = ingredients
        let remote = foods.filter { ($0["lfIngredientId"] as? String)?.isEmpty == false }
        // An ingredient uploaded before but no longer in Nightscout was deleted on another device. An empty answer
        // is never taken to mean everything was deleted.
        if !foods.isEmpty {
            let remoteIDs = Set(remote.compactMap { $0["lfIngredientId"] as? String })
            all.removeAll { $0.nightscoutID != nil && !remoteIDs.contains($0.id) }
        }
        for food in remote {
            guard let id = food["lfIngredientId"] as? String, let name = food["name"] as? String else { continue }
            let ingredient = MealIngredient(
                id: id,
                name: name,
                servingLabel: food["lfServingLabel"] as? String ?? "1 serving",
                servingGrams: (food["lfServingGrams"] as? NSNumber)?.doubleValue,
                servingMilliliters: (food["lfServingMl"] as? NSNumber)?.doubleValue,
                carbs: Self.double(food["carbs"]),
                fat: Self.double(food["fat"]),
                protein: Self.double(food["protein"]),
                createdAt: (food["created_at"] as? String).flatMap(NightscoutUtils.parseDate)
                    ?? all.first(where: { $0.id == id })?.createdAt ?? .distantPast,
                nightscoutID: food["_id"] as? String
            )
            if let index = all.firstIndex(where: { $0.id == id }) {
                all[index] = ingredient
            } else {
                all.append(ingredient)
            }
        }
        if all != ingredients { ingredients = all }
    }

    private static func double(_ value: Any?) -> Double {
        if let number = value as? NSNumber { return number.doubleValue }
        if let string = value as? String, let number = Double(string) { return number }
        return 0
    }

    // MARK: - Nightscout upload

    private var canWrite: Bool {
        Storage.shared.nsWriteAuth.value && !Storage.shared.url.value.isEmpty
    }

    private func upload(occurrence: MealOccurrence, meal: NamedMeal?) async {
        guard canWrite else { return }
        do {
            if var meal, meal.nightscoutID == nil {
                meal.nightscoutID = try await createFood(meal)
                let saved = meal
                await MainActor.run { self.replace(saved) }
            }
            guard occurrence.mealName != nil || occurrence.prebolusMinutes != nil else { return }
            let nightscoutID = try await saveNote(occurrence)
            if occurrence.nightscoutID == nil, let nightscoutID {
                await MainActor.run {
                    if var current = self.occurrence(id: occurrence.id) {
                        current.nightscoutID = nightscoutID
                        self.replace(current)
                    }
                }
            }
        } catch {
            LogManager.shared.log(category: .nightscout, message: "Named meal upload failed: \(error.localizedDescription)")
        }
    }

    private func createFood(_ meal: NamedMeal) async throws -> String? {
        let data = try await send(method: "POST", path: "/api/v1/food", body: Self.foodBody(meal))
        return Self.createdID(from: data)
    }

    private func updateFood(_ meal: NamedMeal) async throws {
        guard let nightscoutID = meal.nightscoutID else { return }
        var body = Self.foodBody(meal)
        body["_id"] = nightscoutID
        _ = try await send(method: "PUT", path: "/api/v1/food", body: body)
    }

    /// The meal's food record. A built meal also lists its items; older versions read only its totals.
    private static func foodBody(_ meal: NamedMeal) -> [String: Any] {
        var body: [String: Any] = [
            "type": "food",
            "category": "LoopFollow",
            "subcategory": "",
            "name": meal.name,
            "portion": 1,
            "unit": "serving",
            "carbs": meal.carbs,
            "fat": meal.fat,
            "protein": meal.protein,
            "energy": 0,
            "gi": 2,
            "lfMealId": meal.id,
        ]
        if let components = meal.components, !components.isEmpty {
            body["lfComponents"] = components.map { component -> [String: Any] in
                var row: [String: Any] = [
                    "id": component.id,
                    "itemId": component.itemID,
                    "isMeal": component.isMeal,
                    "amount": component.amount,
                    "unit": component.unit.rawValue,
                ]
                if let estimate = component.estimate {
                    row["estimate"] = [
                        "name": estimate.name,
                        "grams": estimate.grams,
                        "carbs": estimate.carbs,
                        "fat": estimate.fat,
                        "protein": estimate.protein,
                    ]
                }
                return row
            }
        }
        return body
    }

    private static func components(from value: Any?) -> [MealComponent]? {
        guard let rows = value as? [[String: Any]], !rows.isEmpty else { return nil }
        let components = rows.compactMap { row -> MealComponent? in
            guard let itemID = row["itemId"] as? String, !itemID.isEmpty,
                  let amount = (row["amount"] as? NSNumber)?.doubleValue,
                  let unit = (row["unit"] as? String).flatMap(MealAmountUnit.init(rawValue:))
            else { return nil }
            var estimate: MealEstimate?
            if let value = row["estimate"] as? [String: Any] {
                guard let name = value["name"] as? String,
                      let grams = (value["grams"] as? NSNumber)?.doubleValue,
                      let carbs = (value["carbs"] as? NSNumber)?.doubleValue
                else { return nil }
                estimate = MealEstimate(
                    name: name,
                    grams: grams,
                    carbs: carbs,
                    fat: (value["fat"] as? NSNumber)?.doubleValue ?? 0,
                    protein: (value["protein"] as? NSNumber)?.doubleValue ?? 0
                )
            }
            return MealComponent(
                id: row["id"] as? String ?? UUID().uuidString,
                itemID: itemID,
                isMeal: (row["isMeal"] as? NSNumber)?.boolValue ?? false,
                amount: amount,
                unit: unit,
                estimate: estimate
            )
        }
        return components.count == rows.count ? components : nil
    }

    private func deleteFood(_ meal: NamedMeal) async {
        guard let nightscoutID = meal.nightscoutID else { return }
        do {
            _ = try await send(method: "DELETE", path: "/api/v1/food/\(nightscoutID)", body: nil)
        } catch {
            LogManager.shared.log(category: .nightscout, message: "Saved meal delete failed: \(error.localizedDescription)")
        }
    }

    /// Creates the meal's note, or updates it when it was uploaded before.
    private func saveNote(_ occurrence: MealOccurrence) async throws -> String? {
        var body: [String: Any] = [
            "eventType": "Note",
            "enteredBy": "LoopFollow",
            "created_at": Self.isoFormatter.string(from: occurrence.mealTime),
            "notes": "🍽 " + (occurrence.mealName ?? "Meal"),
            "lfOccurrenceId": occurrence.id,
            "lfMealId": occurrence.mealID ?? "",
            "lfMealName": occurrence.mealName ?? "",
            "lfCarbs": occurrence.carbs,
            "lfFat": occurrence.fat,
            "lfProtein": occurrence.protein,
            "lfSentAt": Self.isoFormatter.string(from: occurrence.sentAt),
            "lfTrioMealId": occurrence.trioMealID ?? "",
        ]
        body["lfPrebolusMinutes"] = occurrence.prebolusMinutes.map { $0 as Any } ?? NSNull()

        if let nightscoutID = occurrence.nightscoutID {
            body["_id"] = nightscoutID
            _ = try await send(method: "PUT", path: "/api/v1/treatments", body: body)
            return nightscoutID
        }
        let data = try await send(method: "POST", path: "/api/v1/treatments", body: [body])
        return Self.createdID(from: data)
    }

    // MARK: - Nightscout download

    /// Merges meals and named meals saved by any caregiver's LoopFollow.
    /// Takes LoopFollow's meal notes from a treatments download the app already
    /// made (the graph's regular refresh), so names and pre-bolus times saved on
    /// another device show here without a separate request.
    func mergeMealNotes(fromTreatments entries: [[String: AnyObject]]) {
        let notes: [[String: Any]] = entries
            .filter { ($0["enteredBy"] as? String) == "LoopFollow" && !((($0["lfOccurrenceId"] as? String) ?? "").isEmpty) }
            .map { $0 as [String: Any] }
        guard !notes.isEmpty else { return }
        merge(notes: notes)
    }

    /// Attaches Trio's meal ID to named meals that don't have it yet (named while
    /// entering the meal or right after sending), once Trio's carb entry is here:
    /// the same time (within 10 minutes) and exactly the same carbs, fat and
    /// protein. The note is updated, so other devices match the meal by ID.
    func linkTrioMeals(_ trioMeals: [TrioMealTreatment]) {
        guard canWrite else { return }
        var all = occurrences
        var changed: [MealOccurrence] = []
        for meal in trioMeals where !meal.isFPUChild {
            let trioID = meal.mealID.uuidString
            guard !all.contains(where: { $0.trioMealID == trioID }) else { continue }
            let mealDate = Date(timeIntervalSince1970: meal.date)
            let candidates = all.indices.filter { index in
                let item = all[index]
                return item.trioMealID == nil && (item.mealID != nil || item.prebolusMinutes != nil)
                    && abs(item.mealTime.timeIntervalSince(mealDate)) <= 10 * 60
                    && item.carbs == meal.carbsForEdit && item.fat == meal.fat && item.protein == meal.protein
            }
            guard let index = candidates.min(by: {
                abs(all[$0].mealTime.timeIntervalSince(mealDate)) < abs(all[$1].mealTime.timeIntervalSince(mealDate))
            }) else { continue }
            all[index].trioMealID = trioID
            changed.append(all[index])
        }
        guard !changed.isEmpty else { return }
        occurrences = all
        Task { await self.saveNotes(changed) }
    }

    func syncFromNightscout() {
        guard !Storage.shared.url.value.isEmpty else { return }
        Task {
            do {
                let foods = try await self.fetchArray(path: "/api/v1/food.json", query: [:])
                let now = Date()
                let lastFull = Date(timeIntervalSince1970: Storage.shared.namedMealsFullSyncAt.value)
                let full = now.timeIntervalSince(lastFull) > Self.fullSyncInterval
                let days = full ? Self.fullSyncDays : Self.recentSyncDays
                let since = now.addingTimeInterval(-Double(days) * 24 * 3600)
                let notes = try await self.fetchArray(path: "/api/v1/treatments.json", query: [
                    "find[eventType]": "Note",
                    "find[enteredBy]": "LoopFollow",
                    "find[created_at][$gte]": Self.isoFormatter.string(from: since),
                    "count": "5000",
                ])
                await MainActor.run {
                    self.merge(ingredientFoods: foods)
                    self.merge(foods: foods)
                    self.merge(notes: notes)
                    if full { Storage.shared.namedMealsFullSyncAt.value = now.timeIntervalSince1970 }
                }
            } catch {
                LogManager.shared.log(category: .nightscout, message: "Named meal sync failed: \(error.localizedDescription)")
            }
        }
    }

    private func merge(foods: [[String: Any]]) {
        var all = meals
        // A meal uploaded before but no longer in Nightscout was renamed away,
        // merged or deleted on another device.
        // An empty answer is never taken to mean every meal was deleted.
        let remoteIDs = Set(foods.compactMap { $0["lfMealId"] as? String })
        if !remoteIDs.isEmpty {
            all.removeAll { $0.nightscoutID != nil && !remoteIDs.contains($0.id) }
        }
        for food in foods {
            guard let id = food["lfMealId"] as? String, !id.isEmpty,
                  let name = food["name"] as? String
            else { continue }
            let nightscoutID = food["_id"] as? String
            let components = Self.components(from: food["lfComponents"])
            if let index = all.firstIndex(where: { $0.id == id }) {
                all[index].name = name
                all[index].nightscoutID = nightscoutID ?? all[index].nightscoutID
                // A built meal's items and totals change when it is edited on another device.
                if components != nil || all[index].components != nil {
                    all[index].components = components
                    all[index].carbs = Self.int(food["carbs"])
                    all[index].fat = Self.int(food["fat"])
                    all[index].protein = Self.int(food["protein"])
                }
            } else {
                all.append(NamedMeal(
                    id: id,
                    name: name,
                    carbs: Self.int(food["carbs"]),
                    fat: Self.int(food["fat"]),
                    protein: Self.int(food["protein"]),
                    createdAt: (food["created_at"] as? String).flatMap(NightscoutUtils.parseDate) ?? .distantPast,
                    nightscoutID: nightscoutID,
                    components: components
                ))
            }
        }
        if all != meals { meals = all }

        // Keep the name on meals eaten under a renamed meal, including ones older
        // than the notes synced from Nightscout.
        let names = Dictionary(all.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        var eaten = occurrences
        var renamed = false
        for index in eaten.indices {
            if let mealID = eaten[index].mealID, let name = names[mealID], eaten[index].mealName != name {
                eaten[index].mealName = name
                renamed = true
            }
        }
        if renamed { occurrences = eaten }
    }

    private func merge(notes: [[String: Any]]) {
        var all = occurrences
        for note in notes {
            guard let id = note["lfOccurrenceId"] as? String, !id.isEmpty,
                  let createdAt = (note["created_at"] as? String).flatMap(NightscoutUtils.parseDate)
            else { continue }
            let mealID = (note["lfMealId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let mealName = (note["lfMealName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let prebolus = (note["lfPrebolusMinutes"] as? NSNumber)?.intValue
            let nightscoutID = note["_id"] as? String
            let trioMealID = (note["lfTrioMealId"] as? String).flatMap { $0.isEmpty ? nil : $0 }

            if let index = all.firstIndex(where: { $0.id == id }) {
                if all[index].prebolusMinutes != prebolus { all[index].outcome = nil }
                all[index].mealID = mealID
                all[index].mealName = mealName
                all[index].prebolusMinutes = prebolus
                all[index].nightscoutID = nightscoutID ?? all[index].nightscoutID
                all[index].trioMealID = trioMealID ?? all[index].trioMealID
            } else {
                let sentAt = (note["lfSentAt"] as? String).flatMap(NightscoutUtils.parseDate) ?? createdAt
                all.append(MealOccurrence(
                    id: id,
                    sentAt: sentAt,
                    mealTime: createdAt,
                    carbs: Self.int(note["lfCarbs"]),
                    fat: Self.int(note["lfFat"]),
                    protein: Self.int(note["lfProtein"]),
                    mealID: mealID,
                    mealName: mealName,
                    prebolusMinutes: prebolus,
                    nightscoutID: nightscoutID,
                    trioMealID: trioMealID
                ))
            }
        }
        if all != occurrences { occurrences = all }
    }

    // MARK: - Insights

    /// Named meals eaten under `mealID`, newest first.
    func occurrences(ofMeal mealID: String) -> [MealOccurrence] {
        occurrences.filter { $0.mealID == mealID }.sorted { $0.mealTime > $1.mealTime }
    }

    func insights(forMeal mealID: String) -> MealInsights {
        MealInsights.summarize(occurrences(ofMeal: mealID))
    }

    private var isRefreshingOutcomes = false

    /// Works out how BG went after each named meal once 3 hours have passed,
    /// from Nightscout readings and insulin. Each outcome is fetched once.
    func refreshOutcomes() {
        guard !isRefreshingOutcomes, !Storage.shared.url.value.isEmpty else { return }
        let now = Date()
        let pending = occurrences
            // Also redoes outcomes worked out the older way.
            .filter { $0.mealID != nil && $0.outcome?.version != MealOutcome.currentVersion }
            .filter { $0.eatingStart.addingTimeInterval(MealOutcome.window + 600) < now }
            .sorted { $0.mealTime > $1.mealTime }
            .prefix(40)
        guard !pending.isEmpty else { return }
        isRefreshingOutcomes = true

        let thresholds = UnitSettingsStore.shared.effectiveThresholds()
        Task {
            var results: [String: MealOutcome] = [:]
            for occurrence in pending {
                do {
                    results[occurrence.id] = try await self.fetchOutcome(occurrence, lowLine: thresholds.low, highLine: thresholds.high)
                } catch {
                    LogManager.shared.log(category: .nightscout, message: "Meal outcome fetch failed: \(error.localizedDescription)")
                }
            }
            await MainActor.run {
                var all = self.occurrences
                for index in all.indices {
                    if let outcome = results[all[index].id] { all[index].outcome = outcome }
                }
                if all != self.occurrences { self.occurrences = all }
                self.isRefreshingOutcomes = false
            }
        }
    }

    private func fetchOutcome(_ occurrence: MealOccurrence, lowLine: Double, highLine: Double) async throws -> MealOutcome {
        let start = occurrence.eatingStart
        let end = start.addingTimeInterval(MealOutcome.window)
        let readingsFrom = start.addingTimeInterval(-15 * 60)
        let anchor = min(occurrence.mealTime, start)
        // Far enough back to see an early bolus and the meals around it.
        let treatmentsFrom = anchor.addingTimeInterval(-MealOutcome.earlyBolusLookback - 15 * 60)

        let entries = try await fetchArray(path: "/api/v1/entries/sgv.json", query: [
            "find[date][$gte]": String(Int64(readingsFrom.timeIntervalSince1970 * 1000)),
            "find[date][$lte]": String(Int64(end.timeIntervalSince1970 * 1000)),
            "count": "200",
        ])
        let readings: [(date: Date, sgv: Int)] = entries.compactMap { entry in
            guard let millis = (entry["date"] as? NSNumber)?.doubleValue,
                  let sgv = (entry["sgv"] as? NSNumber)?.intValue
            else { return nil }
            return (Date(timeIntervalSince1970: millis / 1000), sgv)
        }

        let treatments = try await fetchArray(path: "/api/v1/treatments.json", query: [
            "find[created_at][$gte]": Self.isoFormatter.string(from: treatmentsFrom),
            "find[created_at][$lte]": Self.isoFormatter.string(from: end),
            "count": "300",
        ])
        let nextMeal = MealOutcome.nextMealStart(
            in: treatments,
            trioMealID: occurrence.trioMealID,
            mealTime: occurrence.mealTime,
            carbs: occurrence.carbs,
            eatingStart: start,
            to: end
        )
        let measuredEnd = min(end, max(start, nextMeal ?? end))
        let insulinStart = MealOutcome.insulinStart(
            in: treatments,
            anchor: anchor,
            trioMealID: occurrence.trioMealID,
            mealTime: occurrence.mealTime,
            carbs: occurrence.carbs
        )
        let insulin = MealOutcome.insulin(in: treatments, from: insulinStart.start, to: measuredEnd)

        return MealOutcome.compute(
            readings: readings,
            insulin: insulin,
            eatingStart: start,
            lowLine: lowLine,
            highLine: highLine,
            nextMeal: nextMeal,
            earlyBolusMinutes: insulinStart.earlyBolusMinutes
        )
    }

    // MARK: - HTTP

    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private func fetchArray(path: String, query: [String: String]) async throws -> [[String: Any]] {
        guard let url = NightscoutUtils.constructURL(
            baseURL: Storage.shared.url.value,
            token: Storage.shared.token.value,
            endpoint: path,
            parameters: query
        ) else { throw NightscoutUtils.NightscoutError.invalidURL }

        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw NightscoutUtils.NightscoutError.networkError }
        return (try JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
    }

    private func send(method: String, path: String, body: Any?) async throws -> Data {
        let jwt = try await NightscoutUtils.retrieveJWTToken()
        guard let url = URL(string: Storage.shared.url.value + path) else { throw NightscoutUtils.NightscoutError.invalidURL }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(jwt)", forHTTPHeaderField: "Authorization")
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200 ..< 300).contains(status) else {
            throw NightscoutUtils.NightscoutError.networkError
        }
        return data
    }

    /// `_id` of a created record; Nightscout answers with the record or an array of them.
    private static func createdID(from data: Data) -> String? {
        let json = try? JSONSerialization.jsonObject(with: data)
        if let array = json as? [[String: Any]] { return array.first?["_id"] as? String }
        return (json as? [String: Any])?["_id"] as? String
    }

    private static func int(_ value: Any?) -> Int {
        if let number = value as? NSNumber { return number.intValue }
        if let string = value as? String, let number = Double(string) { return Int(number.rounded()) }
        return 0
    }
}

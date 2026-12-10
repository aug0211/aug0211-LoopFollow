// LoopFollow
// MealBuilderView.swift

import SwiftUI

// MARK: - Ingredients

/// Every ingredient, to add, edit or delete. Changes go to Nightscout, so the list is only offered with write access.
struct IngredientsListView: View {
    @ObservedObject private var ingredients = Storage.shared.mealIngredients
    @ObservedObject private var namedMeals = Storage.shared.namedMeals
    @State private var editing: IngredientEditorView.Target?
    @State private var lookup: FoodLookupView.Mode?
    @State private var search = ""
    private let store = NamedMealStore.shared

    private var shown: [MealIngredient] {
        let sorted = ingredients.value.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return sorted }
        return sorted
            .compactMap { ingredient in NamedMealSearch.score(query, name: ingredient.name).map { (ingredient, $0) } }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
    }

    var body: some View {
        List {
            if ingredients.value.isEmpty {
                Text("No ingredients yet. Add one here, or while building a meal.")
                    .foregroundColor(.secondary)
            } else {
                TextField("Search ingredients", text: $search)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
            }
            ForEach(shown) { ingredient in
                Button { editing = .edit(ingredient) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ingredient.name)
                            .foregroundColor(.primary)
                        Text(ingredient.servingText + " · " + MealBuilderFormat.macros(ingredient.macros))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Ingredients")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button { editing = .new(name: "") } label: { Label("Enter It Yourself", systemImage: "square.and.pencil") }
                    FoodLookupMenuItems(query: search) { lookup = $0 }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add ingredient")
            }
        }
        .sheet(item: $editing) { target in
            IngredientEditorView(target: target) { _ in editing = nil }
        }
        .sheet(item: $lookup) { mode in
            FoodLookupView(mode: mode) { draft, note in
                lookup = nil
                guard let draft else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { editing = .draft(draft, note: note) }
            }
        }
        .onAppear { store.syncFromNightscout() }
    }
}

/// Adds or edits an ingredient: its serving and the carbs, fat and protein in one serving.
struct IngredientEditorView: View {
    enum Target: Identifiable {
        case new(name: String)
        case edit(MealIngredient)
        /// A new ingredient filled in from a lookup, with a note on where its numbers came from.
        case draft(MealIngredient, note: String)

        var id: String {
            switch self {
            case let .new(name): return "new-" + name
            case let .edit(ingredient): return ingredient.id
            case let .draft(ingredient, _): return "draft-" + ingredient.id
            }
        }
    }

    enum VolumeUnit: String, CaseIterable, Identifiable {
        case fluidOunces = "fl oz"
        case milliliters = "mL"
        var id: String { rawValue }
    }

    let target: Target
    /// Called with the saved ingredient, or nil when cancelled or deleted.
    var onDone: (MealIngredient?) -> Void

    @State private var name = ""
    @State private var servingLabel = "1 serving"
    @State private var gramsText = ""
    @State private var isLiquid = false
    @State private var volumeText = ""
    @State private var volumeUnit: VolumeUnit = .fluidOunces
    @State private var carbsText = ""
    @State private var fatText = ""
    @State private var proteinText = ""
    @State private var problem: String?
    @State private var confirmDelete = false
    @State private var loaded = false

    private let store = NamedMealStore.shared

    private var existing: MealIngredient? {
        if case let .edit(ingredient) = target { return ingredient }
        return nil
    }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    TextField("Name, such as Blueberries", text: $name)
                        .textInputAutocapitalization(.words)
                        .disableAutocorrection(true)
                }

                Section(
                    header: Text("One serving"),
                    footer: Text("As on the label, such as “1 cup” and 148 g. Give the grams so amounts can be entered in grams, and the volume for drinks so they can be entered in fl oz or mL.")
                ) {
                    TextField("Serving, such as 1 cup", text: $servingLabel)
                    HStack {
                        Text("Weight")
                        TextField("Optional", text: $gramsText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                        Text("g").foregroundColor(.secondary)
                    }
                    Toggle("Drink or other liquid", isOn: $isLiquid)
                    if isLiquid {
                        HStack {
                            Text("Volume")
                            TextField("Amount", text: $volumeText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                            Picker("", selection: $volumeUnit) {
                                ForEach(VolumeUnit.allCases) { Text($0.rawValue).tag($0) }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                        }
                    }
                }

                Section(header: Text("In one serving"), footer: Text("Total carbs, as on the label.")) {
                    macroField("Carbs", text: $carbsText)
                    macroField("Fat", text: $fatText)
                    macroField("Protein", text: $proteinText)
                }

                if case let .draft(_, note) = target, !note.isEmpty {
                    Section {
                        Label(note, systemImage: "info.circle")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                }

                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                    }
                }

                if let existing {
                    Section(footer: Text(store.isUsed(ingredientID: existing.id)
                            ? "Used in a saved meal, so it can't be deleted. Changing it updates every meal built with it, for everyone."
                            : "Removed for everyone."))
                    {
                        Button("Delete Ingredient", role: .destructive) { confirmDelete = true }
                            .disabled(store.isUsed(ingredientID: existing.id))
                    }
                }
            }
            .navigationTitle(existing == nil ? "New Ingredient" : "Edit Ingredient")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { onDone(nil) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                }
            }
            .confirmationDialog("Delete “\(existing?.name ?? "")”?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let existing { store.deleteIngredient(id: existing.id) }
                    onDone(nil)
                }
            }
            .onAppear(perform: load)
        }
    }

    private func macroField(_ label: String, text: Binding<String>) -> some View {
        HStack {
            Text(label)
            TextField("0", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
            Text("g").foregroundColor(.secondary)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        switch target {
        case let .new(typed):
            name = typed
        case let .edit(ingredient), let .draft(ingredient, _):
            name = ingredient.name
            servingLabel = ingredient.servingLabel
            gramsText = ingredient.servingGrams.map(MealAmountFormat.number) ?? ""
            if let milliliters = ingredient.servingMilliliters {
                isLiquid = true
                volumeUnit = .fluidOunces
                volumeText = MealAmountFormat.number((milliliters / MealAmountUnit.millilitersPerFluidOunce * 100).rounded() / 100)
            }
            carbsText = MealAmountFormat.number(ingredient.carbs)
            fatText = MealAmountFormat.number(ingredient.fat)
            proteinText = MealAmountFormat.number(ingredient.protein)
        }
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let nameProblem = store.ingredientNameProblem(trimmedName, excluding: existing?.id) {
            problem = nameProblem
            return
        }
        func optional(_ text: String, _ label: String) -> (value: Double?, ok: Bool) {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return (nil, true) }
            guard let value = MealAmountFormat.parse(trimmed), value > 0 else {
                problem = "\(label) must be a number above 0."
                return (nil, false)
            }
            return (value, true)
        }
        let grams = optional(gramsText, "Weight")
        guard grams.ok else { return }
        var milliliters: Double?
        if isLiquid {
            let volume = optional(volumeText, "Volume")
            guard volume.ok else { return }
            guard let amount = volume.value else {
                problem = "Enter the volume of one serving, or turn off Drink or other liquid."
                return
            }
            milliliters = volumeUnit == .fluidOunces ? amount * MealAmountUnit.millilitersPerFluidOunce : amount
        }
        var macros: [Double] = []
        for (text, label) in [(carbsText, "Carbs"), (fatText, "Fat"), (proteinText, "Protein")] {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            guard let value = trimmed.isEmpty ? 0 : MealAmountFormat.parse(trimmed) else {
                problem = "\(label) must be a number."
                return
            }
            macros.append(value)
        }
        if let problem = MealBuilderFormat.servingProblem(carbs: macros[0], fat: macros[1], protein: macros[2], grams: grams.value) {
            self.problem = problem
            return
        }
        let label = servingLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let ingredient = MealIngredient(
            id: existing?.id ?? UUID().uuidString,
            name: trimmedName,
            servingLabel: label.isEmpty ? "1 serving" : label,
            servingGrams: grams.value,
            servingMilliliters: milliliters,
            carbs: macros[0],
            fat: macros[1],
            protein: macros[2],
            createdAt: existing?.createdAt ?? Date(),
            nightscoutID: existing?.nightscoutID
        )
        store.saveIngredient(ingredient)
        onDone(ingredient)
    }
}

// MARK: - Building a meal

/// Builds a meal from ingredients and saved meals, with live totals. Saves it as a saved meal, and from the Meal
/// screen can also use it right away, saved or not.
struct MealBuilderView: View {
    /// The built meal being edited, or nil for a new one.
    var editing: NamedMeal?
    /// Set from the Meal screen: fills in the meal with the saved meal, or with a name and totals when not saved.
    var onUse: ((NamedMeal?, String, MealMacros) -> Void)?
    var onClose: () -> Void

    @ObservedObject private var ingredients = Storage.shared.mealIngredients
    @ObservedObject private var namedMeals = Storage.shared.namedMeals
    @ObservedObject private var mealWithFatProtein = Storage.shared.mealWithFatProtein
    @State private var name = ""
    @State private var components: [MealComponent] = []
    @State private var amountTexts: [String: String] = [:]
    @State private var picking = false
    @State private var estimatingFromPhoto = false
    @State private var problem: String?
    @State private var loaded = false

    private let store = NamedMealStore.shared

    private var totals: MealMacros? {
        store.totals(of: components)
    }

    private var invalidRows: Bool {
        components.contains { store.macros(of: $0) == nil }
    }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    TextField("Meal name, such as Parfait", text: $name)
                        .textInputAutocapitalization(.words)
                        .disableAutocorrection(true)
                }

                Section(
                    header: Text("Items"),
                    footer: Text("Ingredients and saved meals, each with its amount. Swipe an item to remove it. Items estimated from a photo are marked Estimate; check them before dosing.")
                ) {
                    ForEach($components) { $component in
                        componentRow($component)
                    }
                    .onDelete { offsets in components.remove(atOffsets: offsets) }
                    Button { picking = true } label: {
                        Label("Add Item", systemImage: "plus.circle")
                    }
                    Button { estimatingFromPhoto = true } label: {
                        Label("Estimate From a Photo", systemImage: "camera.viewfinder")
                    }
                }

                Section(header: Text("Total")) {
                    if components.isEmpty {
                        Text("Add items to see the total.")
                            .foregroundColor(.secondary)
                    } else if let totals {
                        Text(MealBuilderFormat.macros(totals, includeFatProtein: mealWithFatProtein.value))
                            .font(.headline)
                    } else {
                        Label("An item is missing or its amount can't be worked out.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                    }
                }

                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                    }
                }

                if onUse != nil {
                    Section(footer: Text("Using fills in the Meal screen. Nothing is sent until you send it there.")) {
                        Button("Save and Use") { save(thenUse: true) }
                            .disabled(totals == nil || components.isEmpty)
                        Button("Use Without Saving") { useWithoutSaving() }
                            .disabled(totals == nil || components.isEmpty)
                    }
                }
            }
            .navigationTitle(editing == nil ? "Build a Meal" : "Edit Meal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onClose)
                }
                if onUse == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { save(thenUse: false) }
                            .disabled(totals == nil || components.isEmpty)
                    }
                }
            }
            .sheet(isPresented: $estimatingFromPhoto) {
                PlatePhotoView(onAdd: { added in
                    for component in added {
                        components.append(component)
                        amountTexts[component.id] = MealAmountFormat.number((component.amount * 100).rounded() / 100)
                    }
                }, onClose: { estimatingFromPhoto = false })
            }
            .sheet(isPresented: $picking) {
                MealItemPicker(builtMealID: editing?.id, components: components) { component in
                    if let component {
                        components.append(component)
                        amountTexts[component.id] = MealAmountFormat.number(component.amount)
                    }
                    picking = false
                }
            }
            .onAppear(perform: load)
        }
    }

    @ViewBuilder
    private func componentRow(_ component: Binding<MealComponent>) -> some View {
        let item = component.wrappedValue
        let ingredient = item.isMeal || item.estimate != nil ? nil : store.ingredient(id: item.itemID)
        let units = item.estimate.map(MealComposition.units(for:)) ?? ingredient.map(MealComposition.units(for:)) ?? [.servings]
        let name = store.itemName(of: item)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                if item.isMeal {
                    Image(systemName: "fork.knife")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Text(name ?? "Missing item")
                    .foregroundColor(name == nil ? .orange : .primary)
                if item.estimate != nil {
                    MealEstimateTag()
                }
            }
            HStack {
                TextField("Amount", text: Binding(
                    get: { amountTexts[item.id] ?? MealAmountFormat.number(item.amount) },
                    set: { text in
                        amountTexts[item.id] = text
                        if let value = MealAmountFormat.parse(text) { component.wrappedValue.amount = value }
                    }
                ))
                .keyboardType(.decimalPad)
                .frame(maxWidth: 90)
                .textFieldStyle(.roundedBorder)
                if units.count > 1 {
                    Picker("", selection: Binding(
                        get: { component.wrappedValue.unit },
                        set: { newUnit in changeUnit(of: component, to: newUnit, ingredient: ingredient) }
                    )) {
                        ForEach(units) { unit in
                            Text(unitName(unit, of: item, ingredient: ingredient)).tag(unit)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                } else {
                    Text(unitName(units.first ?? .servings, of: item, ingredient: ingredient))
                        .foregroundColor(.secondary)
                }
                Spacer(minLength: 0)
            }
            if let macros = store.macros(of: item) {
                Text(MealBuilderFormat.macros(macros, includeFatProtein: mealWithFatProtein.value) + servingsNote(item, ingredient: ingredient))
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                Text("Enter an amount.")
                    .font(.caption)
                    .foregroundColor(.orange)
            }
        }
        .padding(.vertical, 2)
    }

    /// Keeps the same quantity in the new unit: 1 serving of 148 g becomes 148 g.
    private func changeUnit(of component: Binding<MealComponent>, to unit: MealAmountUnit, ingredient: MealIngredient?) {
        let current = component.wrappedValue
        guard unit != current.unit else { return }
        if let estimate = current.estimate, estimate.grams > 0 {
            let amount = unit == .grams ? current.amount * estimate.grams : current.amount / estimate.grams
            let rounded = (amount * 100).rounded() / 100
            component.wrappedValue.amount = rounded
            amountTexts[current.id] = MealAmountFormat.number(rounded)
        } else if let ingredient,
           let servings = MealComposition.servings(current.amount, current.unit, of: ingredient),
           let amount = MealComposition.amount(servings: servings, in: unit, of: ingredient)
        {
            let rounded = (amount * 100).rounded() / 100
            component.wrappedValue.amount = rounded
            amountTexts[current.id] = MealAmountFormat.number(rounded)
        }
        component.wrappedValue.unit = unit
    }

    /// "servings of 1 cup (148 g)" so the size of a serving is always in view.
    private func unitName(_ unit: MealAmountUnit, of item: MealComponent, ingredient: MealIngredient?) -> String {
        guard unit == .servings else { return unit.shortName }
        if let estimate = item.estimate {
            return estimate.grams > 0 ? "× the estimate (\(MealAmountFormat.number(estimate.grams.rounded())) g)" : "× the estimate"
        }
        guard let ingredient else { return "servings" }
        return "servings of " + ingredient.servingText
    }

    /// " · 1.4 servings" when the amount is not given in servings.
    private func servingsNote(_ component: MealComponent, ingredient: MealIngredient?) -> String {
        guard component.unit != .servings, component.estimate == nil, let ingredient,
              let servings = MealComposition.servings(component.amount, component.unit, of: ingredient)
        else { return "" }
        return " · " + MealAmountFormat.amount((servings * 100).rounded() / 100, .servings)
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let editing {
            name = editing.name
            components = editing.components ?? []
        }
    }

    private func save(thenUse: Bool) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let nameProblem = store.mealNameProblem(trimmed, excluding: editing?.id) {
            problem = nameProblem
            return
        }
        guard !invalidRows else {
            problem = "Every item needs an amount."
            return
        }
        guard let saved = store.saveBuiltMeal(id: editing?.id, name: trimmed, components: components) else {
            problem = "The meal could not be saved."
            return
        }
        if thenUse, let onUse, let totals {
            onUse(saved, saved.name, totals)
        }
        onClose()
    }

    private func useWithoutSaving() {
        guard !invalidRows, let totals, let onUse else {
            problem = "Every item needs an amount."
            return
        }
        onUse(nil, name.trimmingCharacters(in: .whitespacesAndNewlines), totals)
        onClose()
    }
}

/// Picks an ingredient or a saved meal to add to a meal, or adds a new ingredient.
struct MealItemPicker: View {
    let builtMealID: String?
    let components: [MealComponent]
    /// Called with the item to add at 1 serving, or nil when cancelled.
    var onPick: (MealComponent?) -> Void

    @ObservedObject private var ingredients = Storage.shared.mealIngredients
    @ObservedObject private var namedMeals = Storage.shared.namedMeals
    @ObservedObject private var mealOccurrences = Storage.shared.mealOccurrences
    @State private var search = ""
    @State private var newIngredient: IngredientEditorView.Target?
    @State private var lookup: FoodLookupView.Mode?
    private let store = NamedMealStore.shared

    private var query: String { search.trimmingCharacters(in: .whitespaces) }

    private var shownIngredients: [MealIngredient] {
        let all = ingredients.value
        guard !query.isEmpty else { return all.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } }
        return all
            .compactMap { ingredient in NamedMealSearch.score(query, name: ingredient.name).map { (ingredient, $0) } }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
    }

    private var shownMeals: [NamedMeal] {
        let usable = namedMeals.value.filter { !store.wouldLoop(adding: $0.id, to: builtMealID, components: components) }
        let usage = NamedMealSearch.usage(from: mealOccurrences.value)
        guard !query.isEmpty else {
            return usable.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        return NamedMealSearch.search(query, in: usable, usage: usage)
    }

    var body: some View {
        NavigationView {
            List {
                Section {
                    TextField("Search", text: $search)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                    Button {
                        newIngredient = .new(name: query)
                    } label: {
                        Label(query.isEmpty ? "New Ingredient" : "New Ingredient “\(query)”", systemImage: "plus.circle")
                    }
                }
                Section(header: Text("Look it up")) {
                    FoodLookupMenuItems(query: query) { lookup = $0 }
                }
                if !shownIngredients.isEmpty {
                    Section(header: Text("Ingredients")) {
                        ForEach(shownIngredients) { ingredient in
                            Button {
                                onPick(MealComponent(itemID: ingredient.id, isMeal: false, amount: 1, unit: .servings))
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ingredient.name).foregroundColor(.primary)
                                    Text(ingredient.servingText + " · " + MealBuilderFormat.macros(ingredient.macros))
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                }
                if !shownMeals.isEmpty {
                    Section(header: Text("Saved meals"), footer: Text("A saved meal is added as servings of its saved totals.")) {
                        ForEach(shownMeals) { meal in
                            Button {
                                onPick(MealComponent(itemID: meal.id, isMeal: true, amount: 1, unit: .servings))
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(meal.name).foregroundColor(.primary)
                                    Text(meal.macroSummary)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Add Item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { onPick(nil) }
                }
            }
            .sheet(item: $lookup) { mode in
                FoodLookupView(mode: mode) { draft, note in
                    lookup = nil
                    guard let draft else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { newIngredient = .draft(draft, note: note) }
                }
            }
            .sheet(item: $newIngredient) { target in
                IngredientEditorView(target: target) { saved in
                    newIngredient = nil
                    if let saved {
                        // Added at once, so a new ingredient takes one step.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            onPick(MealComponent(itemID: saved.id, isMeal: false, amount: 1, unit: .servings))
                        }
                    }
                }
            }
        }
    }
}

enum MealBuilderFormat {
    /// "C24 • F3.5 • P10": whole grams, with one decimal under 10 g so small items don't show as 0.
    static func macros(_ macros: MealMacros, includeFatProtein: Bool = true) -> String {
        func grams(_ value: Double) -> String {
            value < 10 && value != value.rounded() ? String(format: "%.1f", value) : String(Int(value.rounded()))
        }
        return includeFatProtein
            ? "C\(grams(macros.carbs)) • F\(grams(macros.fat)) • P\(grams(macros.protein))"
            : "C\(grams(macros.carbs))"
    }

    /// Why one serving's macros can't be right, or nil: more grams of carbs, fat and protein than the serving weighs.
    static func servingProblem(carbs: Double, fat: Double, protein: Double, grams: Double?) -> String? {
        guard let grams, grams > 0 else { return nil }
        let total = carbs + fat + protein
        return total > grams * 1.05
            ? "Carbs, fat and protein add up to \(MealAmountFormat.number(total)) g, more than the serving's \(MealAmountFormat.number(grams)) g. Check the numbers."
            : nil
    }
}

/// "Search Foods", "Scan Barcode" and "Photo of a Label", as menu items or list rows.
struct FoodLookupMenuItems: View {
    var query: String
    var onChoose: (FoodLookupView.Mode) -> Void

    var body: some View {
        Button { onChoose(.search(query)) } label: {
            Label(query.isEmpty ? "Search Foods" : "Search Foods for “\(query)”", systemImage: "magnifyingglass")
        }
        Button { onChoose(.barcode) } label: {
            Label("Scan Barcode", systemImage: "barcode.viewfinder")
        }
        Button { onChoose(.label) } label: {
            Label("Photo of a Label", systemImage: "doc.text.viewfinder")
        }
    }
}

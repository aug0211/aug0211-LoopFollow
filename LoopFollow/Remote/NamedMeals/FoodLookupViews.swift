// LoopFollow
// FoodLookupViews.swift

import PhotosUI
import SwiftUI
import Vision
import VisionKit

// MARK: - Finding a food

/// Finds a food by name, by barcode or from a label photo, and hands back an ingredient to review before saving.
struct FoodLookupView: View {
    enum Mode: Identifiable {
        case search(String)
        case barcode
        case label

        var id: String {
            switch self {
            case let .search(query): return "search-" + query
            case .barcode: return "barcode"
            case .label: return "label"
            }
        }
    }

    let mode: Mode
    /// Called with an ingredient to review and a note on where its numbers came from, or nil when cancelled.
    var onDraft: (MealIngredient?, String) -> Void

    @State private var query = ""
    @State private var results: [FoodLookupResult] = []
    @State private var problems: [String] = []
    @State private var searched = false
    @State private var working = false
    @State private var status = ""
    @State private var message: String?
    @State private var found: FoodLookupResult?
    @State private var manualCode = ""
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { onDraft(nil, "") }
                    }
                }
        }
        .onAppear(perform: load)
    }

    private var title: String {
        switch mode {
        case .search: return "Search Foods"
        case .barcode: return found == nil ? "Scan Barcode" : "Choose a Serving"
        case .label: return "Photo of a Label"
        }
    }

    @ViewBuilder
    private var content: some View {
        switch mode {
        case .search: searchContent
        case .barcode: barcodeContent
        case .label: labelContent
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if case let .search(initial) = mode {
            query = initial
            if !initial.trimmingCharacters(in: .whitespaces).isEmpty { runSearch() }
        }
    }

    private static func note(_ result: FoodLookupResult) -> String {
        "From \(result.source.name). Check the numbers against the package or menu before saving."
    }

    // MARK: Search

    private var searchContent: some View {
        List {
            Section(footer: Text(searchFooter)) {
                HStack {
                    TextField("Food, brand or restaurant item", text: $query)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                        .submitLabel(.search)
                        .onSubmit(runSearch)
                    if working { ProgressView() }
                }
                Button("Search", action: runSearch)
                    .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || working)
                if FoodLookupKeys.usda == FoodLookupKeys.usdaDemoKey {
                    NavigationLink(destination: FoodLookupSettingsView()) {
                        Label("Get a Free USDA Key", systemImage: "key")
                    }
                }
            }
            // With results from the other source, a source that failed is only a note.
            ForEach(problems, id: \.self) { problem in
                Label(
                    results.isEmpty ? problem : problem + " Showing the other source's results.",
                    systemImage: results.isEmpty ? "exclamationmark.triangle.fill" : "info.circle"
                )
                .font(.footnote)
                .foregroundColor(results.isEmpty ? .orange : .secondary)
            }
            if searched, !working, results.isEmpty, problems.isEmpty {
                Text("Nothing found. Try fewer or different words.")
                    .foregroundColor(.secondary)
            }
            if !results.isEmpty {
                Section(header: Text("Results")) {
                    ForEach(results) { result in
                        NavigationLink {
                            FoodServingChooser(result: result) { serving in
                                onDraft(result.draft(serving), Self.note(result))
                            }
                        } label: {
                            resultRow(result)
                        }
                    }
                }
            }
        }
    }

    private var searchFooter: String {
        var text = "Searches USDA FoodData Central and Open Food Facts, which include many brands and some restaurant items."
        if FoodLookupKeys.usda == FoodLookupKeys.usdaDemoKey {
            text += " USDA's shared demo key allows only a few searches an hour; a free key of your own takes about two minutes."
        }
        return text
    }

    private func resultRow(_ result: FoodLookupResult) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(result.title)
            let first = result.servings.first
            Text(([result.source == .usda ? "USDA" : "Open Food Facts", result.detail, first?.text].compactMap { $0 })
                .joined(separator: " · ")
                + (first.map { " · " + MealBuilderFormat.macros($0.macros) } ?? ""))
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    private func runSearch() {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !working else { return }
        working = true
        Task {
            let found = await FoodLookup.search(text)
            results = found.results
            problems = found.problems
            searched = true
            working = false
        }
    }

    // MARK: Barcode

    @ViewBuilder
    private var barcodeContent: some View {
        if let found {
            FoodServingChooser(result: found) { serving in
                onDraft(found.draft(serving), Self.note(found))
            }
        } else {
            VStack(spacing: 0) {
                if working {
                    Spacer()
                    ProgressView(status)
                    Spacer()
                } else if message == nil, BarcodeScanner.isAvailable {
                    BarcodeScanner { code in lookUp(code) }
                        .ignoresSafeArea(edges: .bottom)
                } else {
                    Spacer()
                    if let message {
                        Text(message)
                            .multilineTextAlignment(.center)
                            .foregroundColor(.secondary)
                            .padding()
                        Button("Scan Again") { self.message = nil }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Text("This phone can't scan barcodes with the camera. Type the numbers under the barcode instead.")
                            .multilineTextAlignment(.center)
                            .foregroundColor(.secondary)
                            .padding()
                    }
                    Spacer()
                }
                HStack {
                    TextField("Or type the barcode numbers", text: $manualCode)
                        .keyboardType(.numberPad)
                        .textFieldStyle(.roundedBorder)
                    Button("Look Up") { lookUp(manualCode) }
                        .disabled(manualCode.filter(\.isNumber).count < 6 || working)
                }
                .padding()
                .background(Color(.systemBackground))
            }
        }
    }

    private func lookUp(_ code: String) {
        let digits = code.filter(\.isNumber)
        guard !digits.isEmpty, !working else { return }
        working = true
        status = "Looking up \(digits)…"
        Task {
            do {
                found = try await FoodLookup.barcode(digits)
            } catch FoodLookupError.notFound {
                message = "No food with barcode \(digits) was found in Open Food Facts or USDA. Try Search Foods, or a photo of the label."
            } catch {
                message = error.localizedDescription
            }
            working = false
        }
    }

    // MARK: Label photo

    private var labelContent: some View {
        List {
            Section(footer: Text("Take the photo straight on, with the whole Nutrition Facts panel in view. It is read on this phone"
                    + (MealPhotoEstimator.isAvailable ? ", or by \(MealPhotoEstimator.providerName) when the phone can't read it." : ".")))
            {
                PhotoInputButtons(onImage: read)
                    .disabled(working)
            }
            if working {
                HStack {
                    ProgressView()
                    Text(status).foregroundColor(.secondary)
                }
            }
            if let message {
                Section {
                    Text(message).foregroundColor(.secondary)
                    Button("Enter It Yourself") {
                        onDraft(NutritionLabelValues().draft(name: ""), "")
                    }
                }
            }
        }
    }

    private func read(_ image: UIImage) {
        guard !working else { return }
        working = true
        message = nil
        status = "Reading the label…"
        Task {
            defer { working = false }
            var values = NutritionLabelValues()
            do {
                let lines = try await NutritionLabelReader.lines(in: image)
                values = NutritionLabelReader.parse(lines)
            } catch {
                LogManager.shared.log(category: .general, message: "Label reading failed: \(error.localizedDescription)")
            }
            if values.carbs == nil, MealPhotoEstimator.isAvailable {
                status = "Asking \(MealPhotoEstimator.providerName) to read it…"
                do {
                    let read = try await MealPhotoEstimator.readLabel(image)
                    onDraft(read.values.draft(name: read.name), "Read by \(MealPhotoEstimator.providerName) from the label photo. Check every number against the label before saving.")
                } catch {
                    message = error.localizedDescription
                }
                return
            }
            guard values.foundAnything else {
                message = "No nutrition facts could be read. Try again closer, straight on and in good light"
                    + (MealPhotoEstimator.isAvailable ? "." : ", or add a Gemini, Claude or ChatGPT API key in Food Lookup settings so AI can read labels.")
                return
            }
            onDraft(values.draft(name: ""), "Read from the label photo on this phone. Check every number against the label; anything not read is 0.")
        }
    }
}

/// The servings a food can be saved with, such as its label serving, household measures and 100 g.
struct FoodServingChooser: View {
    let result: FoodLookupResult
    var onChoose: (FoodServingOption) -> Void

    @State private var servings: [FoodServingOption] = []
    @State private var loadingPortions = false
    @State private var loaded = false

    var body: some View {
        List {
            Section(
                header: Text(result.title),
                footer: Text("From \(result.source.name). Pick the serving you'll measure by; amounts can still be given in grams when the serving's weight is known.")
            ) {
                ForEach(servings) { serving in
                    Button { onChoose(serving) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(serving.text).foregroundColor(.primary)
                            Text(MealBuilderFormat.macros(serving.macros))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }
                if loadingPortions {
                    HStack {
                        ProgressView()
                        Text("Looking for more portions…").foregroundColor(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Choose a Serving")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    /// USDA's household portions, such as "1 cup", come from the food's full record.
    private func load() async {
        guard !loaded else { return }
        loaded = true
        servings = result.servings
        guard let id = result.usdaID, result.detail != "Branded",
              let hundred = result.servings.first(where: { $0.grams == 100 && $0.label == "100 g" })
        else { return }
        loadingPortions = true
        defer { loadingPortions = false }
        guard let portions = try? await USDAFoodData.portions(id, per100: hundred.macros) else { return }
        let known = Set(servings.map { $0.label.lowercased() })
        let extra = portions.filter { !known.contains($0.label.lowercased()) }
        let insertAt = servings.firstIndex(where: { $0.id == hundred.id }) ?? servings.count
        servings.insert(contentsOf: extra, at: insertAt)
    }
}

// MARK: - Estimating from a photo

/// Has Gemini, Claude or ChatGPT estimate the items in a photo of a meal, to review and add to a meal as estimated items.
struct PlatePhotoView: View {
    var onAdd: ([MealComponent]) -> Void
    var onClose: () -> Void

    @ObservedObject private var mealWithFatProtein = Storage.shared.mealWithFatProtein
    @State private var hasKey = MealPhotoEstimator.isAvailable
    @State private var image: UIImage?
    @State private var mealDescription = ""
    @State private var working = false
    @State private var result: MealPhotoResult?
    @State private var gramsTexts: [String: String] = [:]
    @State private var excluded: Set<String> = []
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                if !hasKey {
                    Section(footer: Text("AI estimates each item's weight, carbs, fat and protein from the photo. It needs one API key, kept on this phone only. Google's Gemini key is free and takes about a minute: the next screen walks through it, with links.")) {
                        NavigationLink(destination: FoodLookupSettingsView()) {
                            Label("Set Up a Free Key", systemImage: "key")
                        }
                    }
                } else {
                    Section(header: Text("Photo")) {
                        if let image {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity, maxHeight: 220)
                        }
                        PhotoInputButtons { picked in
                            image = picked
                            result = nil
                            problem = nil
                        }
                        .disabled(working)
                    }
                    Section(
                        header: Text("Description"),
                        footer: Text("Optional, and it helps: the restaurant, the dish, or anything hidden, such as “Chipotle chicken burrito bowl with white rice”.")
                    ) {
                        TextField("What is it?", text: $mealDescription, axis: .vertical)
                    }
                    Section {
                        Button(action: estimate) {
                            if working {
                                HStack {
                                    ProgressView()
                                    Text("Estimating…")
                                }
                            } else {
                                Text(result == nil ? "Estimate" : "Estimate Again")
                            }
                        }
                        .disabled(image == nil || working)
                    }
                }

                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                    }
                }

                if let result {
                    Section(
                        header: Text("Items"),
                        footer: Text("Change a weight and that item's numbers follow. Untick anything that won't be eaten.")
                    ) {
                        if result.items.isEmpty {
                            Text("No food was found in the photo.").foregroundColor(.secondary)
                        }
                        ForEach(result.items) { item in
                            itemRow(item)
                        }
                    }
                    if !result.note.isEmpty {
                        Section(header: Text("\(MealPhotoEstimator.providerName)'s note")) {
                            Text(result.note).font(.callout)
                        }
                    }
                    Section(
                        header: Text("Total"),
                        footer: Text("Estimates from a photo can be well off. Check them, the carbs above all, before dosing.")
                    ) {
                        Text(MealBuilderFormat.macros(totals, includeFatProtein: mealWithFatProtein.value))
                            .font(.headline)
                        Button("Add to Meal") {
                            onAdd(components)
                            onClose()
                        }
                        .disabled(components.isEmpty)
                    }
                }
            }
            .navigationTitle("Estimate From Photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onClose)
                }
            }
            .onAppear { hasKey = MealPhotoEstimator.isAvailable }
        }
    }

    private func itemRow(_ item: MealPhotoItem) -> some View {
        let included = !excluded.contains(item.id)
        return HStack(alignment: .top, spacing: 10) {
            Button {
                if included { excluded.insert(item.id) } else { excluded.remove(item.id) }
            } label: {
                Image(systemName: included ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
            }
            .buttonStyle(.borderless)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(item.name).foregroundColor(included ? .primary : .secondary)
                    if item.confidence == "low" {
                        Text("Unsure")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(.orange)
                    }
                }
                HStack {
                    if item.grams > 0 {
                        TextField("Grams", text: Binding(
                            get: { gramsTexts[item.id] ?? MealAmountFormat.number(item.grams.rounded()) },
                            set: { gramsTexts[item.id] = $0 }
                        ))
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 80)
                        Text("g").foregroundColor(.secondary)
                    }
                    Spacer(minLength: 0)
                    if let macros = MealComposition.macros(of: component(item), ingredients: [:], meals: [:]) {
                        Text(MealBuilderFormat.macros(macros, includeFatProtein: mealWithFatProtein.value))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }

    /// The item at its edited weight.
    private func component(_ item: MealPhotoItem) -> MealComponent {
        var component = MealComponent.estimated(item.estimate)
        if item.grams > 0, let text = gramsTexts[item.id], let grams = MealAmountFormat.parse(text) {
            component.amount = grams
        }
        return component
    }

    private var components: [MealComponent] {
        (result?.items ?? []).filter { !excluded.contains($0.id) }.map(component)
    }

    private var totals: MealMacros {
        components.reduce(MealMacros.zero) { sum, component in
            sum + (MealComposition.macros(of: component, ingredients: [:], meals: [:]) ?? .zero)
        }
    }

    private func estimate() {
        guard let image, !working else { return }
        working = true
        problem = nil
        let described = mealDescription
        Task {
            do {
                let estimated = try await MealPhotoEstimator.estimateMeal(image, description: described)
                result = estimated
                gramsTexts = [:]
                excluded = []
            } catch {
                problem = error.localizedDescription
            }
            working = false
        }
    }
}

/// Marks an item whose numbers were estimated from a photo.
struct MealEstimateTag: View {
    var body: some View {
        Text("Estimate")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.orange.opacity(0.18)))
            .foregroundColor(.orange)
    }
}

// MARK: - Settings

/// The API keys for food lookup, kept on this phone only. A service without a key shows how to get one, step by
/// step, with links and a button that pastes the copied key.
struct FoodLookupSettingsView: View {
    @State private var usdaKey = ""
    @State private var anthropicKey = ""
    @State private var openAIKey = ""
    @State private var geminiKey = ""
    @State private var loaded = false
    @ObservedObject private var photoAIProvider = Storage.shared.photoAIProvider
    @ObservedObject private var openAIModel = Storage.shared.openAIModel
    @ObservedObject private var geminiModel = Storage.shared.geminiModel

    /// The services with a key typed in, in the order shown.
    private var savedProviders: [PhotoAIProvider] {
        [
            geminiKey.isEmpty ? nil : PhotoAIProvider.gemini,
            anthropicKey.isEmpty ? nil : .claude,
            openAIKey.isEmpty ? nil : .chatGPT,
        ].compactMap { $0 }
    }

    var body: some View {
        Form {
            Section {
                Text("Barcodes and label photos work without any key. Search Foods works without one too, but slowly; a free USDA key fixes that. Photos of meals need one AI key: Gemini is free, Claude and ChatGPT cost a few cents a photo. Keys stay on this phone.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

            APIKeySetupSection(
                title: "USDA FoodData Central",
                cost: "Free",
                purpose: "Makes Search Foods reliable. Without it, a shared demo key allows only a few searches an hour.",
                steps: [
                    .init("Open the sign-up form and enter your name and email.", link: "Open USDA Sign-Up", url: "https://api.data.gov/signup/"),
                    .init("The key appears on the page and arrives by email right away."),
                    .init("Copy the key, come back here and tap Paste Key."),
                ],
                keyHint: "USDA key",
                key: $usdaKey
            )

            APIKeySetupSection(
                title: "Gemini (Google)",
                cost: "Free",
                purpose: "Estimates meals from photos, and reads labels this phone can't. On the free tier Google may use what's sent to improve its products.",
                steps: [
                    .init("Open Google AI Studio and sign in with any Google account.", link: "Open Google AI Studio", url: "https://aistudio.google.com/apikey"),
                    .init("Tap Create API key. If asked for a project, choose the one offered or create one."),
                    .init("Copy the key (it starts with AIza), come back here and tap Paste Key."),
                ],
                keyHint: "Gemini API key",
                key: $geminiKey,
                modelPlaceholder: "gemini-flash-latest",
                model: $geminiModel.value
            )

            APIKeySetupSection(
                title: "Claude (Anthropic)",
                cost: "Pay as you go",
                purpose: "Estimates meals from photos, and reads labels this phone can't. About 1 to 3 cents a photo. A Claude.ai subscription doesn't include this.",
                steps: [
                    .init("Open the Claude Console and sign up or sign in.", link: "Open Claude Console", url: "https://console.anthropic.com/"),
                    .init("Add credit under Billing; $5 lasts a long time.", link: "Open Billing", url: "https://console.anthropic.com/settings/billing"),
                    .init("Under API Keys, tap Create Key and copy it (it starts with sk-ant-).", link: "Open API Keys", url: "https://console.anthropic.com/settings/keys"),
                    .init("Come back here and tap Paste Key."),
                ],
                keyHint: "Anthropic API key",
                key: $anthropicKey
            )

            APIKeySetupSection(
                title: "ChatGPT (OpenAI)",
                cost: "Pay as you go",
                purpose: "Estimates meals from photos, and reads labels this phone can't. About 1 to 3 cents a photo. A ChatGPT Plus or Pro subscription doesn't include this.",
                steps: [
                    .init("Open the OpenAI platform and sign up or sign in.", link: "Open OpenAI Platform", url: "https://platform.openai.com/"),
                    .init("Add credit under Billing; $5 lasts a long time.", link: "Open Billing", url: "https://platform.openai.com/settings/organization/billing/overview"),
                    .init("Under API keys, tap Create new secret key and copy it (it starts with sk-).", link: "Open API Keys", url: "https://platform.openai.com/api-keys"),
                    .init("Come back here and tap Paste Key."),
                ],
                keyHint: "OpenAI API key",
                key: $openAIKey,
                modelPlaceholder: "gpt-5",
                model: $openAIModel.value
            )

            Section(
                header: Text("Photos"),
                footer: Text("A photo is sent only when you ask for an estimate, or when a label can't be read on this phone.")
            ) {
                if savedProviders.count > 1 {
                    Picker("Use", selection: $photoAIProvider.value) {
                        ForEach(savedProviders) { Text($0.name).tag($0.rawValue) }
                    }
                } else {
                    Text(savedProviders.first.map { "Using \($0.name)." } ?? "Add a Gemini, Claude or ChatGPT key above to use photos.")
                        .foregroundColor(.secondary)
                }
            }

            Section {
                Text("Keys are kept in this phone's Keychain only. They are not shared through Nightscout, settings exports or backups, so add them on each phone that needs them.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
        .navigationTitle("Food Lookup")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded else { return }
            usdaKey = FoodLookupKeys.load(FoodLookupKeys.usdaAccount) ?? ""
            anthropicKey = FoodLookupKeys.load(FoodLookupKeys.anthropicAccount) ?? ""
            openAIKey = FoodLookupKeys.load(FoodLookupKeys.openAIAccount) ?? ""
            geminiKey = FoodLookupKeys.load(FoodLookupKeys.geminiAccount) ?? ""
            loaded = true
        }
        .onChange(of: usdaKey) { _, value in
            if loaded { FoodLookupKeys.save(value, account: FoodLookupKeys.usdaAccount) }
        }
        .onChange(of: anthropicKey) { _, value in
            if loaded { FoodLookupKeys.save(value, account: FoodLookupKeys.anthropicAccount) }
        }
        .onChange(of: openAIKey) { _, value in
            if loaded { FoodLookupKeys.save(value, account: FoodLookupKeys.openAIAccount) }
        }
        .onChange(of: geminiKey) { _, value in
            if loaded { FoodLookupKeys.save(value, account: FoodLookupKeys.geminiAccount) }
        }
    }
}

/// One service's key: how to get it while none is saved, the key itself, and its model name where it has one.
struct APIKeySetupSection: View {
    struct Step: Identifiable {
        let id = UUID()
        var text: String
        var link: String?
        var url: URL?

        init(_ text: String, link: String? = nil, url: String? = nil) {
            self.text = text
            self.link = link
            self.url = url.flatMap(URL.init(string:))
        }
    }

    let title: String
    let cost: String
    let purpose: String
    let steps: [Step]
    let keyHint: String
    @Binding var key: String
    var modelPlaceholder: String?
    var model: Binding<String>?

    @State private var showingSteps = false

    init(
        title: String,
        cost: String,
        purpose: String,
        steps: [Step],
        keyHint: String,
        key: Binding<String>,
        modelPlaceholder: String? = nil,
        model: Binding<String>? = nil
    ) {
        self.title = title
        self.cost = cost
        self.purpose = purpose
        self.steps = steps
        self.keyHint = keyHint
        _key = key
        self.modelPlaceholder = modelPlaceholder
        self.model = model
    }

    var body: some View {
        Section(
            header: HStack {
                Text(title)
                Spacer()
                Text(cost)
            },
            footer: Text(purpose)
        ) {
            if key.isEmpty || showingSteps {
                ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(index + 1). \(step.text)")
                            .font(.callout)
                        if let link = step.link, let url = step.url {
                            Link(destination: url) {
                                Label(link, systemImage: "arrow.up.right.square")
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            HStack {
                if key.isEmpty {
                    SecureField(keyHint, text: $key)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                } else {
                    Label("Key saved", systemImage: "checkmark.circle.fill")
                        .foregroundColor(.green)
                    Spacer()
                }
                PasteButton(payloadType: String.self) { strings in
                    let pasted = (strings.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !pasted.isEmpty else { return }
                    DispatchQueue.main.async {
                        key = pasted
                        showingSteps = false
                    }
                }
                .labelStyle(.titleOnly)
                .buttonBorderShape(.capsule)
            }

            if !key.isEmpty {
                if let model, let modelPlaceholder {
                    HStack {
                        Text("Model")
                        TextField(modelPlaceholder, text: model)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                    }
                }
                Button(showingSteps ? "Hide Steps" : "How to Get a Key") { showingSteps.toggle() }
                Button("Remove Key", role: .destructive) { key = "" }
            }
        }
    }
}

// MARK: - Camera and photos

/// "Take Photo" and "Choose Photo" buttons.
struct PhotoInputButtons: View {
    var onImage: (UIImage) -> Void

    @State private var showingCamera = false
    @State private var pickerItem: PhotosPickerItem?

    var body: some View {
        if CameraPicker.isAvailable {
            Button { showingCamera = true } label: {
                Label("Take Photo", systemImage: "camera")
            }
            .fullScreenCover(isPresented: $showingCamera) {
                CameraPicker { image in
                    showingCamera = false
                    if let image { onImage(image) }
                }
                .ignoresSafeArea()
            }
        }
        PhotosPicker(selection: $pickerItem, matching: .images) {
            Label("Choose Photo", systemImage: "photo.on.rectangle")
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    onImage(image)
                }
                pickerItem = nil
            }
        }
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    var onImage: (UIImage?) -> Void

    static var isAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_: UIImagePickerController, context _: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onImage: onImage)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onImage: (UIImage?) -> Void

        init(onImage: @escaping (UIImage?) -> Void) {
            self.onImage = onImage
        }

        func imagePickerController(_: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onImage(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_: UIImagePickerController) {
            onImage(nil)
        }
    }
}

/// The camera, reporting the first product barcode it reads.
struct BarcodeScanner: UIViewControllerRepresentable {
    var onCode: (String) -> Void

    @MainActor static var isAvailable: Bool {
        DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.ean13, .ean8, .upce, .code128, .itf14])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context _: Context) {
        if !scanner.isScanning {
            try? scanner.startScanning()
        }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator _: Coordinator) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onCode: onCode)
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void
        private var reported = false

        init(onCode: @escaping (String) -> Void) {
            self.onCode = onCode
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems _: [RecognizedItem]) {
            guard !reported else { return }
            for item in addedItems {
                if case let .barcode(barcode) = item, let code = barcode.payloadStringValue, !code.isEmpty {
                    reported = true
                    dataScanner.stopScanning()
                    onCode(code)
                    return
                }
            }
        }
    }
}

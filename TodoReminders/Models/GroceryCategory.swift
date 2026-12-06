import Foundation

/// The grocery sections shared by the Android and iOS clients.  The persisted
/// value is the section title, so matching accepts both localized titles.
enum GroceryCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case babyCare = "baby_care", bakery, bakingItems = "baking_items", beverages
    case breadsCereals = "breads_cereals", cannedFoodsSoups = "canned_foods_soups"
    case coffeeTea = "coffee_tea", dairyEggsCheese = "dairy_eggs_cheese", deli
    case frozenFoods = "frozen_foods", householdItems = "household_items", meat
    case oilsDressings = "oils_dressings", pastaRiceBeans = "pasta_rice_beans"
    case personalCareHealth = "personal_care_health", petCare = "pet_care", produce
    case saucesCondiments = "sauces_condiments", seafood, snacksCandy = "snacks_candy"
    case spicesSeasonings = "spices_seasonings", wineBeerSpirits = "wine_beer_spirits", other

    var id: String { rawValue }

    private var titleKey: String { "GroceryCategory.\(rawValue)" }

    var title: String {
        NSLocalizedString(titleKey, bundle: AppLanguage.stringsBundle, comment: "Grocery section name")
    }

    private static let savedTitles: [String: GroceryCategory] = {
        var titles: [String: GroceryCategory] = [:]
        for category in allCases {
            for name in [category.rawValue,
                         AppLanguage.text(category.titleKey, in: "en"),
                         AppLanguage.text(category.titleKey, in: "zh-Hans")] {
                let key = name.lowercased()
                if titles[key] == nil { titles[key] = category }
            }
        }
        return titles
    }()

    static func from(sectionTitle: String?) -> GroceryCategory? {
        guard let normalized = sectionTitle?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !normalized.isEmpty else { return nil }
        return savedTitles[normalized] ?? allCases.first { $0.title.lowercased() == normalized }
    }

    static func from(id: String?) -> GroceryCategory {
        allCases.first { $0.rawValue == id } ?? .other
    }
}

/// Swift port of Android's seven-tier `GroceryCategorizer` pipeline. The word
/// data itself lives in `GroceryLexicon.swift`, generated from Android's clean-room lexicon.
enum GroceryCategorizer {
    static func category(for rawTitle: String, preferredCategory: GroceryCategory? = nil) -> GroceryCategory {
        let normalized = normalizeForLookup(rawTitle)
        if let preferredCategory { return preferredCategory }
        switch preservationState(rawTitle) {
        case .frozen: return .frozenFoods
        case .canned: return .cannedFoodsSoups
        case .none: break
        }
        guard !normalized.isEmpty else { return .other }
        if let exact = GroceryLexicon.exactCategories[normalized] { return exact }
        if let phrase = matchPhrase(normalized) { return phrase }
        if let translated = translateChineseToEnglish(normalized) {
            let normalizedEnglish = singularizePhrase(translated)
            if let exact = GroceryLexicon.exactCategories[normalizedEnglish] { return exact }
            if let phrase = matchPhrase(normalizedEnglish) { return phrase }
        }
        return inferCategory(normalized) ?? .other
    }

    static func normalizeForLookup(_ raw: String) -> String {
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        var text = raw.precomposedStringWithCompatibilityMapping.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        text = replacing(text, pattern: "\\$\\s*\\d+(?:[.,]\\d+)?", with: " ")
        text = replacing(text, pattern: "^[\\s•*\\-–—;:.,#>]+", with: "")
        text = text.map { fractionCharacters.contains($0) ? " " : String($0) }.joined()
        text = replacing(text, pattern: "\\d+(?:[.,/]\\d+)?", with: " ")
        text = replacing(text, pattern: "[" + MatchTerms.groceryQuantityNumerals + "\\d]+(?:" + (MatchTerms.groceryQuantityWords + ["[" + MatchTerms.groceryQuantityChars + "]"]).joined(separator: "|") + ")", with: " ")
        text = replacing(text, pattern: "([\\u4E00-\\u9FFF])([a-zA-Z])", with: "$1 $2")
        text = replacing(text, pattern: "([a-zA-Z])([\\u4E00-\\u9FFF])", with: "$1 $2")
        let tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
            .filter { !stripTokens.contains($0) }
            .map { replacing(replacing($0, pattern: "^[,.;:()\\[\\]]+", with: ""), pattern: "[,.;:()\\[\\]]+$", with: "") }
            .filter { !$0.isEmpty }
        return singularizePhrase(tokens.joined(separator: " "))
    }

    private enum PreservationState { case none, frozen, canned }

    private static func preservationState(_ raw: String) -> PreservationState {
        if frozenCJKTerms.contains(where: { raw.contains($0) }) { return .frozen }
        if cannedCJKTerms.contains(where: { raw.contains($0) }) { return .canned }
        let normalized = raw.precomposedStringWithCompatibilityMapping.lowercased()
        if nonFoodCanPhrases.contains(where: { normalized.contains($0) }) { return .none }
        let words = Set(normalized.split { !$0.isLetter }.map(String.init))
        if !words.isDisjoint(with: frozenWords) { return .frozen }
        if !words.isDisjoint(with: cannedWords) { return .canned }
        return .none
    }

    private static func matchPhrase(_ normalized: String) -> GroceryCategory? {
        let padded = " \(normalized) "
        for entry in GroceryLexicon.phraseEntries {
            if containsCJK(entry.term) {
                if normalized == entry.term || normalized.split(separator: " ").contains(where: { $0 == entry.term }) { return entry.category }
            } else if padded.contains(" \(entry.term) ") {
                return entry.category
            }
        }
        return nil
    }

    private static func translateChineseToEnglish(_ normalized: String) -> String? {
        if let direct = GroceryLexicon.chineseToEnglish[normalized] { return direct }
        for key in chineseKeys where normalized.contains(key) { return GroceryLexicon.chineseToEnglish[key] }
        return nil
    }

    private static func inferCategory(_ normalized: String) -> GroceryCategory? {
        if containsCJK(normalized), let inferred = inferChineseCategory(normalized) { return inferred }
        guard let last = normalized.split(separator: " ").last.map(String.init) else { return nil }
        return switch last {
        case "juice", "soda", "lemonade": .beverages
        case "tea", "coffee", "latte", "espresso": .coffeeTea
        case "wine", "beer", "ale", "whiskey": .wineBeerSpirits
        case "cheese", "yogurt", "milk": .dairyEggsCheese
        case "oil", "vinegar", "dressing": .oilsDressings
        case "sauce", "salsa", "ketchup": .saucesCondiments
        case "soup", "broth": .cannedFoodsSoups
        case "bread", "bagel", "cereal": .breadsCereals
        case "cake", "pie", "muffin", "croissant": .bakery
        case "chip", "cookie", "candy": .snacksCandy
        case "detergent", "cleaner": .householdItems
        case "shampoo", "toothpaste", "lotion": .personalCareHealth
        default: nil
        }
    }

    private static func inferChineseCategory(_ text: String) -> GroceryCategory? {
        let rules: [(GroceryCategory, [String])] = MatchTerms.groceryChineseSuffixRules
        return rules.first(where: { rule in
            rule.1.contains(where: { ending in text.hasSuffix(ending) })
        })?.0
    }

    private static func singularizePhrase(_ phrase: String) -> String {
        phrase.split(separator: " ").map { singularizeToken(String($0)) }.joined(separator: " ")
    }

    private static func singularizeToken(_ token: String) -> String {
        guard token.count > 3, !invariantPlurals.contains(token), !containsCJK(token) else { return token }
        if token.hasSuffix("ies") && token.count > 4 { return String(token.dropLast(3)) + "y" }
        if token.hasSuffix("oes") && token.count > 4 { return String(token.dropLast(2)) }
        if token.hasSuffix("ves") && token.count > 4 { return String(token.dropLast(3)) + "f" }
        if ["ches", "shes", "xes", "sses"].contains(where: token.hasSuffix) { return String(token.dropLast(2)) }
        if token.hasSuffix("s") && !token.hasSuffix("ss") && !token.hasSuffix("us") { return String(token.dropLast()) }
        return token
    }

    private static func replacing(_ text: String, pattern: String, with replacement: String) -> String {
        text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
    }

    private static func containsCJK(_ text: String) -> Bool { text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) } }

    private static let chineseKeys = GroceryLexicon.chineseToEnglish.keys.sorted { $0.count > $1.count }
    private static let fractionCharacters = Set("½⅓⅔¼¾⅕⅖⅗⅘⅙⅚⅛⅜⅝⅞⅐⅑⅒")
    private static let stripTokens: Set<String> = Set(["of", "a", "an", "the", "fresh", "organic", "raw", "cup", "cups", "tbsp", "tbs", "tablespoon", "tablespoons", "tsp", "teaspoon", "teaspoons", "oz", "ounce", "ounces", "lb", "lbs", "pound", "pounds", "g", "gr", "gram", "grams", "kg", "mg", "ml", "l", "liter", "liters", "litre", "litres", "pint", "pints", "quart", "quarts", "gallon", "gallons", "clove", "cloves", "sprig", "sprigs", "bunch", "slice", "slices", "stick", "sticks", "head", "stalk", "stalks", "piece", "pieces", "can", "cans", "jar", "jars", "package", "packages", "pkg", "pack", "packs", "bag", "bags", "box", "boxes", "bottle", "bottles", "container", "carton", "cartons", "dozen", "small", "medium", "large", "x"]).union(MatchTerms.groceryStripCJK)
    private static let invariantPlurals: Set<String> = ["oats", "hummus", "couscous", "asparagus", "molasses", "cheerios", "tots", "lettuce", "rice", "cheese", "juice", "sauce", "bass", "swiss", "glass"]
    private static let frozenWords: Set<String> = ["frozen", "freeze", "congelado", "congelada", "congelados", "congeladas", "surgele", "surgelé", "surgelée", "tiefkühl", "tiefgekühlt", "tiefkuehl", "diepvries", "bevroren", "fryst", "pakaste"]
    private static let cannedWords: Set<String> = ["canned", "tinned", "tin", "tins", "can", "cans", "jar", "jars", "jarred", "enlatado", "enlatada", "conserva", "conservas", "conserve", "konserven"]
    private static let frozenCJKTerms = MatchTerms.groceryFrozenCJK
    private static let cannedCJKTerms = MatchTerms.groceryCannedCJK
    private static let nonFoodCanPhrases = ["trash can", "garbage can", "watering can", "tin foil"]
}

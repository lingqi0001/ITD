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

    var englishTitle: String {
        switch self {
        case .babyCare: "Baby Care"; case .bakery: "Bakery"; case .bakingItems: "Baking Items"
        case .beverages: "Beverages"; case .breadsCereals: "Breads & Cereals"; case .cannedFoodsSoups: "Canned Foods & Soups"
        case .coffeeTea: "Coffee & Tea"; case .dairyEggsCheese: "Dairy, Eggs & Cheese"; case .deli: "Deli"
        case .frozenFoods: "Frozen Foods"; case .householdItems: "Household Items"; case .meat: "Meat"
        case .oilsDressings: "Oils & Dressings"; case .pastaRiceBeans: "Pasta, Rice & Beans"
        case .personalCareHealth: "Personal Care & Health"; case .petCare: "Pet Care"; case .produce: "Produce"
        case .saucesCondiments: "Sauces & Condiments"; case .seafood: "Seafood"; case .snacksCandy: "Snacks & Candy"
        case .spicesSeasonings: "Spices & Seasonings"; case .wineBeerSpirits: "Wine, Beer & Spirits"; case .other: "Other"
        }
    }

    var chineseTitle: String {
        switch self {
        case .babyCare: "婴儿护理"; case .bakery: "烘焙食品"; case .bakingItems: "烘焙原料"
        case .beverages: "饮料"; case .breadsCereals: "面包与谷物"; case .cannedFoodsSoups: "罐头与汤品"
        case .coffeeTea: "咖啡与茶"; case .dairyEggsCheese: "乳制品、蛋类与奶酪"; case .deli: "熟食"
        case .frozenFoods: "冷冻食品"; case .householdItems: "家居用品"; case .meat: "肉类"
        case .oilsDressings: "食用油与沙拉酱"; case .pastaRiceBeans: "意面、米与豆类"
        case .personalCareHealth: "个人护理与健康"; case .petCare: "宠物护理"; case .produce: "生鲜果蔬"
        case .saucesCondiments: "酱料与调味品"; case .seafood: "海鲜"; case .snacksCandy: "零食与糖果"
        case .spicesSeasonings: "香料与调料"; case .wineBeerSpirits: "酒类"; case .other: "其他"
        }
    }

    static var usesChinese: Bool { Locale.preferredLanguages.first?.hasPrefix("zh") == true }
    var title: String { Self.usesChinese ? chineseTitle : englishTitle }

    static func from(sectionTitle: String?) -> GroceryCategory? {
        guard let normalized = sectionTitle?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !normalized.isEmpty else { return nil }
        return allCases.first { $0.rawValue == normalized || $0.englishTitle.lowercased() == normalized || $0.chineseTitle == normalized }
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
        text = replacing(text, pattern: "[一二两三四五六七八九十百千万\\d]+(?:千克|毫升|[瓶盒袋包斤克升听罐条个颗只块片箱打])", with: " ")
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
        let rules: [(GroceryCategory, [String])] = [
            (.beverages, ["果汁", "橙汁", "汽水", "可乐", "苏打水"]), (.coffeeTea, ["咖啡", "拿铁", "茶"]),
            (.wineBeerSpirits, ["啤酒", "红酒", "白酒", "葡萄酒", "洋酒"]), (.dairyEggsCheese, ["牛奶", "酸奶", "奶酪", "芝士", "鸡蛋"]),
            (.meat, ["猪肉", "牛肉", "羊肉", "鸡肉", "五花肉", "排骨"]), (.breadsCereals, ["面包", "吐司", "麦片"]),
            (.bakery, ["蛋糕", "蛋挞", "可颂"]), (.oilsDressings, ["食用油", "橄榄油", "沙拉酱"]),
            (.saucesCondiments, ["酱油", "辣酱", "番茄酱", "牛肉酱"]), (.snacksCandy, ["薯片", "饼干", "糖果", "巧克力"]),
            (.personalCareHealth, ["洗发水", "沐浴露", "牙膏", "洗面奶"]), (.householdItems, ["洗衣液", "洗洁精", "垃圾袋", "纸巾"]),
            (.petCare, ["猫粮", "狗粮", "猫砂"]),
        ]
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
    private static let stripTokens: Set<String> = ["of", "a", "an", "the", "fresh", "organic", "raw", "新鲜", "有机", "cup", "cups", "tbsp", "tbs", "tablespoon", "tablespoons", "tsp", "teaspoon", "teaspoons", "oz", "ounce", "ounces", "lb", "lbs", "pound", "pounds", "g", "gr", "gram", "grams", "kg", "mg", "ml", "l", "liter", "liters", "litre", "litres", "pint", "pints", "quart", "quarts", "gallon", "gallons", "clove", "cloves", "sprig", "sprigs", "bunch", "slice", "slices", "stick", "sticks", "head", "stalk", "stalks", "piece", "pieces", "can", "cans", "jar", "jars", "package", "packages", "pkg", "pack", "packs", "bag", "bags", "box", "boxes", "bottle", "bottles", "container", "carton", "cartons", "dozen", "small", "medium", "large", "x"]
    private static let invariantPlurals: Set<String> = ["oats", "hummus", "couscous", "asparagus", "molasses", "cheerios", "tots", "lettuce", "rice", "cheese", "juice", "sauce", "bass", "swiss", "glass"]
    private static let frozenWords: Set<String> = ["frozen", "freeze", "congelado", "congelada", "congelados", "congeladas", "surgele", "surgelé", "surgelée", "tiefkühl", "tiefgekühlt", "tiefkuehl", "diepvries", "bevroren", "fryst", "pakaste"]
    private static let cannedWords: Set<String> = ["canned", "tinned", "tin", "tins", "can", "cans", "jar", "jars", "jarred", "enlatado", "enlatada", "conserva", "conservas", "conserve", "konserven"]
    private static let frozenCJKTerms = ["冷冻", "冷凍", "速冻", "冰冻"]
    private static let cannedCJKTerms = ["罐装", "罐头", "罐頭"]
    private static let nonFoodCanPhrases = ["trash can", "garbage can", "watering can", "tin foil"]
}

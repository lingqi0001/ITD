import Foundation

/// The grocery sections shared by the Android and iOS clients.  The persisted
/// value is the section title, so matching accepts both localized titles.
enum GroceryCategory: String, CaseIterable, Identifiable {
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
}

/// A deliberately local classifier.  It covers the shared everyday vocabulary
/// and keeps unrecognized items in Other; people can always move an item to a
/// different section, which marks it as a manual choice.
enum GroceryCategorizer {
    static func category(for rawTitle: String) -> GroceryCategory {
        let text = rawTitle.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).lowercased()
        if contains(text, ["frozen", "冷冻", "冷凍", "速冻", "冰冻"]) { return .frozenFoods }
        if contains(text, ["canned", "tinned", "罐头", "罐裝", "罐装"]) { return .cannedFoodsSoups }
        let matches: [(GroceryCategory, [String])] = [
            (.produce, ["apple", "banana", "orange", "tomato", "potato", "onion", "lettuce", "vegetable", "fruit", "苹果", "香蕉", "番茄", "西红柿", "土豆", "洋葱", "蔬菜", "水果"]),
            (.dairyEggsCheese, ["milk", "yogurt", "cheese", "egg", "butter", "牛奶", "酸奶", "奶酪", "芝士", "鸡蛋", "黄油"]),
            (.meat, ["beef", "pork", "chicken", "lamb", "bacon", "sausage", "牛肉", "猪肉", "鸡肉", "羊肉", "培根", "香肠"]),
            (.seafood, ["fish", "salmon", "shrimp", "tuna", "seafood", "鱼", "虾", "三文鱼", "海鲜"]),
            (.breadsCereals, ["bread", "toast", "cereal", "oat", "bagel", "面包", "吐司", "麦片", "燕麦"]),
            (.bakery, ["cake", "pastry", "croissant", "muffin", "蛋糕", "可颂", "面包店"]),
            (.pastaRiceBeans, ["pasta", "noodle", "rice", "bean", "意面", "面条", "米", "大米", "豆"]),
            (.beverages, ["water", "juice", "soda", "lemonade", "饮料", "果汁", "汽水", "可乐", "矿泉水"]),
            (.coffeeTea, ["coffee", "tea", "latte", "咖啡", "茶", "拿铁"]),
            (.wineBeerSpirits, ["wine", "beer", "whiskey", "红酒", "白酒", "啤酒", "葡萄酒"]),
            (.saucesCondiments, ["ketchup", "sauce", "salsa", "soy sauce", "酱油", "番茄酱", "辣酱", "调味酱"]),
            (.spicesSeasonings, ["salt", "pepper", "spice", "seasoning", "盐", "胡椒", "香料", "调料"]),
            (.oilsDressings, ["oil", "vinegar", "dressing", "olive oil", "食用油", "橄榄油", "醋", "沙拉酱"]),
            (.snacksCandy, ["chip", "cookie", "candy", "chocolate", "薯片", "饼干", "糖果", "巧克力"]),
            (.householdItems, ["detergent", "cleaner", "tissue", "trash bag", "洗衣", "清洁", "纸巾", "垃圾袋"]),
            (.personalCareHealth, ["shampoo", "toothpaste", "lotion", "medicine", "洗发", "牙膏", "沐浴", "药"]),
            (.petCare, ["cat food", "dog food", "cat litter", "猫粮", "狗粮", "猫砂"]),
            (.babyCare, ["diaper", "baby", "婴儿", "尿布"]),
            (.bakingItems, ["flour", "sugar", "yeast", "baking", "面粉", "糖", "酵母", "烘焙"]),
            (.deli, ["deli", "ham", "sandwich", "熟食", "火腿", "三明治"])
        ]
        return matches.first(where: { contains(text, $0.1) })?.0 ?? .other
    }

    private static func contains(_ text: String, _ terms: [String]) -> Bool { terms.contains { text.contains($0) } }
}

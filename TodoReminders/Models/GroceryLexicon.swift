import Foundation

/// The grocery word list lives in `GroceryLexicon.json` (same folder, copied into the app bundle).
/// It is data, not UI text: edit the JSON to add or change words, no code change needed.
/// Originally generated from Android CleanRoomGroceryLexiconData.kt. Keep this data in sync with Android.
struct GroceryLexiconPair: Sendable, Decodable {
    let english: String
    let chinese: String
    let category: GroceryCategory

    private enum CodingKeys: String, CodingKey {
        case english = "en", chinese = "zh", category
    }
}

private struct GroceryLexiconFile: Sendable, Decodable {
    let pairs: [GroceryLexiconPair]
    /// Extra Chinese words that translate to an English entry but are not their own pair.
    let chineseAliases: [String: String]
}

enum GroceryLexicon {
    private static let file: GroceryLexiconFile = {
        guard let url = Bundle.main.url(forResource: "GroceryLexicon", withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            assertionFailure("GroceryLexicon.json is missing from the app bundle")
            return GroceryLexiconFile(pairs: [], chineseAliases: [:])
        }
        do {
            return try JSONDecoder().decode(GroceryLexiconFile.self, from: data)
        } catch {
            assertionFailure("GroceryLexicon.json failed to decode: \(error)")
            return GroceryLexiconFile(pairs: [], chineseAliases: [:])
        }
    }()

    static var pairs: [GroceryLexiconPair] { file.pairs }

    static let exactCategories: [String: GroceryCategory] = {
        var result: [String: GroceryCategory] = [:]
        for pair in file.pairs {
            result[pair.english] = pair.category
            result[pair.chinese] = pair.category
        }
        return result
    }()

    static let phraseEntries: [(term: String, category: GroceryCategory)] =
        exactCategories.map { (term: $0.key, category: $0.value) }.sorted { $0.term.count > $1.term.count }

    static let chineseToEnglish: [String: String] = {
        var result: [String: String] = [:]
        for pair in file.pairs { result[pair.chinese] = pair.english }
        for (chinese, english) in file.chineseAliases { result[chinese] = english }
        return result
    }()
}

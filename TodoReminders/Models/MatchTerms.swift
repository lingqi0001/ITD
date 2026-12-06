import Foundation

/// Chinese (and mixed) words used to match user input and course/countdown names.
/// The data lives in `MatchTerms.json` (same folder, copied into the app bundle).
/// Add or change words there; no code change is needed.
private struct MatchTermsFile: Decodable {
    struct SubjectEntry: Decodable {
        let keywords: [String]
        let exact: [String]
    }

    struct SuffixRule: Decodable {
        let category: String
        let suffixes: [String]
    }

    let subjects: [String: SubjectEntry]
    let groceryChineseSuffixes: [SuffixRule]
    let groceryFrozenCJK: [String]
    let groceryCannedCJK: [String]
    let groceryStripCJK: [String]
    let holidayWordsCJK: [String]
    let seasonLabelAliases: [String: String]
    let termSeasonWords: [String]
    let termSuffix: String
    let groceryQuantityNumerals: String
    let groceryQuantityWords: [String]
    let groceryQuantityChars: String
}

enum MatchTerms {
    private static let file: MatchTermsFile = {
        guard let url = Bundle.main.url(forResource: "MatchTerms", withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            assertionFailure("MatchTerms.json is missing from the app bundle")
            return MatchTermsFile(subjects: [:], groceryChineseSuffixes: [], groceryFrozenCJK: [], groceryCannedCJK: [],
                                  groceryStripCJK: [], holidayWordsCJK: [], seasonLabelAliases: [:],
                                  termSeasonWords: [], termSuffix: "", groceryQuantityNumerals: "", groceryQuantityWords: [], groceryQuantityChars: "")
        }
        do {
            return try JSONDecoder().decode(MatchTermsFile.self, from: data)
        } catch {
            assertionFailure("MatchTerms.json failed to decode: \(error)")
            return MatchTermsFile(subjects: [:], groceryChineseSuffixes: [], groceryFrozenCJK: [], groceryCannedCJK: [],
                                  groceryStripCJK: [], holidayWordsCJK: [], seasonLabelAliases: [:],
                                  termSeasonWords: [], termSuffix: "", groceryQuantityNumerals: "", groceryQuantityWords: [], groceryQuantityChars: "")
        }
    }()

    static func subjectKeywords(_ id: String) -> [String] { file.subjects[id]?.keywords ?? [] }
    static func subjectExact(_ id: String) -> [String] { file.subjects[id]?.exact ?? [] }

    static var groceryChineseSuffixRules: [(GroceryCategory, [String])] {
        file.groceryChineseSuffixes.compactMap { rule in
            GroceryCategory(rawValue: rule.category).map { ($0, rule.suffixes) }
        }
    }

    static var groceryFrozenCJK: [String] { file.groceryFrozenCJK }
    static var groceryCannedCJK: [String] { file.groceryCannedCJK }
    static var groceryStripCJK: [String] { file.groceryStripCJK }
    static var holidayWordsCJK: [String] { file.holidayWordsCJK }
    static var seasonLabelAliases: [String: String] { file.seasonLabelAliases }
    static var termSeasonWords: [String] { file.termSeasonWords }
    static var termSuffix: String { file.termSuffix }
    static var groceryQuantityNumerals: String { file.groceryQuantityNumerals }
    static var groceryQuantityWords: [String] { file.groceryQuantityWords }
    static var groceryQuantityChars: String { file.groceryQuantityChars }
}

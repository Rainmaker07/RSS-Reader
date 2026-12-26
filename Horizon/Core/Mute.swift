import Foundation

/// Words and phrases the reader doesn't want to see stories about.
struct Mute: Sendable {
    static let settingKey = "mutedWords"
    static var saved: [String] {
        get { UserDefaults.standard.stringArray(forKey: settingKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: settingKey) }
    }

    private let expression: NSRegularExpression?

    init(_ words: [String]) {
        let patterns = words.map(Self.fold).filter { !$0.isEmpty }.map(NSRegularExpression.escapedPattern)
        // Whole words, so "war" doesn't hide "warm".
        expression = patterns.isEmpty ? nil : try? NSRegularExpression(
            pattern: #"(?<![\p{L}\p{N}])(?:"# + patterns.joined(separator: "|") + #")(?![\p{L}\p{N}])"#)
    }

    /// Looks at the headline and the opening lines. A passing mention further down doesn't count.
    func hides(title: String, text: String) -> Bool {
        guard let expression else { return false }
        let opening = Self.fold(title + "\n" + text.prefix(400))
        return expression.firstMatch(in: opening, range: NSRange(opening.startIndex..., in: opening)) != nil
    }

    private static func fold(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

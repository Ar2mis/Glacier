import Foundation

enum CaptionText {
    // Bound long, unspaced input without cutting ordinary captions down to a few words.
    static func tail(_ text: String, words: Int = 22, graphemes: Int = 160) -> String {
        guard words > 0, graphemes > 0 else { return "" }
        let wordTail = text.split(whereSeparator: { $0.isWhitespace }).suffix(words).joined(separator: " ")
        return String(wordTail.suffix(graphemes))
    }
}

import Foundation

enum CaptionText {
    // Keep the most recent words readable without growing the overlay indefinitely.
    // Apply a grapheme cap after the word count to bound single-token and unspaced input.
    static func tail(_ text: String, words: Int = 22, graphemes: Int = 44) -> String {
        // First, get the last <words> whitespace-separated tokens (for ordinary input)
        let wordTail = text.split(whereSeparator: { $0.isWhitespace }).suffix(words).joined(separator: " ")
        // Then, if the fully concatenated result is still a single word (no spaces) and may be flawed input, bound by grapheme cluster
        if wordTail.split(whereSeparator: { $0.isWhitespace }).count == 1 && wordTail.count > graphemes {
            // Use Swift String's grapheme cluster boundaries
            let clusters = Array(wordTail)
            return String(clusters.suffix(graphemes))
        }
        // Otherwise, for typical multi-word input, bound again after joining for long single-token tails (e.g. CJK/emoji/corrupt)
        let clusters = Array(wordTail)
        if clusters.count > graphemes {
            return String(clusters.suffix(graphemes))
        }
        return wordTail
    }
}

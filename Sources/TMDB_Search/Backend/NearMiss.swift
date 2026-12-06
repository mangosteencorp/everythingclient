import Foundation

/// Whether a title is what someone meant despite a typo: "Infernal Affairs" for a typed
/// "Internal Affairs".
///
/// TMDB's API search only returns titles containing every word as typed, unlike tmdb.org's own
/// search box, which forgives typos. This is the forgiving half: every typed word has to match
/// some word of the title within 0, 1 or 2 edits depending on its length — the same allowance as
/// Elasticsearch's `AUTO` fuzziness — ignoring case and accents.
enum NearMiss {
    static func matches(_ title: String, query: String) -> Bool {
        let titleWords = words(in: title)
        return words(in: query).allSatisfy { word in
            titleWords.contains { editDistance(word, $0) <= allowedEdits(for: word) }
        }
    }

    /// Short words have to be exact, or "up" would match "us".
    static func allowedEdits(for word: String) -> Int {
        word.count < 3 ? 0 : word.count < 6 ? 1 : 2
    }

    static func words(in text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }

    /// Levenshtein distance: the fewest single-character inserts, deletes or substitutions that
    /// turn one word into the other.
    static func editDistance(_ lhs: String, _ rhs: String) -> Int {
        let lhs = Array(lhs), rhs = Array(rhs)
        var previous = Array(0 ... rhs.count)
        for (row, left) in lhs.enumerated() {
            var current = [row + 1]
            for (column, right) in rhs.enumerated() {
                current.append(min(
                    previous[column + 1] + 1, // delete
                    current[column] + 1, // insert
                    previous[column] + (left == right ? 0 : 1) // substitute
                ))
            }
            previous = current
        }
        return previous[rhs.count]
    }
}

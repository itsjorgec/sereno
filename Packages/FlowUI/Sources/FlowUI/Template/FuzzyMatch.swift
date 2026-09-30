// FuzzyMatch — subsequence scoring for the reference autocomplete (DESIGN §8 "fuzzy filter"; mockup 02
// `score`/`markup`). UIKit-free.

/// Case-insensitive subsequence matching: prefix and consecutive matches rank higher, shorter labels win ties.
public enum FuzzyMatch {
    /// The score of `query` against `label`, or `nil` when `query` is not a subsequence. An empty query
    /// scores 0.
    public static func score(_ query: String, _ label: String) -> Double? {
        guard !query.isEmpty else { return 0 }
        let target = Array(label.lowercased())
        var searchFrom = 0
        var score = 0.0
        var streak = 0
        for character in query.lowercased() {
            guard let found = target[searchFrom...].firstIndex(of: character) else { return nil }
            if found == searchFrom {
                score += 10 + Double(streak) * 5
                streak += 1
            } else {
                score += 1
                streak = 0
            }
            if found == 0 {
                score += 20
            }
            searchFrom = found + 1
        }
        return score - Double(target.count) * 0.1
    }

    /// The character offsets in `label` that `query` matches (for bolding), empty when it does not match.
    public static func matchedOffsets(_ query: String, _ label: String) -> [Int] {
        guard !query.isEmpty else { return [] }
        let target = Array(label.lowercased())
        var offsets: [Int] = []
        var searchFrom = 0
        for character in query.lowercased() {
            guard let found = target[searchFrom...].firstIndex(of: character) else { return [] }
            offsets.append(found)
            searchFrom = found + 1
        }
        return offsets
    }

    /// `items` that match `query`, best first; equal scores keep their original order.
    public static func rank<Item>(_ items: [Item], by query: String, label: (Item) -> String) -> [Item] {
        guard !query.isEmpty else { return items }
        return items.enumerated()
            .compactMap { offset, item in score(query, label(item)).map { (offset, item, $0) } }
            .sorted { $0.2 != $1.2 ? $0.2 > $1.2 : $0.0 < $1.0 }
            .map(\.1)
    }
}

/// How well a Result's text matches a query, best first. Scattered (fzf-style) matches don't count.
enum MatchTier: Int, Comparable {
    case exact
    case prefix
    /// The query starts at a word of the text, or is the start of the words' initials ("vsc" for
    /// Visual Studio Code).
    case wordStart
    case substring

    static func < (lhs: MatchTier, rhs: MatchTier) -> Bool { lhs.rawValue < rhs.rawValue }

    /// The tier at which `query` matches `text`, or nil if it doesn't.
    init?(query: String, text: String) {
        let text = Array(text.lowercased())
        let query = Array(query.lowercased())
        guard !query.isEmpty, query.count <= text.count else { return nil }
        if text == query { self = .exact; return }
        func isWordStart(_ i: Int) -> Bool {
            let isWordCharacter = { (c: Character) in c.isLetter || c.isNumber }
            return isWordCharacter(text[i]) && (i == 0 || !isWordCharacter(text[i - 1]))
        }
        var best: MatchTier?
        for start in 0...(text.count - query.count) where text[start..<start + query.count].elementsEqual(query) {
            if start == 0 { self = .prefix; return }
            best = min(best ?? .substring, isWordStart(start) ? .wordStart : .substring)
        }
        let initials = text.indices.filter(isWordStart).map { text[$0] }
        if initials.starts(with: query) { best = .wordStart }
        guard let best else { return nil }
        self = best
    }
}

/// How well `result` matches `query`, lower is better, or nil if it doesn't. A hit on an extra match
/// field counts one tier below the same hit on the title.
private func score(_ result: Result, for query: String) -> Int? {
    let title = MatchTier(query: query, text: result.title).map(\.rawValue)
    let extras = result.extraMatchFields.compactMap { MatchTier(query: query, text: $0).map { $0.rawValue + 1 } }
    return ([title].compactMap { $0 } + extras).min()
}

/// Orders the Results that match `query`, dropping the rest: by tier, then shorter title, then alphabetically.
func rank(_ results: [LauncherResult], for query: String) -> [LauncherResult] {
    results
        .compactMap { result in score(result.result, for: query).map { (result: result, score: $0) } }
        .sorted { a, b in
            let (x, y) = (a.result.result.title, b.result.result.title)
            if a.score != b.score { return a.score < b.score }
            if x.count != y.count { return x.count < y.count }
            if x.lowercased() != y.lowercased() { return x.lowercased() < y.lowercased() }
            return x < y
        }
        .map(\.result)
}

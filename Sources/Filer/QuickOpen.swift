import Foundation

/// ⌘P: every file and folder name under a folder, fuzzy-matched and
/// scored the way VS Code's Quick Open scores, newest first.
nonisolated enum QuickOpen {
    static let limit = 100_000
    private static let slash = UInt16(UInt8(ascii: "/"))
    private static let backslash = UInt16(UInt8(ascii: "\\"))
    private static let separators = Set("_-. '\":".utf16)

    /// A path under the root: as on disk, and as NFC UTF-16 for matching
    /// (typed text is NFC; names on disk may be decomposed).
    struct Item: Sendable {
        let path: String
        let key: [UInt16]
        /// When it was last modified or added to its folder, whichever is
        /// later.
        let date: Date

        init(_ path: String, date: Date = .distantPast) {
            self.path = path
            self.date = date
            key = Array(path.precomposedStringWithCanonicalMapping.utf16)
        }

        /// Where the name starts in `key`.
        var nameStart: Int { (key.lastIndex(of: slash) ?? -1) + 1 }
        var name: String {
            String(decoding: key[nameStart...], as: UTF16.self)
        }
    }

    /// A match: `marks` are the matched UTF-16 offsets in the item's name.
    struct Hit: Sendable {
        let item: Item
        let marks: [Int]
    }

    /// Everything under `root`, hidden files and package contents left
    /// out.
    // shortcut: rescans on every ⌘P and stops at 100k items; cache per
    // folder if big trees feel slow.
    @concurrent static func scan(_ root: URL) async -> [Item] {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey,
                                         .addedToDirectoryDateKey]
        let en = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants])
        var out: [Item] = []
        while out.count < limit, !Task.isCancelled,
              let en, let url = en.nextObject() as? URL
        {
            let v = try? url.resourceValues(forKeys: keys)
            // The last `level` components: immune to /tmp vs /private/tmp.
            out.append(Item(
                url.pathComponents.suffix(en.level).joined(separator: "/"),
                date: max(v?.contentModificationDate ?? .distantPast,
                          v?.addedToDirectoryDate ?? .distantPast)))
        }
        return out
    }

    /// The best 50 items for `query`. Every space-separated piece must
    /// match. A piece matching the name beats one matching only the
    /// path, and a name that starts with it beats both; a piece with "/"
    /// matches the path. Within each of those the newest comes first,
    /// then the better score, then the shorter path. An empty query gives
    /// the 10 newest items.
    @concurrent static func search(_ query: String, in items: [Item]) async
        -> [Hit]
    {
        let pieces = query.precomposedStringWithCanonicalMapping
            .split(separator: " ").map { Array($0.utf16) }
        guard !pieces.isEmpty else {
            return items.sorted {
                $0.date != $1.date ? $0.date > $1.date : $0.path < $1.path
            }.prefix(10).map { Hit(item: $0, marks: []) }
        }
        var scored: [(score: Int, hit: Hit)] = []
        for item in items {
            if Task.isCancelled { return [] }
            if let r = rank(pieces, item) { scored.append(r) }
        }
        scored.sort { a, b in
            // The bits above 16 say which kind of match it is (see `rank`).
            let (i, j) = (a.score >> 16, b.score >> 16)
            if i != j { return i > j }
            let (d, e) = (a.hit.item.date, b.hit.item.date)
            if d != e { return d > e }
            if a.score != b.score { return a.score > b.score }
            let x = a.hit.item.key, y = b.hit.item.key
            return x.count != y.count ? x.count < y.count
                : a.hit.item.path < b.hit.item.path
        }
        return scored.prefix(50).map(\.hit)
    }

    static func rank(_ pieces: [[UInt16]], _ item: Item)
        -> (score: Int, hit: Hit)?
    {
        let start = item.nameStart
        let name = Array(item.key[start...])
        var total = 0
        var marks: [Int] = []
        for q in pieces {
            if !q.contains(slash), let (s, m) = score(q, name) {
                let prefix = zip(q, name).allSatisfy { fold($0) == fold($1) }
                total += (prefix ? 1 << 17 : 1 << 16) + s
                marks += m
            } else if let (s, _) = score(q, item.key) {
                total += s
            } else {
                return nil
            }
        }
        return (total, Hit(item: item, marks: marks))
    }

    static func fold(_ c: UInt16) -> UInt16 { (65...90).contains(c) ? c + 32 : c }

    /// VS Code's fuzzy score of `query` in `target`: nil unless every
    /// query character appears in order, else the score of the best
    /// alignment and the target offsets it matched.
    static func score(_ query: [UInt16], _ target: [UInt16])
        -> (Int, [Int])?
    {
        let n = query.count, m = target.count
        guard n > 0, n <= m else { return nil }
        var k = 0
        for c in target where k < n && fold(c) == fold(query[k]) { k += 1 }
        guard k == n else { return nil }
        // scores: best score for query[...i] in target[...j];
        // runs: length of the consecutive match ending at (i, j), or 0.
        var scores = [Int](repeating: 0, count: n * m)
        var runs = [Int](repeating: 0, count: n * m)
        for i in 0..<n {
            for j in 0..<m {
                let cur = i * m + j
                let left = j > 0 ? scores[cur - 1] : 0
                let diag = i > 0 && j > 0 ? scores[cur - m - 1] : 0
                let run = i > 0 && j > 0 ? runs[cur - m - 1] : 0
                let s = i > 0 && diag == 0 ? 0
                    : charScore(query[i], target, j, run)
                if s > 0 && diag + s >= left {
                    runs[cur] = run + 1
                    scores[cur] = diag + s
                } else {
                    scores[cur] = left
                }
            }
        }
        var marks: [Int] = []
        var i = n - 1, j = m - 1
        while i >= 0, j >= 0 {
            if runs[i * m + j] > 0 {
                marks.append(j)
                i -= 1
            }
            j -= 1
        }
        guard marks.count == n else { return nil }
        return (scores[n * m - 1], marks.reversed())
    }

    /// One matched character: +1, +1 for the same case, a bonus for
    /// following the previous match, and more at the start, after a
    /// separator, or at a camelCase hump.
    private static func charScore(_ q: UInt16, _ t: [UInt16], _ j: Int,
                                  _ run: Int) -> Int
    {
        let c = t[j]
        guard fold(q) == fold(c) else { return 0 }
        var s = 1
        if run > 0 { s += min(run, 3) * 6 + max(0, run - 3) * 3 }
        if q == c { s += 1 }
        if j == 0 { return s + 8 }
        let before = t[j - 1]
        if before == slash || before == backslash {
            s += 5
        } else if separators.contains(before) {
            s += 4
        } else if run == 0, (65...90).contains(c) {
            s += 2
        }
        return s
    }
}

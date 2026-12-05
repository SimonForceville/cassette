// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

// Typo-tolerant matching for library search.
//
// A server's search matches whole words by their beginning, so "niki" finds nothing for "Nikki",
// and "star track" nothing for "Startrack". This matcher scores every word of the query against
// the words of a document and accepts, from best to worst:
//
//   1. the same word                                   "nikki"     ~ Nikki
//   2. the beginning of a word                         "nik"       ~ Nikki
//   3. words written apart or together                 "star track" ~ Startrack, "acdc" ~ AC/DC
//   4. a word inside another                           "track"     ~ Startrack
//   5. a misspelling: one edit from 4 letters on, two from 8 on, first letter right
//                                                      "niki"      ~ Nikki
//      Short words are held to stricter rules, because short words are all one edit apart:
//      under 6 letters the whole word has to match (no misspelt beginnings), and a 4-letter
//      word may gain, lose or swap a letter but not change one ("star" is not "stay").
//
// Every word of the query has to match somewhere in the document (filler words like "and" and
// "the" excepted), so adding a word narrows the results, as it does on the server.

/// Turns text into comparable words.
nonisolated enum FuzzyText {
    /// The words of `text`: lowercased, accents removed, split on anything that is not a letter or
    /// a digit. Apostrophes join ("don't" is "dont") and "$" reads as "s" ("A$AP" is "asap").
    static func words(_ text: String) -> [[UInt32]] {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        var words: [[UInt32]] = []
        var current: [UInt32] = []
        for scalar in folded.unicodeScalars {
            if scalar.properties.isAlphabetic || scalar.properties.numericType != nil {
                current.append(scalar.value)
            } else if scalar == "'" || scalar == "\u{2019}" || scalar == "\u{02BC}" || scalar == "`" {
                continue
            } else if scalar == "$" {
                current.append(0x73)
            } else if !current.isEmpty {
                words.append(current)
                current = []
            }
        }
        if !current.isEmpty { words.append(current) }
        return words
    }
}

/// How well one query word matches one document word. 0 is no match, 1 the same word.
nonisolated enum FuzzyWordMatch {
    typealias Letters = UnsafeBufferPointer<UInt32>

    static let joinPenalty: Float = 0.92

    /// Edits forgiven for a query word of `length` letters. Short words get none: one edit turns
    /// "the" into half the dictionary.
    static func allowedEdits(forLength length: Int) -> Int {
        if length < 4 { return 0 }
        if length < 8 { return 1 }
        return 2
    }

    /// Same word, beginning of the word, or a misspelling of either.
    static func wordScore(_ query: [UInt32], _ word: [UInt32]) -> Float {
        var scratch: [Int] = []
        return query.withUnsafeBufferPointer { query in
            word.withUnsafeBufferPointer { wordScore(query, $0, scratch: &scratch) }
        }
    }

    /// - Parameter scratch: working memory, reused across calls so that scoring a query against a
    ///   whole vocabulary allocates once.
    static func wordScore(_ query: Letters, _ word: Letters, scratch: inout [Int]) -> Float {
        guard let first = query.first, first == word.first else { return 0 }
        if query.count <= word.count {
            var same = 1
            while same < query.count, query[same] == word[same] { same += 1 }
            if same == query.count {
                if query.count == word.count { return 1 }
                return 0.8 + 0.15 * Float(query.count) / Float(word.count)
            }
        }
        let allowed = allowedEdits(forLength: query.count)
        guard allowed > 0, let distance = editDistance(query, word, limit: allowed, scratch: &scratch) else { return 0 }
        if distance.whole <= allowed {
            guard distance.whole == 1 else { return 0.5 }
            // The commonest slip of all: "niki" for "nikki".
            if differByDoubledLetter(query, word) { return 0.78 }
            // Changing one letter of a four-letter word gives another word more often than a
            // typo: "star" is not "stay", "love" is not "live".
            if query.count == 4, word.count == 4, !differBySwap(query, word) { return 0 }
            return 0.7
        }
        // A misspelt beginning of a longer word. Short words are too alike for that: "star"
        // would be the start of "stalker" and "straight".
        guard query.count >= 6 else { return 0 }
        return distance.prefix == 1 ? 0.6 : 0.42
    }

    /// True when one word is the other with one letter doubled.
    private static func differByDoubledLetter(_ lhs: Letters, _ rhs: Letters) -> Bool {
        let (short, long) = lhs.count < rhs.count ? (lhs, rhs) : (rhs, lhs)
        guard long.count == short.count + 1 else { return false }
        var index = 0
        while index < short.count, short[index] == long[index] { index += 1 }
        guard index > 0, long[index] == long[index - 1] else { return false }
        while index < short.count {
            if short[index] != long[index + 1] { return false }
            index += 1
        }
        return true
    }

    /// True when the words are the same but for two neighbouring letters swapped.
    private static func differBySwap(_ lhs: Letters, _ rhs: Letters) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var index = 0
        while index < lhs.count, lhs[index] == rhs[index] { index += 1 }
        guard index + 1 < lhs.count, lhs[index] == rhs[index + 1], lhs[index + 1] == rhs[index] else { return false }
        index += 2
        while index < lhs.count {
            if lhs[index] != rhs[index] { return false }
            index += 1
        }
        return true
    }

    /// The fewest letters of a query word looked for inside other words. Two letters inside a word
    /// match nearly anything; scripts written without spaces are the exception, where a "word" is
    /// a whole phrase.
    static func minimumSubstringLength(for query: [UInt32]) -> Int {
        (query.first ?? 0) >= 0x2E80 ? 1 : 3
    }

    /// The query word found inside the document word, not at its start ("track" in "startrack").
    static func substringScore(_ query: Letters, _ word: Letters) -> Float {
        guard query.count < word.count, let first = query.first else { return 0 }
        let last = word.count - query.count
        var start = 1
        while start <= last {
            if word[start] == first {
                var offset = 1
                while offset < query.count, word[start + offset] == query[offset] { offset += 1 }
                if offset == query.count {
                    return 0.5 + 0.1 * Float(query.count) / Float(word.count)
                }
            }
            start += 1
        }
        return 0
    }

    static func editDistance(_ query: [UInt32], _ word: [UInt32], limit: Int) -> (prefix: Int, whole: Int)? {
        var scratch: [Int] = []
        return query.withUnsafeBufferPointer { query in
            word.withUnsafeBufferPointer { editDistance(query, $0, limit: limit, scratch: &scratch) }
        }
    }

    /// Edit distance (insert, delete, replace, swap of neighbours) from `query` to all of `word`
    /// and to the closest beginning of `word`, or nil when both exceed `limit`.
    static func editDistance(
        _ query: Letters, _ word: Letters, limit: Int, scratch: inout [Int]
    ) -> (prefix: Int, whole: Int)? {
        let columns = query.count
        guard columns > 0, columns <= 48 else { return nil }
        // A beginning longer than the query plus the limit is already too far.
        let rows = min(word.count, columns + limit)
        let width = columns + 1
        if scratch.count < (rows + 1) * width {
            scratch = [Int](repeating: 0, count: (rows + 1) * width)
        }
        return scratch.withUnsafeMutableBufferPointer { table in
            for column in 0...columns { table[column] = column }
            var bestPrefix = Int.max
            var whole = Int.max
            var row = 1
            while row <= rows {
                table[row * width] = row
                var rowMinimum = row
                for column in 1...columns {
                    let cost = word[row - 1] == query[column - 1] ? 0 : 1
                    var value = min(
                        table[(row - 1) * width + column] + 1,
                        table[row * width + column - 1] + 1,
                        table[(row - 1) * width + column - 1] + cost
                    )
                    if row > 1, column > 1,
                       word[row - 1] == query[column - 2], word[row - 2] == query[column - 1] {
                        value = min(value, table[(row - 2) * width + column - 2] + 1)
                    }
                    table[row * width + column] = value
                    rowMinimum = min(rowMinimum, value)
                }
                let atEnd = table[row * width + columns]
                bestPrefix = min(bestPrefix, atEnd)
                if row == word.count { whole = atEnd }
                // Not exact for swaps, which reach two rows back, so one row of slack.
                if rowMinimum > limit + 1 { break }
                row += 1
            }
            guard bestPrefix <= limit || whole <= limit else { return nil }
            return (bestPrefix, whole)
        }
    }
}

/// A search string, split into words once.
nonisolated struct FuzzyQuery: Sendable {
    /// Words that may go unmatched: people type "simon and garfunkel" for "Simon & Garfunkel".
    private static let fillers: Set<String> = ["and", "the", "feat", "ft", "featuring", "vs"]
    private static let maxWords = 8

    let words: [[UInt32]]
    /// Parallel to `words`: false for a filler word.
    let isRequired: [Bool]
    /// Neighbouring words written together, for "star track" against "Startrack". One fewer than `words`.
    let pairs: [[UInt32]]

    init(_ text: String) {
        let words = Array(FuzzyText.words(text).prefix(Self.maxWords))
        self.words = words
        let fillers = words.map { word in
            Self.fillers.contains(String(String.UnicodeScalarView(word.compactMap(Unicode.Scalar.init))))
        }
        // A query of nothing but fillers ("The The") is searched as written.
        let allFillers = !fillers.contains(false)
        self.isRequired = fillers.map { allFillers || !$0 }
        self.pairs = words.count < 2 ? [] : (0..<(words.count - 1)).map { words[$0] + words[$0 + 1] }
    }

    var isEmpty: Bool { words.isEmpty }
}

/// Documents made of weighted text fields, searchable with a ``FuzzyQuery``.
///
/// Built once per library. Every distinct word is stored once and knows which texts it occurs in,
/// so a search scores the query against the vocabulary and then only visits the documents that
/// contain a matching word — never the whole library.
nonisolated struct FuzzyIndex: Sendable {
    struct Hit: Sendable {
        let document: Int
        let score: Float
    }

    /// Lists of numbers, one list per key, in two flat arrays.
    private struct Lists: Sendable {
        private var starts: [Int32] = [0]
        private var values: [Int32] = []

        init(_ lists: [[Int32]]) {
            starts.reserveCapacity(lists.count + 1)
            for list in lists {
                values.append(contentsOf: list)
                starts.append(Int32(values.count))
            }
        }

        subscript(key: Int) -> ArraySlice<Int32> {
            values[Int(starts[key])..<Int(starts[key + 1])]
        }
    }

    // Vocabulary: every distinct word, and every two or three neighbouring words written together
    // (for "acdc" against "AC/DC").
    private let letters: [UInt32]
    private let termStarts: [Int32]
    /// False for a term that only ever occurs as a join.
    private let termIsWord: [Bool]
    private let termsByFirstLetter: [UInt32: [Int32]]
    /// Per term: the field texts holding it as a word, and as a join.
    private let fieldsWithWord: Lists
    private let fieldsWithJoin: Lists

    // Field texts: each distinct text once, however many documents carry it.
    private let fieldLetterCounts: [Int32]
    private let documentsWithField: Lists

    // Documents: their fields in order, the name first, and the weight of each.
    private let documentFields: Lists
    private let documentWeights: [Float]
    private let documentWeightStarts: [Int32]

    var count: Int { documentWeightStarts.count - 1 }

    /// - Parameter documents: per document, its fields in order of importance — the name first.
    ///   A nil or empty text is skipped.
    init(documents source: [[(text: String?, weight: Float)]]) {
        var letters: [UInt32] = []
        var termStarts: [Int32] = [0]
        var termIsWord: [Bool] = []
        var termsByFirstLetter: [UInt32: [Int32]] = [:]
        var termIds: [[UInt32]: Int32] = [:]
        var wordFields: [[Int32]] = []
        var joinFields: [[Int32]] = []

        func termId(_ term: [UInt32]) -> Int {
            if let id = termIds[term] { return Int(id) }
            let id = Int32(termIsWord.count)
            termIds[term] = id
            letters.append(contentsOf: term)
            termStarts.append(Int32(letters.count))
            termIsWord.append(false)
            termsByFirstLetter[term[0], default: []].append(id)
            wordFields.append([])
            joinFields.append([])
            return Int(id)
        }

        var fieldIds: [String: Int32] = [:]
        var fieldLetterCounts: [Int32] = []
        var fieldDocuments: [[Int32]] = []

        func fieldId(_ text: String) -> Int32 {
            if let id = fieldIds[text] { return id }
            let id = Int32(fieldLetterCounts.count)
            fieldIds[text] = id
            let words = FuzzyText.words(text)
            fieldLetterCounts.append(Int32(words.reduce(0) { $0 + $1.count }))
            fieldDocuments.append([])
            for word in words {
                let term = termId(word)
                termIsWord[term] = true
                if wordFields[term].last != id { wordFields[term].append(id) }
            }
            for start in words.indices.dropLast() {
                let two = termId(words[start] + words[start + 1])
                if joinFields[two].last != id { joinFields[two].append(id) }
                guard start + 2 < words.count else { continue }
                let three = termId(words[start] + words[start + 1] + words[start + 2])
                if joinFields[three].last != id { joinFields[three].append(id) }
            }
            return id
        }

        var fieldsPerDocument: [[Int32]] = []
        fieldsPerDocument.reserveCapacity(source.count)
        var documentWeights: [Float] = []
        var documentWeightStarts: [Int32] = [0]
        for (document, entries) in source.enumerated() {
            var ids: [Int32] = []
            for entry in entries {
                guard let text = entry.text, !text.isEmpty else { continue }
                let id = fieldId(text)
                // A text with no letter in it ("???") can never match and must not pose as the name.
                guard fieldLetterCounts[Int(id)] > 0 else { continue }
                ids.append(id)
                documentWeights.append(entry.weight)
                if fieldDocuments[Int(id)].last != Int32(document) { fieldDocuments[Int(id)].append(Int32(document)) }
            }
            fieldsPerDocument.append(ids)
            documentWeightStarts.append(Int32(documentWeights.count))
        }

        self.letters = letters
        self.termStarts = termStarts
        self.termIsWord = termIsWord
        self.termsByFirstLetter = termsByFirstLetter
        self.fieldsWithWord = Lists(wordFields)
        self.fieldsWithJoin = Lists(joinFields)
        self.fieldLetterCounts = fieldLetterCounts
        self.documentsWithField = Lists(fieldDocuments)
        self.documentFields = Lists(fieldsPerDocument)
        self.documentWeights = documentWeights
        self.documentWeightStarts = documentWeightStarts
    }

    /// Every document all of the query's required words match, unordered. A score is the average
    /// of the per-word matches (each weighted by the field it was found in), plus up to 0.1 for
    /// how much of the document's name the query accounts for.
    func search(_ query: FuzzyQuery) -> [Hit] {
        let wordCount = query.words.count
        guard wordCount > 0, count > 0 else { return [] }

        // 1. Query words against the vocabulary, then onto the field texts holding each match.
        // fieldScores[field * wordCount + word] is how well that text answers that query word.
        var fieldScores = [Float](repeating: 0, count: fieldLetterCounts.count * wordCount)
        var touched = [[Int32]](repeating: [], count: wordCount)
        var scratch: [Int] = []

        func raise(_ field: Int32, _ word: Int, to score: Float) {
            let slot = Int(field) * wordCount + word
            if fieldScores[slot] == 0 { touched[word].append(field) }
            if score > fieldScores[slot] { fieldScores[slot] = score }
        }

        letters.withUnsafeBufferPointer { letters in
            func term(_ id: Int) -> FuzzyWordMatch.Letters {
                FuzzyWordMatch.Letters(rebasing: letters[Int(termStarts[id])..<Int(termStarts[id + 1])])
            }

            for (word, text) in query.words.enumerated() {
                let searchesInside = text.count >= FuzzyWordMatch.minimumSubstringLength(for: text)
                text.withUnsafeBufferPointer { text in
                    for id in termsByFirstLetter[text[0]] ?? [] {
                        let score = FuzzyWordMatch.wordScore(text, term(Int(id)), scratch: &scratch)
                        guard score > 0 else { continue }
                        for field in fieldsWithWord[Int(id)] { raise(field, word, to: score) }
                        // A short word misspelt is not also read across a word break: "star"
                        // would match the "sta" of "S.T.A.Y.".
                        guard score >= 0.8 || text.count >= 6 else { continue }
                        for field in fieldsWithJoin[Int(id)] {
                            raise(field, word, to: score * FuzzyWordMatch.joinPenalty)
                        }
                    }
                    guard searchesInside else { return }
                    for id in 0..<termIsWord.count where termIsWord[id] {
                        let score = FuzzyWordMatch.substringScore(text, term(id))
                        guard score > 0 else { continue }
                        for field in fieldsWithWord[id] { raise(field, word, to: score) }
                    }
                }
            }
            // Two query words written together count for both.
            for (first, text) in query.pairs.enumerated() {
                text.withUnsafeBufferPointer { text in
                    for id in termsByFirstLetter[text[0]] ?? [] where termIsWord[Int(id)] {
                        let score = FuzzyWordMatch.wordScore(text, term(Int(id)), scratch: &scratch)
                            * FuzzyWordMatch.joinPenalty
                        guard score > 0 else { continue }
                        for field in fieldsWithWord[Int(id)] {
                            raise(field, first, to: score)
                            raise(field, first + 1, to: score)
                        }
                    }
                }
            }
        }

        // 2. Only documents holding a match for the rarest required word can qualify.
        guard let anchor = query.words.indices.filter({ query.isRequired[$0] })
            .min(by: { touched[$0].count < touched[$1].count }) else { return [] }
        let requiredCount = query.isRequired.count(where: { $0 })
        var seen = [Bool](repeating: false, count: count)
        var hits: [Hit] = []
        for field in touched[anchor] {
            for document in documentsWithField[Int(field)] where !seen[Int(document)] {
                seen[Int(document)] = true
                if let score = score(Int(document), query: query, fieldScores: fieldScores, requiredCount: requiredCount) {
                    hits.append(Hit(document: Int(document), score: score))
                }
            }
        }
        return hits
    }

    private func score(_ document: Int, query: FuzzyQuery, fieldScores: [Float], requiredCount: Int) -> Float? {
        let wordCount = query.words.count
        let fields = documentFields[document]
        guard let name = fields.first else { return nil }
        let weightStart = Int(documentWeightStarts[document])
        var total: Float = 0
        var matched = 0
        var matchedRequired = 0
        var nameLetters = 0
        for word in 0..<wordCount {
            var best: Float = 0
            for (offset, field) in fields.enumerated() {
                best = max(best, documentWeights[weightStart + offset] * fieldScores[Int(field) * wordCount + word])
            }
            guard best > 0 else {
                if query.isRequired[word] { return nil }
                continue
            }
            total += best
            matched += 1
            if query.isRequired[word] { matchedRequired += 1 }
            if fieldScores[Int(name) * wordCount + word] > 0 { nameLetters += query.words[word].count }
        }
        guard matchedRequired == requiredCount, matched > 0 else { return nil }
        var score = total / Float(matched)
        let nameLength = Int(fieldLetterCounts[Int(name)])
        if nameLetters > 0, nameLength > 0 {
            score += 0.1 * min(1, Float(nameLetters) / Float(nameLength))
        }
        return score
    }
}

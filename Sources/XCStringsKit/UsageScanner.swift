import Foundation

enum GeneratedSymbolKind: String, Equatable {
    case property = "var"
    case function = "func"
}

struct GeneratedSymbolDefinition: Equatable {
    let key: String
    let symbol: String
    let kind: GeneratedSymbolKind
    let filePath: String
}

struct KeyUsageReport: Equatable {
    let key: String
    let symbol: String
    let symbolKind: GeneratedSymbolKind?
    let generatedSymbolDefinitions: [String]
    let symbolUsages: [String]
    let rawKeyUsages: [String]

    init(
        key: String,
        symbol: String,
        symbolKind: GeneratedSymbolKind? = nil,
        generatedSymbolDefinitions: [String],
        symbolUsages: [String],
        rawKeyUsages: [String]
    ) {
        self.key = key
        self.symbol = symbol
        self.symbolKind = symbolKind
        self.generatedSymbolDefinitions = generatedSymbolDefinitions
        self.symbolUsages = symbolUsages
        self.rawKeyUsages = rawKeyUsages
    }

    var isUnusedCandidate: Bool {
        symbolUsages.isEmpty && rawKeyUsages.isEmpty
    }
}

struct CatalogUsageScanner {
    private struct SourceFile {
        let path: String
        let contents: String
    }

    private static let formatSpecifierRegex = try! NSRegularExpression(
        pattern: #"%(?:[0-9]+\$)?[-+#0]*(?:\*|[0-9]+)?(?:\.(?:\*|[0-9]+))?(?:hh|h|ll|l|q|L|z|t|j)?[@dDiIuUxXoOfeEgGcCsSpPaAF%]"#
    )

    private static let declarationHeaderRegex = try! NSRegularExpression(
        pattern: #"\bstatic\s+(var|func)\s+(?:`([^`]+)`|([\p{L}_][\p{L}\p{N}_]*))"#
    )

    private let sourceFiles: [SourceFile]
    private let generatedSymbolFiles: [SourceFile]
    private let generatedDefinitionsByKey: [String: [GeneratedSymbolDefinition]]

    init(sourceRoot: URL, buildRoot: URL?, tableName: String? = nil) {
        self.sourceFiles = Self.loadFiles(
            under: sourceRoot,
            allowedExtensions: ["swift", "m", "mm", "h", "hpp"],
            fileNamePrefix: nil,
            excludingFileNamePrefix: "GeneratedStringSymbols_"
        )

        if let buildRoot {
            let exactFileName = tableName.flatMap { name in
                name.isEmpty ? nil : "GeneratedStringSymbols_\(name).swift"
            }
            self.generatedSymbolFiles = Self.loadFiles(
                under: buildRoot,
                allowedExtensions: ["swift"],
                fileNamePrefix: "GeneratedStringSymbols_",
                exactFileName: exactFileName
            )
        } else {
            self.generatedSymbolFiles = []
        }

        var definitionsByKey: [String: [GeneratedSymbolDefinition]] = [:]
        for file in self.generatedSymbolFiles {
            for definition in Self.parseGeneratedSymbols(from: file) {
                definitionsByKey[definition.key, default: []].append(definition)
            }
        }
        self.generatedDefinitionsByKey = definitionsByKey
    }

    func report(for key: String) -> KeyUsageReport {
        let matchedDefinitions = generatedDefinitionsByKey[key] ?? []
        let primarySymbol: String
        let primaryKind: GeneratedSymbolKind?
        let generatedDefinitionPaths: [String]
        let symbolRegexes: [NSRegularExpression]

        if !matchedDefinitions.isEmpty {
            primarySymbol = matchedDefinitions[0].symbol
            primaryKind = matchedDefinitions[0].kind
            generatedDefinitionPaths = Array(Set(matchedDefinitions.map(\.filePath))).sorted()

            var seenPairs = Set<String>()
            var regexes: [NSRegularExpression] = []
            for definition in matchedDefinitions {
                let pairKey = "\(definition.kind.rawValue):\(definition.symbol)"
                guard seenPairs.insert(pairKey).inserted else {
                    continue
                }
                if let regex = Self.usageRegex(for: definition.symbol, kind: definition.kind) {
                    regexes.append(regex)
                }
            }
            symbolRegexes = regexes
        } else {
            let predicted = Self.predictedSymbol(for: key)
            primarySymbol = predicted ?? ""
            primaryKind = nil
            generatedDefinitionPaths = []
            if let predicted, let regex = Self.usageRegex(for: predicted, kind: nil) {
                symbolRegexes = [regex]
            } else {
                symbolRegexes = []
            }
        }

        let symbolUsages: [String]
        if symbolRegexes.isEmpty {
            symbolUsages = []
        } else {
            symbolUsages = sourceFiles.compactMap { file -> String? in
                guard symbolRegexes.contains(where: { Self.matches(regex: $0, in: file.contents) }) else {
                    return nil
                }
                return file.path
            }
        }

        let rawKeyUsages: [String]
        if key.isEmpty {
            rawKeyUsages = []
        } else {
            let escapedQuotedKey = Self.quotedSwiftStringLiteral(key)
            let literalQuotedKey = "\"\(key)\""
            rawKeyUsages = sourceFiles.compactMap { file -> String? in
                if file.contents.contains(escapedQuotedKey) {
                    return file.path
                }
                if literalQuotedKey != escapedQuotedKey && file.contents.contains(literalQuotedKey) {
                    return file.path
                }
                return nil
            }
        }

        return KeyUsageReport(
            key: key,
            symbol: primarySymbol,
            symbolKind: primaryKind,
            generatedSymbolDefinitions: generatedDefinitionPaths,
            symbolUsages: symbolUsages.sorted(),
            rawKeyUsages: rawKeyUsages.sorted()
        )
    }

    func unusedKeys(_ keys: [String]) -> [String] {
        keys.filter { report(for: $0).isUnusedCandidate }
    }

    static func predictedSymbol(for key: String) -> String? {
        let range = NSRange(key.startIndex..<key.endIndex, in: key)
        let stripped = formatSpecifierRegex.stringByReplacingMatches(
            in: key,
            options: [],
            range: range,
            withTemplate: " "
        )

        let rawSegments = stripped.split { !($0.isLetter || $0.isNumber) }
        var tokens: [String] = []

        for segment in rawSegments {
            tokens.append(contentsOf: splitCamelCase(String(segment)))
        }

        guard let first = tokens.first else {
            return nil
        }

        let tail = tokens.dropFirst().map { part -> String in
            guard let firstCharacter = part.first else { return "" }
            return firstCharacter.uppercased() + part.dropFirst().lowercased()
        }

        let candidate = ([first.lowercased()] + tail).joined()
        guard isValidSwiftSymbol(candidate) else {
            return nil
        }

        return candidate
    }

    static func keyToSymbol(_ key: String) -> String {
        predictedSymbol(for: key) ?? ""
    }

    static func isValidSwiftSymbol(_ symbol: String) -> Bool {
        guard let first = symbol.first, first.isLetter else {
            return false
        }

        return symbol.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    private static func splitCamelCase(_ segment: String) -> [String] {
        let chars = Array(segment)
        guard !chars.isEmpty else { return [] }

        var words: [String] = []
        var start = 0

        for index in 1..<chars.count {
            let current = chars[index]
            let previous = chars[index - 1]
            let nextIsLower = index + 1 < chars.count && chars[index + 1].isLowercase

            let isBoundary = current.isUppercase && (
                previous.isLowercase
                    || previous.isNumber
                    || (previous.isUppercase && nextIsLower)
            )

            if isBoundary {
                words.append(String(chars[start..<index]))
                start = index
            }
        }

        words.append(String(chars[start..<chars.count]))
        return words
    }

    private static func usageRegex(for symbol: String, kind: GeneratedSymbolKind?) -> NSRegularExpression? {
        guard !symbol.isEmpty else {
            return nil
        }

        let escaped = NSRegularExpression.escapedPattern(for: symbol)
        let pattern: String
        switch kind {
        case .function:
            pattern = #"(?:LocalizedStringResource(?:\.[\p{L}\p{N}_]+)*\.`?"#
                + escaped
                + #"`?(?![\p{L}\p{N}_])|\.`?"#
                + escaped
                + #"`?\s*\()"#
        case .property, nil:
            pattern = #"(?:\.|LocalizedStringResource\.)`?"#
                + escaped
                + #"`?(?![\p{L}\p{N}_])"#
        }

        return try? NSRegularExpression(pattern: pattern)
    }

    private static func parseGeneratedSymbols(from file: SourceFile) -> [GeneratedSymbolDefinition] {
        let contents = file.contents
        let ignoredRanges = commentAndStringRanges(in: contents)
        let fullRange = NSRange(contents.startIndex..<contents.endIndex, in: contents)
        let matches = declarationHeaderRegex.matches(in: contents, options: [], range: fullRange)
        var definitions: [GeneratedSymbolDefinition] = []

        for match in matches {
            guard let kindRange = Range(match.range(at: 1), in: contents),
                  let kind = GeneratedSymbolKind(rawValue: String(contents[kindRange])),
                  let matchRange = Range(match.range, in: contents)
            else {
                continue
            }

            if isIndex(matchRange.lowerBound, inside: ignoredRanges) {
                continue
            }

            let symbol: String
            if let backtickRange = Range(match.range(at: 2), in: contents) {
                symbol = String(contents[backtickRange])
            } else if let identRange = Range(match.range(at: 3), in: contents) {
                symbol = String(contents[identRange])
            } else {
                continue
            }

            var cursor = skipWhitespaceAndComments(in: contents, from: matchRange.upperBound)

            switch kind {
            case .property:
                guard cursor < contents.endIndex, contents[cursor] == ":" else {
                    continue
                }
                cursor = skipWhitespaceAndComments(in: contents, from: contents.index(after: cursor))
            case .function:
                if cursor < contents.endIndex, contents[cursor] == "<" {
                    guard let afterGenerics = matchBalancedDelimiter(in: contents, from: cursor, open: "<", close: ">") else {
                        continue
                    }
                    cursor = skipWhitespaceAndComments(in: contents, from: afterGenerics)
                }
                guard cursor < contents.endIndex, contents[cursor] == "(" else {
                    continue
                }
                guard let afterParams = matchBalancedDelimiter(in: contents, from: cursor, open: "(", close: ")") else {
                    continue
                }
                cursor = skipWhitespaceAndComments(in: contents, from: afterParams)
                guard contents[cursor...].hasPrefix("->") else {
                    continue
                }
                cursor = skipWhitespaceAndComments(in: contents, from: contents.index(cursor, offsetBy: 2))
            }

            if contents[cursor...].hasPrefix("Foundation.") {
                cursor = contents.index(cursor, offsetBy: "Foundation.".count)
            }
            guard contents[cursor...].hasPrefix("LocalizedStringResource") else {
                continue
            }
            cursor = contents.index(cursor, offsetBy: "LocalizedStringResource".count)
            cursor = skipWhitespaceAndComments(in: contents, from: cursor)

            if kind == .function, contents[cursor...].hasPrefix("where") {
                let afterWhere = contents.index(cursor, offsetBy: "where".count)
                if afterWhere < contents.endIndex, !contents[afterWhere].isLetter, !contents[afterWhere].isNumber, contents[afterWhere] != "_" {
                    cursor = skipToOpeningBrace(in: contents, from: afterWhere)
                }
            }

            guard cursor < contents.endIndex, contents[cursor] == "{" else {
                continue
            }
            guard let bodyEnd = matchBalancedDelimiter(in: contents, from: cursor, open: "{", close: "}") else {
                continue
            }

            let body = contents[cursor..<bodyEnd]
            if let key = extractLocalizedStringResourceKey(from: body, ignoring: ignoredRanges) {
                definitions.append(
                    GeneratedSymbolDefinition(
                        key: key,
                        symbol: symbol,
                        kind: kind,
                        filePath: file.path
                    )
                )
            }
        }

        return definitions
    }

    private static func extractLocalizedStringResourceKey(
        from body: Substring,
        ignoring ignoredRanges: [Range<String.Index>]
    ) -> String? {
        var searchStart = body.startIndex

        while let callRange = body.range(of: "LocalizedStringResource(", range: searchStart..<body.endIndex) {
            if isIndex(callRange.lowerBound, inside: ignoredRanges) {
                searchStart = callRange.upperBound
                continue
            }

            if callRange.lowerBound > body.startIndex {
                let previous = body[body.index(before: callRange.lowerBound)]
                if previous.isLetter || previous.isNumber || previous == "_" {
                    searchStart = callRange.upperBound
                    continue
                }
            }

            var cursor = skipWhitespaceAndComments(in: body, from: callRange.upperBound)

            for label in ["stringLiteral", "key"] {
                if body[cursor...].hasPrefix(label) {
                    let afterLabel = skipWhitespaceAndComments(
                        in: body,
                        from: body.index(cursor, offsetBy: label.count)
                    )
                    if afterLabel < body.endIndex, body[afterLabel] == ":" {
                        cursor = skipWhitespaceAndComments(in: body, from: body.index(after: afterLabel))
                        break
                    }
                }
            }

            if cursor < body.endIndex,
               (body[cursor] == "\"" || body[cursor] == "#"),
               let parsed = parseSwiftStringLiteral(in: body, from: cursor) {
                return parsed.value
            }

            searchStart = callRange.upperBound
        }

        return nil
    }

    private static func parseSwiftStringLiteral<S: StringProtocol>(
        in text: S,
        from start: S.Index
    ) -> (value: String, end: S.Index)? {
        guard let opening = parseStringLiteralOpening(in: text, from: start) else {
            return nil
        }

        var cursor = opening.contentStart

        if opening.isMultiline {
            while cursor < text.endIndex, text[cursor] == " " || text[cursor] == "\t" {
                cursor = text.index(after: cursor)
            }
            guard cursor < text.endIndex, text[cursor].isNewline else {
                return nil
            }
            let rawContentStart = text.index(after: cursor)
            cursor = rawContentStart

            while cursor < text.endIndex {
                if let closingEnd = matchStringLiteralClosing(
                    in: text,
                    from: cursor,
                    isMultiline: true,
                    hashCount: opening.hashCount
                ) {
                    let rawSlice = String(text[rawContentStart..<cursor])
                    let stripped = stripMultilineStringIndentation(rawSlice)
                    let unescaped = unescapeSwiftString(stripped, hashCount: opening.hashCount, isMultiline: true)
                    return (unescaped, closingEnd)
                }

                if text[cursor] == "\\",
                   let afterEscape = skipEscapeSequence(in: text, from: cursor, hashCount: opening.hashCount) {
                    cursor = afterEscape
                    continue
                }

                cursor = text.index(after: cursor)
            }

            return nil
        }

        var result = ""
        while cursor < text.endIndex {
            if let closingEnd = matchStringLiteralClosing(
                in: text,
                from: cursor,
                isMultiline: false,
                hashCount: opening.hashCount
            ) {
                return (result, closingEnd)
            }

            if text[cursor] == "\\",
               let afterEscape = consumeEscapeIfMatchingHashes(in: text, from: cursor, hashCount: opening.hashCount, into: &result) {
                cursor = afterEscape
                continue
            }

            result.append(text[cursor])
            cursor = text.index(after: cursor)
        }

        return nil
    }

    private static func parseStringLiteralOpening<S: StringProtocol>(
        in text: S,
        from start: S.Index
    ) -> (hashCount: Int, isMultiline: Bool, contentStart: S.Index)? {
        var cursor = start
        var hashCount = 0

        while cursor < text.endIndex, text[cursor] == "#" {
            hashCount += 1
            cursor = text.index(after: cursor)
        }

        guard cursor < text.endIndex, text[cursor] == "\"" else {
            return nil
        }

        let afterFirstQuote = text.index(after: cursor)
        if afterFirstQuote < text.endIndex, text[afterFirstQuote] == "\"" {
            let afterSecondQuote = text.index(after: afterFirstQuote)
            if afterSecondQuote < text.endIndex, text[afterSecondQuote] == "\"" {
                let afterThirdQuote = text.index(after: afterSecondQuote)
                var check = afterThirdQuote
                while check < text.endIndex, text[check] == " " || text[check] == "\t" {
                    check = text.index(after: check)
                }
                if check < text.endIndex, text[check].isNewline {
                    return (hashCount, true, afterThirdQuote)
                }
            }
        }

        return (hashCount, false, afterFirstQuote)
    }

    private static func matchStringLiteralClosing<S: StringProtocol>(
        in text: S,
        from start: S.Index,
        isMultiline: Bool,
        hashCount: Int
    ) -> S.Index? {
        var cursor = start
        let quoteCount = isMultiline ? 3 : 1

        for _ in 0..<quoteCount {
            guard cursor < text.endIndex, text[cursor] == "\"" else {
                return nil
            }
            cursor = text.index(after: cursor)
        }

        for _ in 0..<hashCount {
            guard cursor < text.endIndex, text[cursor] == "#" else {
                return nil
            }
            cursor = text.index(after: cursor)
        }

        return cursor
    }

    private static func consumeEscapeIfMatchingHashes<S: StringProtocol>(
        in text: S,
        from backslashIndex: S.Index,
        hashCount: Int,
        into result: inout String
    ) -> S.Index? {
        var cursor = text.index(after: backslashIndex)
        for _ in 0..<hashCount {
            guard cursor < text.endIndex, text[cursor] == "#" else {
                return nil
            }
            cursor = text.index(after: cursor)
        }

        guard cursor < text.endIndex else {
            return nil
        }

        let escaped = text[cursor]
        switch escaped {
        case "\\":
            result.append("\\")
            return text.index(after: cursor)
        case "\"":
            result.append("\"")
            return text.index(after: cursor)
        case "'":
            result.append("'")
            return text.index(after: cursor)
        case "n":
            result.append("\n")
            return text.index(after: cursor)
        case "r":
            result.append("\r")
            return text.index(after: cursor)
        case "t":
            result.append("\t")
            return text.index(after: cursor)
        case "0":
            result.append("\0")
            return text.index(after: cursor)
        case "u":
            let braceStart = text.index(after: cursor)
            guard braceStart < text.endIndex, text[braceStart] == "{" else {
                return nil
            }
            let hexStart = text.index(after: braceStart)
            guard let braceEnd = text[hexStart...].firstIndex(of: "}") else {
                return nil
            }
            let hex = String(text[hexStart..<braceEnd])
            guard let scalarValue = UInt32(hex, radix: 16),
                  let scalar = UnicodeScalar(scalarValue)
            else {
                return nil
            }
            result.unicodeScalars.append(scalar)
            return text.index(after: braceEnd)
        default:
            result.append(escaped)
            return text.index(after: cursor)
        }
    }

    private static func skipEscapeSequence<S: StringProtocol>(
        in text: S,
        from backslashIndex: S.Index,
        hashCount: Int
    ) -> S.Index? {
        var cursor = text.index(after: backslashIndex)
        for _ in 0..<hashCount {
            guard cursor < text.endIndex, text[cursor] == "#" else {
                return nil
            }
            cursor = text.index(after: cursor)
        }

        guard cursor < text.endIndex else {
            return nil
        }
        return text.index(after: cursor)
    }

    private static func stripMultilineStringIndentation(_ raw: String) -> String {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let closingLineIndent = lines.popLast() ?? ""
        let strippedLines = lines.map { line -> String in
            if line.hasPrefix(closingLineIndent) {
                return String(line.dropFirst(closingLineIndent.count))
            }
            if line.allSatisfy({ $0 == " " || $0 == "\t" }) {
                return ""
            }
            return line
        }
        return strippedLines.joined(separator: "\n")
    }

    private static func unescapeSwiftString(_ text: String, hashCount: Int, isMultiline: Bool) -> String {
        var result = ""
        var cursor = text.startIndex

        while cursor < text.endIndex {
            if text[cursor] == "\\" {
                if isMultiline, let afterContinuation = matchLineContinuation(in: text, from: cursor, hashCount: hashCount) {
                    cursor = afterContinuation
                    continue
                }
                if let afterEscape = consumeEscapeIfMatchingHashes(in: text, from: cursor, hashCount: hashCount, into: &result) {
                    cursor = afterEscape
                    continue
                }
            }

            result.append(text[cursor])
            cursor = text.index(after: cursor)
        }

        return result
    }

    private static func matchLineContinuation(
        in text: String,
        from backslashIndex: String.Index,
        hashCount: Int
    ) -> String.Index? {
        var cursor = text.index(after: backslashIndex)
        for _ in 0..<hashCount {
            guard cursor < text.endIndex, text[cursor] == "#" else {
                return nil
            }
            cursor = text.index(after: cursor)
        }

        while cursor < text.endIndex, text[cursor] == " " || text[cursor] == "\t" {
            cursor = text.index(after: cursor)
        }

        guard cursor < text.endIndex, text[cursor].isNewline else {
            return nil
        }
        return text.index(after: cursor)
    }

    private static func matchBalancedDelimiter<S: StringProtocol>(
        in text: S,
        from start: S.Index,
        open: Character,
        close: Character
    ) -> S.Index? {
        guard start < text.endIndex, text[start] == open else {
            return nil
        }

        var depth = 0
        var cursor = start

        while cursor < text.endIndex {
            let char = text[cursor]

            if char == "\"" || char == "#" {
                if let afterString = skipSwiftStringLiteral(in: text, from: cursor) {
                    cursor = afterString
                    continue
                }
            }

            if char == "/" {
                let next = text.index(after: cursor)
                if next < text.endIndex, text[next] == "/" {
                    cursor = text[next...].firstIndex(where: \.isNewline) ?? text.endIndex
                    continue
                }
                if next < text.endIndex, text[next] == "*" {
                    let afterOpen = text.index(after: next)
                    if let closeRange = text.range(of: "*/", range: afterOpen..<text.endIndex) {
                        cursor = closeRange.upperBound
                        continue
                    }
                    return nil
                }
            }

            if open == "<", close == ">", text[cursor...].hasPrefix("->") {
                cursor = text.index(cursor, offsetBy: 2)
                continue
            }

            if char == open {
                depth += 1
            } else if char == close {
                depth -= 1
                if depth == 0 {
                    return text.index(after: cursor)
                }
            }

            cursor = text.index(after: cursor)
        }

        return nil
    }

    private static func skipSwiftStringLiteral<S: StringProtocol>(
        in text: S,
        from start: S.Index
    ) -> S.Index? {
        guard let opening = parseStringLiteralOpening(in: text, from: start) else {
            return nil
        }

        var cursor = opening.contentStart

        while cursor < text.endIndex {
            if let closingEnd = matchStringLiteralClosing(
                in: text,
                from: cursor,
                isMultiline: opening.isMultiline,
                hashCount: opening.hashCount
            ) {
                return closingEnd
            }

            if text[cursor] == "\\" {
                var escapeCursor = text.index(after: cursor)
                var matchedHashes = true
                for _ in 0..<opening.hashCount {
                    guard escapeCursor < text.endIndex, text[escapeCursor] == "#" else {
                        matchedHashes = false
                        break
                    }
                    escapeCursor = text.index(after: escapeCursor)
                }

                if matchedHashes, escapeCursor < text.endIndex {
                    if text[escapeCursor] == "(" {
                        guard let afterInterpolation = matchBalancedDelimiter(
                            in: text,
                            from: escapeCursor,
                            open: "(",
                            close: ")"
                        ) else {
                            return nil
                        }
                        cursor = afterInterpolation
                        continue
                    }

                    cursor = text.index(after: escapeCursor)
                    continue
                }
            }

            cursor = text.index(after: cursor)
        }

        return nil
    }

    private static func skipToOpeningBrace<S: StringProtocol>(
        in text: S,
        from start: S.Index
    ) -> S.Index {
        var cursor = start
        while cursor < text.endIndex {
            cursor = skipWhitespaceAndComments(in: text, from: cursor)
            guard cursor < text.endIndex else { return text.endIndex }
            let char = text[cursor]
            if char == "{" {
                return cursor
            }
            if char == "}" || char == ";" {
                return text.endIndex
            }
            if char == "\"" || char == "#" {
                if let afterString = skipSwiftStringLiteral(in: text, from: cursor) {
                    cursor = afterString
                    continue
                }
            }
            cursor = text.index(after: cursor)
        }
        return text.endIndex
    }

    private static func commentAndStringRanges(in text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var cursor = text.startIndex

        while cursor < text.endIndex {
            let char = text[cursor]
            if char == "/" {
                let next = text.index(after: cursor)
                if next < text.endIndex, text[next] == "/" {
                    let end = text[next...].firstIndex(where: \.isNewline) ?? text.endIndex
                    ranges.append(cursor..<end)
                    cursor = end
                    continue
                }
                if next < text.endIndex, text[next] == "*" {
                    let afterOpen = text.index(after: next)
                    let end = text.range(of: "*/", range: afterOpen..<text.endIndex)?.upperBound ?? text.endIndex
                    ranges.append(cursor..<end)
                    cursor = end
                    continue
                }
            }

            if char == "\"" || char == "#" {
                if let end = skipSwiftStringLiteral(in: text, from: cursor) {
                    ranges.append(cursor..<end)
                    cursor = end
                    continue
                }
            }

            cursor = text.index(after: cursor)
        }

        return ranges
    }

    private static func isIndex(_ index: String.Index, inside ranges: [Range<String.Index>]) -> Bool {
        for range in ranges {
            if index < range.lowerBound {
                return false
            }
            if range.contains(index) {
                return true
            }
        }
        return false
    }

    private static func skipWhitespaceAndComments<S: StringProtocol>(
        in text: S,
        from start: S.Index
    ) -> S.Index {
        var cursor = start

        while cursor < text.endIndex {
            let char = text[cursor]
            if char.isWhitespace {
                cursor = text.index(after: cursor)
                continue
            }

            if char == "/" {
                let next = text.index(after: cursor)
                if next < text.endIndex, text[next] == "/" {
                    cursor = text[next...].firstIndex(where: \.isNewline) ?? text.endIndex
                    continue
                }
                if next < text.endIndex, text[next] == "*" {
                    let afterOpen = text.index(after: next)
                    if let closeRange = text.range(of: "*/", range: afterOpen..<text.endIndex) {
                        cursor = closeRange.upperBound
                        continue
                    }
                    return text.endIndex
                }
            }

            break
        }

        return cursor
    }

    private static func quotedSwiftStringLiteral(_ value: String) -> String {
        var escaped = value.replacingOccurrences(of: "\\", with: "\\\\")
        escaped = escaped.replacingOccurrences(of: "\"", with: "\\\"")
        escaped = escaped.replacingOccurrences(of: "\n", with: "\\n")
        escaped = escaped.replacingOccurrences(of: "\r", with: "\\r")
        escaped = escaped.replacingOccurrences(of: "\t", with: "\\t")
        return "\"\(escaped)\""
    }

    private static func loadFiles(
        under root: URL,
        allowedExtensions: Set<String>,
        fileNamePrefix: String?,
        exactFileName: String? = nil,
        excludingFileNamePrefix: String? = nil
    ) -> [SourceFile] {
        guard FileManager.default.fileExists(atPath: root.path) else {
            return []
        }

        let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )

        var files: [SourceFile] = []

        while let fileURL = enumerator?.nextObject() as? URL {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey]),
                  values.isRegularFile == true else {
                continue
            }

            let fileExtension = fileURL.pathExtension.lowercased()
            guard allowedExtensions.contains(fileExtension) else {
                continue
            }

            let fileName = fileURL.lastPathComponent
            if let exactFileName {
                guard fileName == exactFileName else {
                    continue
                }
            } else if let fileNamePrefix, !fileName.hasPrefix(fileNamePrefix) {
                continue
            }

            if let excludingFileNamePrefix, fileName.hasPrefix(excludingFileNamePrefix) {
                continue
            }

            guard let contents = try? String(contentsOf: fileURL, encoding: .utf8) else {
                continue
            }

            files.append(SourceFile(path: fileURL.path, contents: contents))
        }

        return files.sorted { $0.path < $1.path }
    }

    private static func matches(regex: NSRegularExpression?, in contents: String) -> Bool {
        guard let regex else {
            return false
        }

        let range = NSRange(contents.startIndex..<contents.endIndex, in: contents)
        return regex.firstMatch(in: contents, options: [], range: range) != nil
    }
}

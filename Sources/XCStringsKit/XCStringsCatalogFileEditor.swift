import Foundation

enum XCStringsCatalogFileEditError: LocalizedError, Equatable {
    case invalidJSON(String)
    case missingStringsObject
    case keyNotFound(String)

    var errorDescription: String? {
        switch self {
        case .invalidJSON(let detail):
            return "Could not edit string catalog in place: \(detail)"
        case .missingStringsObject:
            return "Could not edit string catalog in place: missing strings object"
        case .keyNotFound(let key):
            return "String key not found: \(key)"
        }
    }
}

struct XCStringsCatalogFileEditor {
    private var text: String

    init(data: Data) throws {
        guard let text = String(data: data, encoding: .utf8) else {
            throw XCStringsCatalogFileEditError.invalidJSON("file is not valid UTF-8")
        }
        self.text = text
    }

    init(url: URL) throws {
        try self.init(data: Data(contentsOf: url))
    }

    mutating func upsertEntry(key: String, entry: XCStringEntry) throws {
        let stringsObjectRange = try stringsObjectRange()
        let members = try objectMembers(in: stringsObjectRange)
        let renderedEntry = try renderEntry(key: key, entry: entry)

        if let member = members.first(where: { $0.key == key }) {
            text.replaceSubrange(member.valueRange, with: renderedEntry.valueText)
        } else {
            try insertEntry(renderedEntry.memberText, in: stringsObjectRange, members: members)
        }

        try validate()
    }

    mutating func deleteEntry(key: String) throws {
        let stringsObjectRange = try stringsObjectRange()
        let members = try objectMembers(in: stringsObjectRange)
        guard let index = members.firstIndex(where: { $0.key == key }) else {
            throw XCStringsCatalogFileEditError.keyNotFound(key)
        }

        let member = members[index]
        let deletionRange: Range<String.Index>
        if let trailingCommaEnd = member.trailingCommaEnd {
            deletionRange = member.leadingStart..<trailingCommaEnd
        } else if index > 0, let previousCommaEnd = members[index - 1].trailingCommaEnd {
            let commaStart = text.index(before: previousCommaEnd)
            deletionRange = commaStart..<member.valueRange.upperBound
        } else {
            deletionRange = member.leadingStart..<member.valueRange.upperBound
        }

        text.removeSubrange(deletionRange)
        try validate()
    }

    func data() -> Data {
        Data(text.utf8)
    }

    func write(to url: URL) throws {
        try data().write(to: url, options: .atomic)
    }

    private mutating func insertEntry(
        _ memberText: String,
        in stringsObjectRange: Range<String.Index>,
        members: [JSONMember]
    ) throws {
        if let lastMember = members.last {
            text.insert(contentsOf: ",\n\(memberText)", at: lastMember.valueRange.upperBound)
            return
        }

        let closeBrace = text.index(before: stringsObjectRange.upperBound)
        let closingIndentation = indentation(before: closeBrace)
        text.insert(contentsOf: "\n\(memberText)\n\(closingIndentation)", at: closeBrace)
    }

    private func stringsObjectRange() throws -> Range<String.Index> {
        let rootStart = skipWhitespace(from: text.startIndex)
        let rootRange = try valueRange(from: rootStart)
        let rootMembers = try objectMembers(in: rootRange)
        guard let stringsMember = rootMembers.first(where: { $0.key == "strings" }) else {
            throw XCStringsCatalogFileEditError.missingStringsObject
        }

        let valueStart = skipWhitespace(from: stringsMember.valueRange.lowerBound)
        guard valueStart < text.endIndex, text[valueStart] == "{" else {
            throw XCStringsCatalogFileEditError.missingStringsObject
        }

        return try valueRange(from: valueStart)
    }

    private func renderEntry(key: String, entry: XCStringEntry) throws -> (memberText: String, valueText: String) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(entry)
        guard let rawValueText = String(data: data, encoding: .utf8) else {
            throw XCStringsCatalogFileEditError.invalidJSON("could not encode entry")
        }

        let memberIndentation = existingMemberIndentation() ?? "    "
        let valueText = indentMultilineValue(rawValueText, continuationIndentation: memberIndentation)
        let keyText = String(data: try JSONEncoder().encode(key), encoding: .utf8) ?? "\"\(key)\""
        return ("\(memberIndentation)\(keyText) : \(valueText)", valueText)
    }

    private func existingMemberIndentation() -> String? {
        guard let stringsObjectRange = try? stringsObjectRange(),
              let firstMember = try? objectMembers(in: stringsObjectRange).first
        else {
            return nil
        }

        return indentation(before: firstMember.keyRange.lowerBound)
    }

    private func indentMultilineValue(_ value: String, continuationIndentation: String) -> String {
        value
            .split(separator: "\n", omittingEmptySubsequences: false)
            .enumerated()
            .map { index, line in
                index == 0 ? String(line) : continuationIndentation + line
            }
            .joined(separator: "\n")
    }

    private func validate() throws {
        _ = try JSONDecoder().decode(XCStringsCatalog.self, from: data())
    }
}

private struct JSONMember {
    var key: String
    var keyRange: Range<String.Index>
    var valueRange: Range<String.Index>
    var leadingStart: String.Index
    var trailingCommaEnd: String.Index?
}

private extension XCStringsCatalogFileEditor {
    func objectMembers(in objectRange: Range<String.Index>) throws -> [JSONMember] {
        guard objectRange.lowerBound < objectRange.upperBound,
              text[objectRange.lowerBound] == "{"
        else {
            throw XCStringsCatalogFileEditError.invalidJSON("expected object")
        }

        let closeBrace = text.index(before: objectRange.upperBound)
        var members: [JSONMember] = []
        var cursor = text.index(after: objectRange.lowerBound)

        while cursor < closeBrace {
            let leadingStart = cursor
            let keyStart = skipWhitespace(from: cursor)
            if keyStart >= closeBrace {
                break
            }

            guard text[keyStart] == "\"" else {
                throw XCStringsCatalogFileEditError.invalidJSON("expected object key")
            }

            let parsedKey = try parseString(from: keyStart)
            cursor = skipWhitespace(from: parsedKey.range.upperBound)

            guard cursor < text.endIndex, text[cursor] == ":" else {
                throw XCStringsCatalogFileEditError.invalidJSON("expected ':' after key")
            }

            cursor = skipWhitespace(from: text.index(after: cursor))
            let valueRange = try valueRange(from: cursor)
            cursor = skipWhitespace(from: valueRange.upperBound)

            var trailingCommaEnd: String.Index?
            if cursor < closeBrace, text[cursor] == "," {
                trailingCommaEnd = text.index(after: cursor)
                cursor = trailingCommaEnd!
            }

            members.append(
                JSONMember(
                    key: parsedKey.value,
                    keyRange: parsedKey.range,
                    valueRange: valueRange,
                    leadingStart: leadingStart,
                    trailingCommaEnd: trailingCommaEnd
                )
            )
        }

        return members
    }

    func valueRange(from start: String.Index) throws -> Range<String.Index> {
        let valueStart = skipWhitespace(from: start)
        guard valueStart < text.endIndex else {
            throw XCStringsCatalogFileEditError.invalidJSON("expected value")
        }

        switch text[valueStart] {
        case "{":
            return try enclosedRange(from: valueStart, opening: "{", closing: "}")
        case "[":
            return try enclosedRange(from: valueStart, opening: "[", closing: "]")
        case "\"":
            return try parseString(from: valueStart).range
        default:
            var cursor = valueStart
            while cursor < text.endIndex {
                let character = text[cursor]
                if character == "," || character == "}" || character == "]" || character.isWhitespace {
                    break
                }
                cursor = text.index(after: cursor)
            }

            guard cursor > valueStart else {
                throw XCStringsCatalogFileEditError.invalidJSON("expected scalar value")
            }

            return valueStart..<cursor
        }
    }

    func enclosedRange(
        from start: String.Index,
        opening: Character,
        closing: Character
    ) throws -> Range<String.Index> {
        guard text[start] == opening else {
            throw XCStringsCatalogFileEditError.invalidJSON("expected '\(opening)'")
        }

        var stack: [Character] = [closing]
        var cursor = text.index(after: start)

        while cursor < text.endIndex {
            let character = text[cursor]

            if character == "\"" {
                cursor = try parseString(from: cursor).range.upperBound
                continue
            }

            if character == "{" {
                stack.append("}")
            } else if character == "[" {
                stack.append("]")
            } else if character == stack.last {
                stack.removeLast()
                cursor = text.index(after: cursor)
                if stack.isEmpty {
                    return start..<cursor
                }
                continue
            }

            cursor = text.index(after: cursor)
        }

        throw XCStringsCatalogFileEditError.invalidJSON("unterminated object or array")
    }

    func parseString(from start: String.Index) throws -> (value: String, range: Range<String.Index>) {
        guard start < text.endIndex, text[start] == "\"" else {
            throw XCStringsCatalogFileEditError.invalidJSON("expected string")
        }

        var cursor = text.index(after: start)
        var isEscaped = false

        while cursor < text.endIndex {
            let character = text[cursor]
            if isEscaped {
                isEscaped = false
            } else if character == "\\" {
                isEscaped = true
            } else if character == "\"" {
                let end = text.index(after: cursor)
                let range = start..<end
                let data = Data(text[range].utf8)
                let value = try JSONDecoder().decode(String.self, from: data)
                return (value, range)
            }

            cursor = text.index(after: cursor)
        }

        throw XCStringsCatalogFileEditError.invalidJSON("unterminated string")
    }

    func skipWhitespace(from start: String.Index) -> String.Index {
        var cursor = start
        while cursor < text.endIndex, text[cursor].isWhitespace {
            cursor = text.index(after: cursor)
        }
        return cursor
    }

    func indentation(before index: String.Index) -> String {
        var lineStart = index
        while lineStart > text.startIndex {
            let previous = text.index(before: lineStart)
            if text[previous] == "\n" || text[previous] == "\r" {
                break
            }
            lineStart = previous
        }

        return String(text[lineStart..<index].prefix { $0 == " " || $0 == "\t" })
    }
}

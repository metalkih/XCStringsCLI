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
            try insertEntry(renderedEntry.memberText, key: key, in: stringsObjectRange, members: members)
        }

        try validate()
    }

    mutating func addEntry(
        key: String,
        translations: [(locale: String, value: String)],
        comment: String?,
        extractionState: String?,
        state: String
    ) throws {
        let stringsObjectRange = try stringsObjectRange()
        let members = try objectMembers(in: stringsObjectRange)
        guard !members.contains(where: { $0.key == key }) else {
            throw XCStringsError.keyAlreadyExists(key)
        }

        let entryValue = renderEntryValue(
            translations: translations,
            comment: comment,
            extractionState: extractionState,
            state: state
        )
        let memberText = renderMember(
            key: key,
            valueText: entryValue,
            indentation: memberIndentation(in: stringsObjectRange, members: members)
        )
        insertMemberRespectingOrder(memberText, key: key, in: stringsObjectRange, members: members)
        try validate()
    }

    @discardableResult
    mutating func setLocalizationValue(
        key: String,
        locale: String,
        value: String,
        state: String
    ) throws -> Bool {
        let stringsObjectRange = try stringsObjectRange()
        let stringMembers = try objectMembers(in: stringsObjectRange)
        guard let stringMember = stringMembers.first(where: { $0.key == key }) else {
            return false
        }

        let entryStart = skipWhitespace(from: stringMember.valueRange.lowerBound)
        guard entryStart < text.endIndex, text[entryStart] == "{" else {
            throw XCStringsCatalogFileEditError.invalidJSON("string entry is not an object")
        }

        let entryMembers = try objectMembers(in: stringMember.valueRange)
        guard let localizationsMember = entryMembers.first(where: { $0.key == "localizations" }) else {
            let localizationsValue = renderLocalizationsValue(
                translations: [(locale: locale, value: value)],
                state: state
            )
            let memberText = renderMember(
                key: "localizations",
                valueText: localizationsValue,
                indentation: memberIndentation(in: stringMember.valueRange, members: entryMembers)
            )
            insertMember(memberText, in: stringMember.valueRange, members: entryMembers)
            try validate()
            return true
        }

        let localizationsStart = skipWhitespace(from: localizationsMember.valueRange.lowerBound)
        guard localizationsStart < text.endIndex, text[localizationsStart] == "{" else {
            throw XCStringsCatalogFileEditError.invalidJSON("localizations is not an object")
        }

        let localizationMembers = try objectMembers(in: localizationsMember.valueRange)
        guard let localizationMember = localizationMembers.first(where: { $0.key == locale }) else {
            let localizationValue = renderLocalizationValue(value: value, state: state)
            let memberText = renderMember(
                key: locale,
                valueText: localizationValue,
                indentation: memberIndentation(in: localizationsMember.valueRange, members: localizationMembers)
            )
            insertMemberRespectingOrder(
                memberText,
                key: locale,
                in: localizationsMember.valueRange,
                members: localizationMembers
            )
            try validate()
            return true
        }

        let localizationStart = skipWhitespace(from: localizationMember.valueRange.lowerBound)
        guard localizationStart < text.endIndex, text[localizationStart] == "{" else {
            throw XCStringsCatalogFileEditError.invalidJSON("localization is not an object")
        }

        let localizationObjectMembers = try objectMembers(in: localizationMember.valueRange)
        let stringUnitValue = renderStringUnitValue(value: value, state: state)
        if let stringUnitMember = localizationObjectMembers.first(where: { $0.key == "stringUnit" }) {
            let valueText = indentMultilineValue(
                stringUnitValue,
                continuationIndentation: indentation(before: stringUnitMember.keyRange.lowerBound)
            )
            text.replaceSubrange(stringUnitMember.valueRange, with: valueText)
        } else {
            let memberText = renderMember(
                key: "stringUnit",
                valueText: stringUnitValue,
                indentation: memberIndentation(in: localizationMember.valueRange, members: localizationObjectMembers)
            )
            insertMember(memberText, in: localizationMember.valueRange, members: localizationObjectMembers)
        }

        try validate()
        return true
    }

    mutating func deleteEntry(key: String) throws {
        let deletedKeys = try deleteEntries(keys: [key])
        guard !deletedKeys.isEmpty else {
            throw XCStringsCatalogFileEditError.keyNotFound(key)
        }
    }

    @discardableResult
    mutating func deleteEntries(keys: Set<String>) throws -> [String] {
        guard !keys.isEmpty else {
            return []
        }

        let stringsObjectRange = try stringsObjectRange()
        let members = try objectMembers(in: stringsObjectRange)
        var removedIndices: Set<Int> = []
        var deletedKeys: [String] = []

        for (index, member) in members.enumerated() where keys.contains(member.key) {
            removedIndices.insert(index)
            deletedKeys.append(member.key)
        }

        removeMembers(at: removedIndices, in: stringsObjectRange, members: members)

        try validate()
        return deletedKeys.sorted()
    }

    @discardableResult
    mutating func deleteEntries(matchingExtractionState state: String, prefix: String? = nil) throws -> [String] {
        let stringsObjectRange = try stringsObjectRange()
        let members = try objectMembers(in: stringsObjectRange)
        var removedIndices: Set<Int> = []
        var deletedKeys: [String] = []

        for (index, member) in members.enumerated() {
            if let prefix, !member.key.hasPrefix(prefix) {
                continue
            }

            let valueStart = skipWhitespace(from: member.valueRange.lowerBound)
            guard valueStart < text.endIndex, text[valueStart] == "{" else {
                continue
            }

            let entryMembers = try objectMembers(in: member.valueRange)
            guard let extractionStateIndex = entryMembers.firstIndex(where: { $0.key == "extractionState" }) else {
                continue
            }

            let extractionStateMember = entryMembers[extractionStateIndex]
            let extractionStateValueStart = skipWhitespace(from: extractionStateMember.valueRange.lowerBound)
            guard extractionStateValueStart < text.endIndex, text[extractionStateValueStart] == "\"" else {
                throw XCStringsCatalogFileEditError.invalidJSON("extractionState is not a string")
            }

            let extractionStateValue = try parseString(from: extractionStateValueStart).value
            if extractionStateValue != state {
                continue
            }

            removedIndices.insert(index)
            deletedKeys.append(member.key)
        }

        removeMembers(at: removedIndices, in: stringsObjectRange, members: members)

        try validate()
        return deletedKeys.sorted()
    }

    struct PromotedEntryResult: Equatable {
        let key: String
        let removedGeneratesSymbolFalse: Bool
    }

    @discardableResult
    mutating func promoteEntriesToManual(keys: Set<String>) throws -> [PromotedEntryResult] {
        guard !keys.isEmpty else {
            return []
        }

        let stringsObjectRange = try stringsObjectRange()
        let members = try objectMembers(in: stringsObjectRange)
        let targets = members.filter { keys.contains($0.key) }
        var results: [PromotedEntryResult] = []

        for member in targets.reversed() {
            let entryStart = skipWhitespace(from: member.valueRange.lowerBound)
            guard entryStart < text.endIndex, text[entryStart] == "{" else {
                throw XCStringsCatalogFileEditError.invalidJSON("string entry is not an object")
            }

            let entryRange = try valueRange(from: entryStart)
            let entryMembers = try objectMembers(in: entryRange)
            var removedGeneratesSymbolFalse = false

            if let generatesSymbolIndex = entryMembers.firstIndex(where: { $0.key == "generatesSymbol" }) {
                let rawValue = text[entryMembers[generatesSymbolIndex].valueRange]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if rawValue == "false" {
                    removeMembers(at: [generatesSymbolIndex], in: entryRange, members: entryMembers)
                    removedGeneratesSymbolFalse = true
                }
            }

            let updatedEntryRange = try valueRange(from: entryStart)
            let updatedEntryMembers = try objectMembers(in: updatedEntryRange)

            if let extractionStateMember = updatedEntryMembers.first(where: { $0.key == "extractionState" }) {
                text.replaceSubrange(extractionStateMember.valueRange, with: jsonString("manual"))
            } else {
                let indent = memberIndentation(in: updatedEntryRange, members: updatedEntryMembers)
                let memberText = renderMember(
                    key: "extractionState",
                    valueText: jsonString("manual"),
                    indentation: indent
                )
                insertMemberOrdered(
                    memberText,
                    key: "extractionState",
                    in: updatedEntryRange,
                    members: updatedEntryMembers
                )
            }

            results.append(
                PromotedEntryResult(
                    key: member.key,
                    removedGeneratesSymbolFalse: removedGeneratesSymbolFalse
                )
            )
        }

        try validate()
        return results.sorted { $0.key < $1.key }
    }

    struct RenameEntryResult: Equatable {
        let oldKey: String
        let newKey: String
        let repositioned: Bool
    }

    @discardableResult
    mutating func renameEntry(from oldKey: String, to newKey: String) throws -> RenameEntryResult {
        let stringsObjectRange = try stringsObjectRange()
        let members = try objectMembers(in: stringsObjectRange)

        guard let oldIndex = members.firstIndex(where: { $0.key == oldKey }) else {
            throw XCStringsError.keyNotFound(oldKey)
        }
        guard !members.contains(where: { $0.key == newKey }) else {
            throw XCStringsError.keyAlreadyExists(newKey)
        }

        let oldMember = members[oldIndex]
        let wasSorted = Self.isSorted(members)

        if !wasSorted {
            text.replaceSubrange(oldMember.keyRange, with: jsonString(newKey))
            try validate()
            return RenameEntryResult(oldKey: oldKey, newKey: newKey, repositioned: false)
        }

        let rawValueText = String(text[oldMember.valueRange])
        let indent = indentation(before: oldMember.keyRange.lowerBound)
        let memberText = "\(indent)\(jsonString(newKey)) : \(rawValueText)"

        removeMembers(at: [oldIndex], in: stringsObjectRange, members: members)

        let updatedStringsRange = try self.stringsObjectRange()
        let updatedMembers = try objectMembers(in: updatedStringsRange)
        let newIndex = updatedMembers.firstIndex(where: { Self.isKeyOrdered(newKey, before: $0.key) }) ?? updatedMembers.count
        insertMemberOrdered(memberText, key: newKey, in: updatedStringsRange, members: updatedMembers)

        try validate()
        return RenameEntryResult(
            oldKey: oldKey,
            newKey: newKey,
            repositioned: newIndex != oldIndex
        )
    }

    struct SortEntriesResult: Equatable {
        let wasAlreadySorted: Bool
        let keyCount: Int
        let movedKeys: [String]
    }

    @discardableResult
    mutating func sortEntries() throws -> SortEntriesResult {
        let stringsObjectRange = try stringsObjectRange()
        let members = try objectMembers(in: stringsObjectRange)

        var seenKeys = Set<String>()
        for member in members {
            if !seenKeys.insert(member.key).inserted {
                throw XCStringsCatalogFileEditError.invalidJSON("duplicate string key '\(member.key)'")
            }
        }

        if Self.isSorted(members) {
            return SortEntriesResult(
                wasAlreadySorted: true,
                keyCount: members.count,
                movedKeys: []
            )
        }

        let indexedMembers = members.enumerated().map { (offset: $0.offset, member: $0.element) }
        let sortedMembers = indexedMembers.sorted {
            if Self.isKeyOrdered($0.member.key, before: $1.member.key) {
                return true
            }
            if Self.isKeyOrdered($1.member.key, before: $0.member.key) {
                return false
            }
            return $0.offset < $1.offset
        }
        let movedKeys = sortedMembers.enumerated().compactMap { newIndex, item -> String? in
            item.offset == newIndex ? nil : item.member.key
        }.sorted()

        let indent = memberIndentation(in: stringsObjectRange, members: members)
        let rebuiltMembers = sortedMembers.map { item -> String in
            let rawMember = text[item.member.keyRange.lowerBound..<item.member.valueRange.upperBound]
            return "\(indent)\(rawMember)"
        }.joined(separator: ",\n")

        let openContentStart = text.index(after: stringsObjectRange.lowerBound)
        let closeBrace = text.index(before: stringsObjectRange.upperBound)
        let closingIndentation = indentation(before: closeBrace)
        text.replaceSubrange(openContentStart..<closeBrace, with: "\n\(rebuiltMembers)\n\(closingIndentation)")

        try validate()
        return SortEntriesResult(
            wasAlreadySorted: false,
            keyCount: members.count,
            movedKeys: movedKeys
        )
    }

    func data() -> Data {
        Data(text.utf8)
    }

    func write(to url: URL) throws {
        try data().write(to: url, options: .atomic)
    }

    private mutating func insertEntry(
        _ memberText: String,
        key: String,
        in stringsObjectRange: Range<String.Index>,
        members: [JSONMember]
    ) throws {
        insertMemberRespectingOrder(memberText, key: key, in: stringsObjectRange, members: members)
    }

    private mutating func insertMemberRespectingOrder(
        _ memberText: String,
        key: String,
        in objectRange: Range<String.Index>,
        members: [JSONMember]
    ) {
        if Self.isSorted(members) {
            insertMemberOrdered(memberText, key: key, in: objectRange, members: members)
        } else {
            insertMember(memberText, in: objectRange, members: members)
        }
    }

    private mutating func insertMember(
        _ memberText: String,
        in objectRange: Range<String.Index>,
        members: [JSONMember]
    ) {
        if let lastMember = members.last {
            text.insert(contentsOf: ",\n\(memberText)", at: lastMember.valueRange.upperBound)
            return
        }

        let openContentStart = text.index(after: objectRange.lowerBound)
        let closeBrace = text.index(before: objectRange.upperBound)
        let closingIndentation = indentation(before: closeBrace)
        text.replaceSubrange(openContentStart..<closeBrace, with: "\n\(memberText)\n\(closingIndentation)")
    }

    private mutating func insertMemberOrdered(
        _ memberText: String,
        key: String,
        in objectRange: Range<String.Index>,
        members: [JSONMember]
    ) {
        guard !members.isEmpty else {
            insertMember(memberText, in: objectRange, members: members)
            return
        }

        if let insertionIndex = members.firstIndex(where: { Self.isKeyOrdered(key, before: $0.key) }) {
            if insertionIndex == 0 {
                text.insert(contentsOf: "\n\(memberText),", at: text.index(after: objectRange.lowerBound))
            } else if let previousCommaEnd = members[insertionIndex - 1].trailingCommaEnd {
                text.insert(contentsOf: "\n\(memberText),", at: previousCommaEnd)
            } else {
                text.insert(contentsOf: ",\n\(memberText)", at: members[insertionIndex - 1].valueRange.upperBound)
            }
            return
        }

        insertMember(memberText, in: objectRange, members: members)
    }

    static func isKeyOrdered(_ lhs: String, before rhs: String) -> Bool {
        lhs.compare(rhs, options: .literal) == .orderedAscending
    }

    private static func isSorted(_ members: [JSONMember]) -> Bool {
        guard members.count > 1 else {
            return true
        }

        for index in 1..<members.count {
            if isKeyOrdered(members[index].key, before: members[index - 1].key) {
                return false
            }
        }

        return true
    }

    private mutating func removeMembers(
        at removedIndices: Set<Int>,
        in objectRange: Range<String.Index>,
        members: [JSONMember]
    ) {
        guard !removedIndices.isEmpty else {
            return
        }

        let keptIndices = members.indices.filter { !removedIndices.contains($0) }
        guard let lastKeptIndex = keptIndices.last else {
            let openContentStart = text.index(after: objectRange.lowerBound)
            let closeBrace = text.index(before: objectRange.upperBound)
            let closingIndentation = indentation(before: closeBrace)
            text.replaceSubrange(openContentStart..<closeBrace, with: "\n\(closingIndentation)")
            return
        }

        var ranges: [Range<String.Index>] = []

        for index in removedIndices where index < lastKeptIndex {
            let member = members[index]
            if let trailingCommaEnd = member.trailingCommaEnd {
                ranges.append(member.leadingStart..<trailingCommaEnd)
            } else {
                ranges.append(member.leadingStart..<member.valueRange.upperBound)
            }
        }

        if lastKeptIndex < members.count - 1,
           let lastKeptCommaEnd = members[lastKeptIndex].trailingCommaEnd,
           let lastMember = members.last {
            let commaStart = text.index(before: lastKeptCommaEnd)
            ranges.append(commaStart..<lastMember.valueRange.upperBound)
        }

        for range in ranges.sorted(by: { $0.lowerBound > $1.lowerBound }) {
            text.removeSubrange(range)
        }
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
        let keyText = jsonString(key)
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

    private func memberIndentation(in objectRange: Range<String.Index>, members: [JSONMember]) -> String {
        if let firstMember = members.first {
            return indentation(before: firstMember.keyRange.lowerBound)
        }

        let closeBrace = text.index(before: objectRange.upperBound)
        return indentation(before: closeBrace) + "  "
    }

    private func renderMember(key: String, valueText: String, indentation: String) -> String {
        let keyText = jsonString(key)
        let indentedValue = indentMultilineValue(valueText, continuationIndentation: indentation)
        return "\(indentation)\(keyText) : \(indentedValue)"
    }

    private func renderEntryValue(
        translations: [(locale: String, value: String)],
        comment: String?,
        extractionState: String?,
        state: String
    ) -> String {
        var members: [String] = []

        if let comment {
            members.append(renderMember(key: "comment", valueText: jsonString(comment), indentation: "  "))
        }

        if let extractionState {
            members.append(renderMember(key: "extractionState", valueText: jsonString(extractionState), indentation: "  "))
        }

        members.append(
            renderMember(
                key: "localizations",
                valueText: renderLocalizationsValue(translations: translations, state: state),
                indentation: "  "
            )
        )

        return "{\n\(members.joined(separator: ",\n"))\n}"
    }

    private func renderLocalizationsValue(
        translations: [(locale: String, value: String)],
        state: String
    ) -> String {
        let localizationMembers = translations.map { translation in
            renderMember(
                key: translation.locale,
                valueText: renderLocalizationValue(value: translation.value, state: state),
                indentation: "  "
            )
        }

        return "{\n\(localizationMembers.joined(separator: ",\n"))\n}"
    }

    private func renderLocalizationValue(value: String, state: String) -> String {
        let stringUnitValue = indentMultilineValue(
            renderStringUnitValue(value: value, state: state),
            continuationIndentation: "  "
        )
        return "{\n  \"stringUnit\" : \(stringUnitValue)\n}"
    }

    private func renderStringUnitValue(value: String, state: String) -> String {
        "{\n  \"state\" : \(jsonString(state)),\n  \"value\" : \(jsonString(value))\n}"
    }

    private func jsonString(_ value: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? encoder.encode(value),
              let text = String(data: data, encoding: .utf8)
        else {
            return "\"\(value)\""
        }

        return text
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
            if text[previous].isNewline {
                break
            }
            lineStart = previous
        }

        return String(text[lineStart..<index].prefix { $0 == " " || $0 == "\t" })
    }
}

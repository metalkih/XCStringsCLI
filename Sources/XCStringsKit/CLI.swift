import Foundation

public enum CLIError: LocalizedError {
    case usage(String)
    case invalidArgument(String)

    public var errorDescription: String? {
        switch self {
        case .usage(let text):
            return text
        case .invalidArgument(let text):
            return text
        }
    }
}

public enum OutputFormat: String, CaseIterable {
    case llmText = "llm-text"
    case json
    case plain
}

public struct XCStringsCLI {
    public init() {}

    public func run(arguments: [String]) throws {
        var parser = ArgumentParser(arguments: arguments)
        let format = try Self.resolveOutputFormat(parser: &parser)

        if Self.isHelpRequest(arguments: arguments) {
            let command = Self.helpCommand(from: arguments)
            FileHandle.standardOutput.write(Data(Self.renderHelp(format: format, command: command).utf8))
            return
        }

        let filePath = try parser.consumeOptionalValue(for: "--file")
        let catalogURL = try Self.resolveCatalogURL(filePath: filePath)
        let command = try parser.consumeRequiredPositional("command")

        switch command {
        case "list":
            try runList(parser: parser, catalogURL: catalogURL, format: format)
        case "locales":
            try runLocales(catalogURL: catalogURL, format: format)
        case "get":
            try runGet(parser: parser, catalogURL: catalogURL, format: format)
        case "set":
            try runSet(parser: parser, catalogURL: catalogURL, format: format)
        case "add":
            try runAdd(parser: parser, catalogURL: catalogURL, format: format)
        case "delete":
            try runDelete(parser: parser, catalogURL: catalogURL, format: format)
        case "delete-stale":
            try runDeleteStale(parser: parser, catalogURL: catalogURL, format: format)
        case "missing":
            try runMissing(parser: parser, catalogURL: catalogURL, format: format)
        case "usages":
            try runUsages(parser: parser, catalogURL: catalogURL, format: format)
        case "unused":
            try runUnused(parser: parser, catalogURL: catalogURL, format: format)
        default:
            throw CLIError.invalidArgument("Unknown command '\(command)'.\n\n\(Self.renderHelp(format: .plain, command: nil))")
        }
    }

    public static func outputFormat(from arguments: [String]) -> OutputFormat {
        var parser = ArgumentParser(arguments: arguments)
        if let raw = try? parser.consumeOptionalValue(for: "--format"),
           let format = OutputFormat(rawValue: raw) {
            return format
        }

        return .llmText
    }

    public static func renderError(_ error: Error, format: OutputFormat) -> String {
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription

        switch format {
        case .plain:
            return "\(message)\n"
        case .json:
            return renderJSON([
                "status": "error",
                "tool": "xcstrings",
                "message": message,
                "next_steps": [
                    "./xcstrings --help",
                    "./xcstrings --format json --help"
                ]
            ])
        case .llmText:
            return renderText([
                "status": "error",
                "tool": "xcstrings",
                "message": message,
                "next_steps": [
                    "./xcstrings --help",
                    "./xcstrings --format json --help"
                ]
            ])
        }
    }

    private func runList(parser: ArgumentParser, catalogURL: URL, format: OutputFormat) throws {
        var parser = parser
        let prefix = try parser.consumeOptionalValue(for: "--prefix")
        let locale = try parser.consumeOptionalValue(for: "--locale")
        let state = try parser.consumeOptionalValue(for: "--state")
        let extractionState = try parser.consumeOptionalValue(for: "--extraction-state")
        try parser.ensureExhausted()

        let catalog = try XCStringsCatalog.load(from: catalogURL)
        let keys = catalog.sortedKeys(
            prefix: prefix,
            locale: locale,
            state: state,
            extractionState: extractionState
        )

        if format == .plain {
            if let locale {
                for key in keys {
                    let value = try? catalog.value(for: key, locale: locale)
                    let printableValue = value ?? "<missing>"
                    print("\(key)\t\(printableValue)")
                }
            } else {
                for key in keys {
                    print(key)
                }
            }
            return
        }

        let items = keys.map { key -> [String: Any] in
            let entry = catalog.strings[key]
            var item: [String: Any] = [
                "key": key,
                "should_translate": entry?.shouldTranslate ?? true,
                "extraction_state": (entry?.extractionState as Any?) ?? NSNull()
            ]

            if let comment = entry?.comment {
                item["comment"] = comment
            }

            if let locale {
                let localization = entry?.localizations[locale]
                item["locale"] = locale
                item["state"] = localization?.stringUnit?.state ?? NSNull()
                item["value"] = localization?.stringUnit?.value ?? NSNull()
            } else if let state, let entry {
                let matchingLocales = entry.localizations
                    .filter { $0.value.stringUnit?.state == state }
                    .map(\.key)
                    .sorted()
                item["matching_locales"] = matchingLocales
            }

            return item
        }

        emit(
            [
                "status": "ok",
                "tool": "xcstrings",
                "command": "list",
                "file": catalogURL.path,
                "source_language": catalog.sourceLanguage,
                "filters": [
                    "prefix": (prefix as Any?) ?? NSNull(),
                    "locale": (locale as Any?) ?? NSNull(),
                    "state": (state as Any?) ?? NSNull(),
                    "extraction_state": (extractionState as Any?) ?? NSNull()
                ],
                "count": items.count,
                "items": items,
                "next_steps": listNextSteps(keys: keys, locale: locale)
            ],
            format: format
        )
    }

    private func runLocales(catalogURL: URL, format: OutputFormat) throws {
        let catalog = try XCStringsCatalog.load(from: catalogURL)

        if format == .plain {
            for locale in catalog.locales {
                print(locale)
            }
            return
        }

        emit(
            [
                "status": "ok",
                "tool": "xcstrings",
                "command": "locales",
                "file": catalogURL.path,
                "source_language": catalog.sourceLanguage,
                "count": catalog.locales.count,
                "items": catalog.locales.map { ["locale": $0] },
                "next_steps": [
                    "./xcstrings missing ko",
                    "./xcstrings list --locale ko --state new"
                ]
            ],
            format: format
        )
    }

    private func runGet(parser: ArgumentParser, catalogURL: URL, format: OutputFormat) throws {
        var parser = parser
        let key = try parser.consumeRequiredPositional("key")
        let locale = try parser.consumeOptionalValue(for: "--locale")
        try parser.ensureExhausted()

        let catalog = try XCStringsCatalog.load(from: catalogURL)
        guard let entry = catalog.strings[key] else {
            throw XCStringsError.keyNotFound(key)
        }

        if format == .plain {
            if let locale {
                print(try catalog.value(for: key, locale: locale))
            } else {
                let values = try catalog.values(for: key)
                for localeKey in catalog.locales {
                    if let value = values[localeKey] {
                        print("\(localeKey): \(value)")
                    }
                }
            }
            return
        }

        let localizations: [[String: Any]]
        if let locale {
            guard let localization = entry.localizations[locale] else {
                throw XCStringsError.missingValue("Missing value for key '\(key)' locale '\(locale)'")
            }
            localizations = [localizationPayload(locale: locale, localization: localization)]
        } else {
            localizations = entry.localizations.keys.sorted().compactMap { localeKey in
                guard let localization = entry.localizations[localeKey] else { return nil }
                return localizationPayload(locale: localeKey, localization: localization)
            }
        }

        emit(
            [
                "status": "ok",
                "tool": "xcstrings",
                "command": "get",
                "file": catalogURL.path,
                "key": key,
                "requested_locale": (locale as Any?) ?? NSNull(),
                "comment": (entry.comment as Any?) ?? NSNull(),
                "extraction_state": (entry.extractionState as Any?) ?? NSNull(),
                "should_translate": entry.shouldTranslate,
                "source_language": catalog.sourceLanguage,
                "source_value": (entry.localizations[catalog.sourceLanguage]?.stringUnit?.value as Any?) ?? NSNull(),
                "localizations": localizations,
                "next_steps": getNextSteps(key: key, requestedLocale: locale)
            ],
            format: format
        )
    }

    private func runSet(parser: ArgumentParser, catalogURL: URL, format: OutputFormat) throws {
        var parser = parser
        let key = try parser.consumeRequiredPositional("key")
        let locale = try parser.consumeRequiredPositional("locale")
        let value = try parser.consumeRequiredPositional("value")
        let state = try parser.consumeOptionalValue(for: "--state") ?? "translated"
        let noCreate = parser.consumeFlag("--no-create")
        try parser.ensureExhausted()

        var catalog = try XCStringsCatalog.load(from: catalogURL)
        let createdEntry = catalog.strings[key] == nil
        if createdEntry {
            try catalog.setValue(
                for: key,
                locale: locale,
                value: value,
                state: state,
                createIfNeeded: !noCreate
            )
        }

        if createdEntry, let entry = catalog.strings[key] {
            var editor = try XCStringsCatalogFileEditor(url: catalogURL)
            try editor.upsertEntry(key: key, entry: entry)
            try editor.write(to: catalogURL)
        } else {
            var editor = try XCStringsCatalogFileEditor(url: catalogURL)
            let updated = try editor.setLocalizationValue(
                key: key,
                locale: locale,
                value: value,
                state: state
            )
            guard updated else {
                throw XCStringsError.keyNotFound(key)
            }
            try editor.write(to: catalogURL)
        }

        if format == .plain {
            print("Updated \(key) [\(locale)]")
            return
        }

        emit(
            [
                "status": "ok",
                "tool": "xcstrings",
                "command": "set",
                "file": catalogURL.path,
                "result": createdEntry ? "created_and_updated" : "updated",
                "key": key,
                "locale": locale,
                "state": state,
                "value": value,
                "next_steps": [
                    "./xcstrings get \(Self.shellQuote(key)) --locale \(Self.shellQuote(locale))",
                    "./xcstrings missing \(Self.shellQuote(locale))"
                ]
            ],
            format: format
        )
    }

    private func runAdd(parser: ArgumentParser, catalogURL: URL, format: OutputFormat) throws {
        var parser = parser
        let key = try parser.consumeRequiredPositional("key")
        let comment = try parser.consumeOptionalValue(for: "--comment")
        let extractionState = try parser.consumeOptionalValue(for: "--extraction-state")
        let state = try parser.consumeOptionalValue(for: "--state") ?? "translated"
        let translations = try Self.parseTranslationPairs(parser.consumeRepeatedValues(for: "--translation"))
        try parser.ensureExhausted()

        guard !translations.isEmpty else {
            throw CLIError.invalidArgument("add requires at least one --translation locale=value pair")
        }

        let catalog = try XCStringsCatalog.load(from: catalogURL)
        guard catalog.strings[key] == nil else {
            throw XCStringsError.keyAlreadyExists(key)
        }

        var editor = try XCStringsCatalogFileEditor(url: catalogURL)
        try editor.addEntry(
            key: key,
            translations: translations,
            comment: comment,
            extractionState: extractionState,
            state: state
        )
        try editor.write(to: catalogURL)

        if format == .plain {
            print("Added \(key)")
            return
        }

        let items = translations.map { translation in
            [
                "locale": translation.locale,
                "state": state,
                "value": translation.value
            ]
        }

        emit(
            [
                "status": "ok",
                "tool": "xcstrings",
                "command": "add",
                "file": catalogURL.path,
                "result": "added",
                "key": key,
                "comment": (comment as Any?) ?? NSNull(),
                "extraction_state": (extractionState as Any?) ?? NSNull(),
                "localizations": items,
                "next_steps": [
                    "./xcstrings get \(Self.shellQuote(key))",
                    "./xcstrings missing ko"
                ]
            ],
            format: format
        )
    }

    private func runDelete(parser: ArgumentParser, catalogURL: URL, format: OutputFormat) throws {
        var parser = parser
        let key = try parser.consumeRequiredPositional("key")
        try parser.ensureExhausted()

        let catalog = try XCStringsCatalog.load(from: catalogURL)
        guard let entry = catalog.strings[key] else {
            throw XCStringsError.keyNotFound(key)
        }
        let deletedLocales = entry.localizations.keys.sorted()
        var editor = try XCStringsCatalogFileEditor(url: catalogURL)
        try editor.deleteEntry(key: key)
        try editor.write(to: catalogURL)

        if format == .plain {
            print("Deleted \(key)")
            return
        }

        emit(
            [
                "status": "ok",
                "tool": "xcstrings",
                "command": "delete",
                "file": catalogURL.path,
                "result": "deleted",
                "key": key,
                "deleted_locale_count": deletedLocales.count,
                "deleted_locales": deletedLocales,
                "next_steps": [
                    "./xcstrings list --prefix \(Self.shellQuote(Self.prefixSuggestion(for: key)))",
                    "./xcstrings add \(Self.shellQuote(key)) --translation en=<value>"
                ]
            ],
            format: format
        )
    }

    private func runDeleteStale(parser: ArgumentParser, catalogURL: URL, format: OutputFormat) throws {
        var parser = parser
        let prefix = try parser.consumeOptionalValue(for: "--prefix")
        try parser.ensureExhausted()

        var editor = try XCStringsCatalogFileEditor(url: catalogURL)
        let deletedKeys = try editor.deleteEntries(
            matchingExtractionState: "stale",
            prefix: prefix
        )

        if !deletedKeys.isEmpty {
            try editor.write(to: catalogURL)
        }

        if format == .plain {
            print("Deleted \(deletedKeys.count) stale entr\(deletedKeys.count == 1 ? "y" : "ies")")
            return
        }

        emit(
            [
                "status": "ok",
                "tool": "xcstrings",
                "command": "delete-stale",
                "file": catalogURL.path,
                "result": "updated",
                "filters": [
                    "extraction_state": "stale",
                    "prefix": (prefix as Any?) ?? NSNull()
                ],
                "deleted_count": deletedKeys.count,
                "deleted_keys": deletedKeys,
                "next_steps": [
                    "./xcstrings list --extraction-state stale",
                    "./xcstrings unused"
                ]
            ],
            format: format
        )
    }

    private func runMissing(parser: ArgumentParser, catalogURL: URL, format: OutputFormat) throws {
        var parser = parser
        let locale = try parser.consumeRequiredPositional("locale")
        let prefix = try parser.consumeOptionalValue(for: "--prefix")
        let includeNonTranslatable = parser.consumeFlag("--include-non-translatable")
        try parser.ensureExhausted()

        let catalog = try XCStringsCatalog.load(from: catalogURL)
        let keys = catalog.missingKeys(
            locale: locale,
            prefix: prefix,
            includeNonTranslatable: includeNonTranslatable
        )

        if format == .plain {
            for key in keys {
                print(key)
            }
            return
        }

        let items = keys.compactMap { key -> [String: Any]? in
            guard let entry = catalog.strings[key] else { return nil }
            return [
                "key": key,
                "comment": (entry.comment as Any?) ?? NSNull(),
                "should_translate": entry.shouldTranslate,
                "source_value": (entry.localizations[catalog.sourceLanguage]?.stringUnit?.value as Any?) ?? NSNull()
            ]
        }

        emit(
            [
                "status": "ok",
                "tool": "xcstrings",
                "command": "missing",
                "file": catalogURL.path,
                "locale": locale,
                "source_language": catalog.sourceLanguage,
                "filters": [
                    "prefix": (prefix as Any?) ?? NSNull(),
                    "include_non_translatable": includeNonTranslatable
                ],
                "count": items.count,
                "items": items,
                "next_steps": missingNextSteps(keys: keys, locale: locale)
            ],
            format: format
        )
    }

    private func runUsages(parser: ArgumentParser, catalogURL: URL, format: OutputFormat) throws {
        var parser = parser
        let key = try parser.consumeRequiredPositional("key")
        let sourceRoot = try parser.consumeOptionalValue(for: "--source-root")
        let buildRoot = try parser.consumeOptionalValue(for: "--build-root")
        try parser.ensureExhausted()

        let catalog = try XCStringsCatalog.load(from: catalogURL)
        guard catalog.strings[key] != nil else {
            throw XCStringsError.keyNotFound(key)
        }

        let scanner = CatalogUsageScanner(
            sourceRoot: Self.defaultSourceRoot(for: catalogURL, override: sourceRoot),
            buildRoot: Self.optionalURL(from: buildRoot)
        )
        let report = scanner.report(for: key)

        if format == .plain {
            print("key\t\(report.key)")
            print("symbol\t\(report.symbol)")
            print("status\t\(report.isUnusedCandidate ? "unused-candidate" : "used")")
            return
        }

        emit(
            [
                "status": "ok",
                "tool": "xcstrings",
                "command": "usages",
                "file": catalogURL.path,
                "key": report.key,
                "symbol": report.symbol,
                "generated_symbol_definitions": report.generatedSymbolDefinitions,
                "symbol_usages": report.symbolUsages,
                "raw_key_usages": report.rawKeyUsages,
                "unused_candidate": report.isUnusedCandidate,
                "next_steps": [
                    "./xcstrings unused",
                    "./xcstrings get \(Self.shellQuote(key))"
                ]
            ],
            format: format
        )
    }

    private func runUnused(parser: ArgumentParser, catalogURL: URL, format: OutputFormat) throws {
        var parser = parser
        let prefix = try parser.consumeOptionalValue(for: "--prefix")
        let sourceRoot = try parser.consumeOptionalValue(for: "--source-root")
        let buildRoot = try parser.consumeOptionalValue(for: "--build-root")
        try parser.ensureExhausted()

        let catalog = try XCStringsCatalog.load(from: catalogURL)
        let keys = catalog.sortedKeys(prefix: prefix)
        let scanner = CatalogUsageScanner(
            sourceRoot: Self.defaultSourceRoot(for: catalogURL, override: sourceRoot),
            buildRoot: Self.optionalURL(from: buildRoot)
        )
        let unusedKeys = scanner.unusedKeys(keys)

        if format == .plain {
            for key in unusedKeys {
                print(key)
            }
            return
        }

        let items = unusedKeys.compactMap { key -> [String: Any]? in
            guard let entry = catalog.strings[key] else { return nil }
            return [
                "key": key,
                "comment": (entry.comment as Any?) ?? NSNull(),
                "should_translate": entry.shouldTranslate,
                "extraction_state": (entry.extractionState as Any?) ?? NSNull()
            ]
        }

        let nextSteps: [String]
        if let firstUnusedKey = unusedKeys.first {
            nextSteps = [
                "./xcstrings usages \(Self.shellQuote(firstUnusedKey))",
                "./xcstrings delete \(Self.shellQuote(firstUnusedKey))"
            ]
        } else {
            nextSteps = [
                "./xcstrings list",
                "./xcstrings missing ko"
            ]
        }

        emit(
            [
                "status": "ok",
                "tool": "xcstrings",
                "command": "unused",
                "file": catalogURL.path,
                "source_language": catalog.sourceLanguage,
                "filters": [
                    "prefix": (prefix as Any?) ?? NSNull()
                ],
                "count": items.count,
                "items": items,
                "next_steps": nextSteps
            ],
            format: format
        )
    }

    private func emit(_ payload: [String: Any], format: OutputFormat) {
        switch format {
        case .plain:
            return
        case .json:
            FileHandle.standardOutput.write(Data(Self.renderJSON(payload).utf8))
        case .llmText:
            FileHandle.standardOutput.write(Data(Self.renderText(payload).utf8))
        }
    }

    private func localizationPayload(locale: String, localization: XCStringLocalization) -> [String: Any] {
        [
            "locale": locale,
            "state": (localization.stringUnit?.state as Any?) ?? NSNull(),
            "value": (localization.stringUnit?.value as Any?) ?? NSNull()
        ]
    }

    private func listNextSteps(keys: [String], locale: String?) -> [String] {
        guard let firstKey = keys.first else {
            return [
                "./xcstrings locales",
                "./xcstrings list --prefix Common_"
            ]
        }

        if let locale {
            return [
                "./xcstrings get \(Self.shellQuote(firstKey)) --locale \(Self.shellQuote(locale))",
                "./xcstrings set \(Self.shellQuote(firstKey)) \(Self.shellQuote(locale)) '<value>'"
            ]
        }

        return [
            "./xcstrings get \(Self.shellQuote(firstKey))",
            "./xcstrings list --locale ko --state new"
        ]
    }

    private func getNextSteps(key: String, requestedLocale: String?) -> [String] {
        if let requestedLocale {
            return [
                "./xcstrings set \(Self.shellQuote(key)) \(Self.shellQuote(requestedLocale)) '<value>'",
                "./xcstrings missing \(Self.shellQuote(requestedLocale))"
            ]
        }

        return [
            "./xcstrings set \(Self.shellQuote(key)) ko '<value>'",
            "./xcstrings list --prefix \(Self.shellQuote(Self.prefixSuggestion(for: key)))"
        ]
    }

    private func missingNextSteps(keys: [String], locale: String) -> [String] {
        guard let firstKey = keys.first else {
            return [
                "./xcstrings list --locale \(Self.shellQuote(locale)) --state new",
                "./xcstrings locales"
            ]
        }

        return [
            "./xcstrings get \(Self.shellQuote(firstKey))",
            "./xcstrings set \(Self.shellQuote(firstKey)) \(Self.shellQuote(locale)) '<translation>'"
        ]
    }

    private static func parseTranslations(_ rawValues: [String]) throws -> [String: String] {
        Dictionary(uniqueKeysWithValues: try parseTranslationPairs(rawValues).map { ($0.locale, $0.value) })
    }

    private static func parseTranslationPairs(_ rawValues: [String]) throws -> [(locale: String, value: String)] {
        var pairs: [(locale: String, value: String)] = []

        for item in rawValues {
            let parts = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else {
                throw CLIError.invalidArgument("Invalid translation '\(item)'. Expected locale=value")
            }

            let locale = String(parts[0])
            let value = String(parts[1])

            guard !locale.isEmpty else {
                throw CLIError.invalidArgument("Invalid translation '\(item)'. Locale cannot be empty")
            }

            if let existingIndex = pairs.firstIndex(where: { $0.locale == locale }) {
                pairs.remove(at: existingIndex)
            }
            pairs.append((locale: locale, value: value))
        }

        return pairs
    }

    private static func resolveCatalogURL(filePath: String?) throws -> URL {
        if let filePath {
            return URL(fileURLWithPath: filePath)
        }

        throw CLIError.invalidArgument(
            "Missing required --file /absolute/path/to/Localizable.xcstrings"
        )
    }

    private static func resolveOutputFormat(parser: inout ArgumentParser) throws -> OutputFormat {
        guard let raw = try parser.consumeOptionalValue(for: "--format") else {
            return .llmText
        }

        guard let format = OutputFormat(rawValue: raw) else {
            throw CLIError.invalidArgument(
                "Unknown output format '\(raw)'. Supported values: \(OutputFormat.allCases.map(\.rawValue).joined(separator: ", "))"
            )
        }

        return format
    }

    private static func optionalURL(from path: String?) -> URL? {
        guard let path, !path.isEmpty else {
            return nil
        }

        return URL(fileURLWithPath: path)
    }

    private static func defaultSourceRoot(for catalogURL: URL, override: String?) -> URL {
        if let override, !override.isEmpty {
            return URL(fileURLWithPath: override)
        }

        return catalogURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private static func isHelpRequest(arguments: [String]) -> Bool {
        if arguments.isEmpty || arguments.contains("--help") || arguments.contains("-h") {
            return true
        }

        let positionals = positionalArguments(from: arguments)
        return positionals.first == "help"
    }

    private static func helpCommand(from arguments: [String]) -> String? {
        let positionals = positionalArguments(from: arguments)

        if positionals.first == "help" {
            return positionals.dropFirst().first
        }

        if arguments.contains("--help") || arguments.contains("-h"),
           let first = positionals.first,
           supportedCommands.contains(first) {
            return first
        }

        return nil
    }

    private static func positionalArguments(from arguments: [String]) -> [String] {
        var positionals: [String] = []
        var index = 0

        while index < arguments.count {
            let argument = arguments[index]
            if ["--file", "--format"].contains(argument) {
                index += 2
                continue
            }

            if argument.hasPrefix("--") {
                index += 1
                continue
            }

            positionals.append(argument)
            index += 1
        }

        return positionals
    }

    private static func prefixSuggestion(for key: String) -> String {
        if let range = key.range(of: "_") {
            return String(key[..<range.upperBound])
        }

        return key
    }

    private static func shellQuote(_ value: String) -> String {
        let safePattern = #"^[A-Za-z0-9_./:%@-]+$"#
        if value.range(of: safePattern, options: .regularExpression) != nil {
            return value
        }

        return "'\(value.replacingOccurrences(of: "'", with: "'\"'\"'"))'"
    }

    private static func renderHelp(format: OutputFormat, command: String?) -> String {
        switch format {
        case .plain:
            return plainHelp(command: command)
        case .json:
            return renderJSON(helpPayload(command: command))
        case .llmText:
            return renderText(helpPayload(command: command))
        }
    }

    private static func helpPayload(command: String?) -> [String: Any] {
        let commands = commandHelpEntries().filter { entry in
            guard let command else { return true }
            return (entry["name"] as? String) == command
        }

        return [
            "status": "ok",
            "tool": "xcstrings",
            "command": "help",
            "output_format_default": OutputFormat.llmText.rawValue,
            "available_formats": OutputFormat.allCases.map(\.rawValue),
            "summary": "Edit and inspect Localizable.xcstrings with outputs designed for LLM follow-up actions.",
            "notes": [
                "Default output is structured text with stable field names.",
                "--file /absolute/path/to/Localizable.xcstrings is required.",
                "Use --format json for machine parsing or --format plain for compact shell-friendly output.",
                "set, add, delete, and delete-stale update only affected entries in place instead of sorting the entire catalog.",
                "missing excludes shouldTranslate:false entries unless --include-non-translatable is passed."
            ],
            "commands": commands,
            "common_workflows": [
                [
                    "name": "Find untranslated Korean keys",
                    "command": "./xcstrings --file /absolute/path/to/Localizable.xcstrings missing ko"
                ],
                [
                    "name": "Inspect one key before editing",
                    "command": "./xcstrings --file /absolute/path/to/Localizable.xcstrings get Camera_Front"
                ],
                [
                    "name": "Update one localization",
                    "command": "./xcstrings --file /absolute/path/to/Localizable.xcstrings set Camera_Front ko 전면"
                ],
                [
                    "name": "Get machine-readable output",
                    "command": "./xcstrings --file /absolute/path/to/Localizable.xcstrings --format json get Camera_Front"
                ]
            ]
        ]
    }

    private static func commandHelpEntries() -> [[String: Any]] {
        [
            [
                "name": "list",
                "usage": "xcstrings --file PATH [--format FORMAT] list [--prefix PREFIX] [--locale LOCALE] [--state STATE] [--extraction-state STATE]",
                "purpose": "List keys, or key/value pairs when a locale is provided.",
                "examples": [
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings list --prefix Camera_",
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings list --locale ko --state translated",
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings list --extraction-state stale"
                ]
            ],
            [
                "name": "locales",
                "usage": "xcstrings --file PATH [--format FORMAT] locales",
                "purpose": "Show all locales present in the catalog.",
                "examples": [
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings locales"
                ]
            ],
            [
                "name": "get",
                "usage": "xcstrings --file PATH [--format FORMAT] get KEY [--locale LOCALE]",
                "purpose": "Inspect one key with comments, states, and localized values.",
                "examples": [
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings get Camera_Front",
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings get Camera_Front --locale ko"
                ]
            ],
            [
                "name": "set",
                "usage": "xcstrings --file PATH [--format FORMAT] set KEY LOCALE VALUE [--state STATE] [--no-create]",
                "purpose": "Set one localized value and optionally control its stringUnit.state.",
                "examples": [
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings set Camera_Front ko 전면",
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings set Browse ko 탐색 --state translated"
                ]
            ],
            [
                "name": "add",
                "usage": "xcstrings --file PATH [--format FORMAT] add KEY --translation LOCALE=VALUE [--translation LOCALE=VALUE ...] [--comment TEXT] [--extraction-state STATE] [--state STATE]",
                "purpose": "Add a new key with one or more locale translations.",
                "examples": [
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings add Common_Hello --translation en=Hello --translation ko=안녕하세요",
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings add Browse --translation en=Browse --comment 'Files title'"
                ]
            ],
            [
                "name": "delete",
                "usage": "xcstrings --file PATH [--format FORMAT] delete KEY",
                "purpose": "Delete one key from the catalog.",
                "examples": [
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings delete Common_Hello"
                ]
            ],
            [
                "name": "delete-stale",
                "usage": "xcstrings --file PATH [--format FORMAT] delete-stale [--prefix PREFIX]",
                "purpose": "Delete entries marked with entry-level extractionState: stale.",
                "examples": [
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings delete-stale",
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings delete-stale --prefix Camera_"
                ]
            ],
            [
                "name": "missing",
                "usage": "xcstrings --file PATH [--format FORMAT] missing LOCALE [--prefix PREFIX] [--include-non-translatable]",
                "purpose": "Show keys with no value or an empty value for the requested locale.",
                "examples": [
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings missing ko",
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings missing ko --include-non-translatable"
                ]
            ],
            [
                "name": "usages",
                "usage": "xcstrings --file PATH [--format FORMAT] usages KEY [--source-root PATH] [--build-root PATH]",
                "purpose": "Inspect whether a key is referenced by generated symbols or raw key strings in source files.",
                "examples": [
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings usages CONNECT_SERVER_FILL_MOCK_SERVER",
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings usages SETTINGS_SERVER_URL --source-root /repo --build-root /DerivedData/App"
                ]
            ],
            [
                "name": "unused",
                "usage": "xcstrings --file PATH [--format FORMAT] unused [--prefix PREFIX] [--source-root PATH] [--build-root PATH]",
                "purpose": "List keys with no generated symbol usage and no raw key usage in source files.",
                "examples": [
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings unused",
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings unused --prefix CONNECT_"
                ]
            ]
        ]
    }

    private static func plainHelp(command: String?) -> String {
        let header = "xcstrings: edit and inspect Localizable.xcstrings\n"
        let formatLine = "Default output format is llm-text. Use --format json or --format plain to override.\n\n"

        guard let command else {
            return header + formatLine + """
            Usage:
              xcstrings --file PATH [--format FORMAT] list [--prefix PREFIX] [--locale LOCALE] [--state STATE] [--extraction-state STATE]
              xcstrings --file PATH [--format FORMAT] locales
              xcstrings --file PATH [--format FORMAT] get KEY [--locale LOCALE]
              xcstrings --file PATH [--format FORMAT] set KEY LOCALE VALUE [--state STATE] [--no-create]
              xcstrings --file PATH [--format FORMAT] add KEY --translation LOCALE=VALUE [--translation LOCALE=VALUE ...] [--comment TEXT] [--extraction-state STATE] [--state STATE]
              xcstrings --file PATH [--format FORMAT] delete KEY
              xcstrings --file PATH [--format FORMAT] delete-stale [--prefix PREFIX]
              xcstrings --file PATH [--format FORMAT] missing LOCALE [--prefix PREFIX] [--include-non-translatable]
              xcstrings --file PATH [--format FORMAT] usages KEY [--source-root PATH] [--build-root PATH]
              xcstrings --file PATH [--format FORMAT] unused [--prefix PREFIX] [--source-root PATH] [--build-root PATH]

            Examples:
              ./xcstrings --file /absolute/path/to/Localizable.xcstrings missing ko
              ./xcstrings --file /absolute/path/to/Localizable.xcstrings get Camera_Front
              ./xcstrings --file /absolute/path/to/Localizable.xcstrings --format json list --locale ko --state translated
              ./xcstrings --file /absolute/path/to/Localizable.xcstrings list --extraction-state stale
              ./xcstrings --file /absolute/path/to/Localizable.xcstrings delete-stale
              ./xcstrings --file /absolute/path/to/Localizable.xcstrings usages CONNECT_SERVER_FILL_MOCK_SERVER
            """
        }

        let matching = commandHelpEntries().first { ($0["name"] as? String) == command }
        guard let matching else {
            return header + formatLine + "Unknown command: \(command)\n"
        }

        let usage = matching["usage"] as? String ?? ""
        let purpose = matching["purpose"] as? String ?? ""
        let examples = matching["examples"] as? [String] ?? []

        return header + formatLine + """
        Command: \(command)
        Purpose: \(purpose)
        Usage: \(usage)

        Examples:
        \(examples.map { "  \($0)" }.joined(separator: "\n"))
        """
    }

    private static func renderText(_ payload: [String: Any]) -> String {
        renderTextObject(payload, indent: 0) + "\n"
    }

    private static func renderTextObject(_ object: [String: Any], indent: Int) -> String {
        let prefix = String(repeating: " ", count: indent)
        return object.keys.sorted().map { key in
            let value = object[key] ?? NSNull()
            if isScalar(value) {
                return "\(prefix)\(key): \(textScalar(value))"
            } else {
                return "\(prefix)\(key):\n\(renderTextValue(value, indent: indent + 2))"
            }
        }.joined(separator: "\n")
    }

    private static func renderTextArray(_ array: [Any], indent: Int) -> String {
        let prefix = String(repeating: " ", count: indent)
        guard !array.isEmpty else {
            return "\(prefix)[]"
        }

        return array.map { item in
            if isScalar(item) {
                return "\(prefix)- \(textScalar(item))"
            }

            let nested = renderTextValue(item, indent: indent + 2)
            return "\(prefix)-\n\(nested)"
        }.joined(separator: "\n")
    }

    private static func renderTextValue(_ value: Any, indent: Int) -> String {
        if let object = value as? [String: Any] {
            return renderTextObject(object, indent: indent)
        }

        if let array = value as? [Any] {
            return renderTextArray(array, indent: indent)
        }

        return String(repeating: " ", count: indent) + textScalar(value)
    }

    private static func isScalar(_ value: Any) -> Bool {
        !(value is [String: Any]) && !(value is [Any])
    }

    private static func textScalar(_ value: Any) -> String {
        switch value {
        case is NSNull:
            return "null"
        case let string as String:
            return quote(string)
        case let bool as Bool:
            return bool ? "true" : "false"
        case let number as NSNumber:
            return number.stringValue
        default:
            return quote(String(describing: value))
        }
    }

    private static func quote(_ string: String) -> String {
        var escaped = string.replacingOccurrences(of: "\\", with: "\\\\")
        escaped = escaped.replacingOccurrences(of: "\"", with: "\\\"")
        escaped = escaped.replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }

    private static func renderJSON(_ payload: [String: Any]) -> String {
        let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        return (data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}") + "\n"
    }

    private static let supportedCommands: Set<String> = [
        "list",
        "locales",
        "get",
        "set",
        "add",
        "delete",
        "delete-stale",
        "missing",
        "usages",
        "unused"
    ]
}

private struct ArgumentParser {
    private var positionals: [String]
    private var options: [String: [String]]
    private var flags: Set<String>

    init(arguments: [String]) {
        var positionals: [String] = []
        var options: [String: [String]] = [:]
        var flags: Set<String> = []

        var index = 0
        while index < arguments.count {
            let argument = arguments[index]

            if argument == "--" {
                if index + 1 < arguments.count {
                    positionals.append(contentsOf: arguments[(index + 1)...])
                }
                break
            }

            if argument.hasPrefix("--") {
                if index + 1 < arguments.count, !arguments[index + 1].hasPrefix("--") {
                    options[argument, default: []].append(arguments[index + 1])
                    index += 2
                } else {
                    flags.insert(argument)
                    index += 1
                }
            } else {
                positionals.append(argument)
                index += 1
            }
        }

        self.positionals = positionals
        self.options = options
        self.flags = flags
    }

    mutating func consumeRequiredPositional(_ name: String) throws -> String {
        guard !positionals.isEmpty else {
            throw CLIError.invalidArgument("Missing required argument '\(name)'.")
        }
        return positionals.removeFirst()
    }

    mutating func consumeOptionalValue(for option: String) throws -> String? {
        guard let values = options.removeValue(forKey: option) else {
            return nil
        }

        guard values.count == 1, let value = values.first else {
            throw CLIError.invalidArgument("Option '\(option)' must be passed exactly once")
        }

        return value
    }

    mutating func consumeRepeatedValues(for option: String) throws -> [String] {
        options.removeValue(forKey: option) ?? []
    }

    mutating func consumeFlag(_ option: String) -> Bool {
        flags.remove(option) != nil
    }

    mutating func ensureExhausted() throws {
        if let remaining = positionals.first {
            throw CLIError.invalidArgument("Unexpected argument '\(remaining)'")
        }

        if let remaining = options.keys.sorted().first {
            throw CLIError.invalidArgument("Unexpected option '\(remaining)'")
        }

        if let remaining = flags.sorted().first {
            throw CLIError.invalidArgument("Unexpected flag '\(remaining)'")
        }
    }
}

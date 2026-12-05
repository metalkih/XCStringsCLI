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
    private let outputHandler: (String) -> Void

    public init() {
        self.outputHandler = { text in
            FileHandle.standardOutput.write(Data(text.utf8))
        }
    }

    init(outputHandler: @escaping (String) -> Void) {
        self.outputHandler = outputHandler
    }

    public func run(arguments: [String]) throws {
        var parser = ArgumentParser(arguments: arguments)
        let format = try Self.resolveOutputFormat(parser: &parser)

        if Self.isHelpRequest(arguments: arguments) {
            let command = Self.helpCommand(from: arguments)
            writeOutput(Self.renderHelp(format: format, command: command))
            return
        }

        let filePath = try parser.consumeOptionalValue(for: "--file")
        let catalogURL = try Self.resolveCatalogURL(filePath: filePath)
        let command = try parser.consumeRequiredPositional("command")

        switch command {
        case "list":
            try runList(parser: parser, catalogURL: catalogURL, format: format)
        case "locales":
            try runLocales(parser: parser, catalogURL: catalogURL, format: format)
        case "get":
            try runGet(parser: parser, catalogURL: catalogURL, format: format)
        case "set":
            try runSet(parser: parser, catalogURL: catalogURL, format: format)
        case "add":
            try runAdd(parser: parser, catalogURL: catalogURL, format: format)
        case "rename":
            try runRename(parser: parser, catalogURL: catalogURL, format: format)
        case "sort":
            try runSort(parser: parser, catalogURL: catalogURL, format: format)
        case "delete":
            try runDelete(parser: parser, catalogURL: catalogURL, format: format)
        case "delete-stale":
            try runDeleteStale(parser: parser, catalogURL: catalogURL, format: format)
        case "delete-unused":
            try runDeleteUnused(parser: parser, catalogURL: catalogURL, format: format)
        case "promote-manual":
            try runPromoteManual(parser: parser, catalogURL: catalogURL, format: format)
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
                    writeLine("\(key)\t\(printableValue)")
                }
            } else {
                for key in keys {
                    writeLine(key)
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

    private func runLocales(parser: ArgumentParser, catalogURL: URL, format: OutputFormat) throws {
        var parser = parser
        try parser.ensureExhausted()

        let catalog = try XCStringsCatalog.load(from: catalogURL)

        if format == .plain {
            for locale in catalog.locales {
                writeLine(locale)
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
                writeLine(try catalog.value(for: key, locale: locale))
            } else {
                let values = try catalog.values(for: key)
                for localeKey in catalog.locales {
                    if let value = values[localeKey] {
                        writeLine("\(localeKey): \(value)")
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
            writeLine("Updated \(key) [\(locale)]")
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
            writeLine("Added \(key)")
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

    private func runRename(parser: ArgumentParser, catalogURL: URL, format: OutputFormat) throws {
        var parser = parser
        let oldKey = try parser.consumeRequiredPositional("old-key")
        let newKey = try parser.consumeRequiredPositional("new-key")
        let dryRun = parser.consumeFlag("--dry-run")
        try parser.ensureExhausted()

        guard oldKey != newKey else {
            throw CLIError.invalidArgument("Old key and new key must be different")
        }

        var editor = try XCStringsCatalogFileEditor(url: catalogURL)
        let result = try editor.renameEntry(from: oldKey, to: newKey)
        if !dryRun {
            try editor.write(to: catalogURL)
        }

        if format == .plain {
            if dryRun {
                writeLine("would-rename\t\(oldKey)\t\(newKey)")
            } else {
                writeLine("Renamed \(oldKey) -> \(newKey)")
            }
            return
        }

        let fileArg = "--file \(Self.shellQuote(catalogURL.path))"
        let nextSteps: [String]
        if dryRun {
            nextSteps = [
                "./xcstrings \(fileArg) rename \(Self.shellQuote(oldKey)) \(Self.shellQuote(newKey))",
                "./xcstrings \(fileArg) get \(Self.shellQuote(oldKey))"
            ]
        } else {
            nextSteps = [
                "./xcstrings \(fileArg) get \(Self.shellQuote(newKey))",
                "./xcstrings \(fileArg) usages \(Self.shellQuote(newKey))"
            ]
        }

        emit(
            [
                "status": "ok",
                "tool": "xcstrings",
                "command": "rename",
                "file": catalogURL.path,
                "dry_run": dryRun,
                "result": dryRun ? "dry_run" : "renamed",
                "old_key": result.oldKey,
                "new_key": result.newKey,
                "repositioned": result.repositioned,
                "next_steps": nextSteps
            ],
            format: format
        )
    }

    private func runSort(parser: ArgumentParser, catalogURL: URL, format: OutputFormat) throws {
        var parser = parser
        let dryRun = parser.consumeFlag("--dry-run")
        try parser.ensureExhausted()

        var editor = try XCStringsCatalogFileEditor(url: catalogURL)
        let result = try editor.sortEntries()
        if !dryRun && !result.wasAlreadySorted {
            try editor.write(to: catalogURL)
        }

        if format == .plain {
            if result.wasAlreadySorted {
                writeLine("Catalog is already sorted (\(result.keyCount) keys)")
            } else if dryRun {
                writeLine("Would sort \(result.keyCount) keys (\(result.movedKeys.count) moved) (dry-run)")
            } else {
                writeLine("Sorted \(result.keyCount) keys (\(result.movedKeys.count) moved)")
            }
            return
        }

        let fileArg = "--file \(Self.shellQuote(catalogURL.path))"
        let nextSteps: [String]
        if dryRun && !result.wasAlreadySorted {
            nextSteps = [
                "./xcstrings \(fileArg) sort",
                "./xcstrings \(fileArg) list"
            ]
        } else {
            nextSteps = [
                "./xcstrings \(fileArg) list",
                "./xcstrings \(fileArg) unused --extraction-state manual"
            ]
        }

        emit(
            [
                "status": "ok",
                "tool": "xcstrings",
                "command": "sort",
                "file": catalogURL.path,
                "dry_run": dryRun,
                "result": result.wasAlreadySorted ? "no_changes" : (dryRun ? "dry_run" : "sorted"),
                "already_sorted": result.wasAlreadySorted,
                "key_count": result.keyCount,
                "moved_count": result.movedKeys.count,
                "moved_keys": result.movedKeys,
                "next_steps": nextSteps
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
            writeLine("Deleted \(key)")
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
            writeLine("Deleted \(deletedKeys.count) stale entr\(deletedKeys.count == 1 ? "y" : "ies")")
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

    private func runDeleteUnused(parser: ArgumentParser, catalogURL: URL, format: OutputFormat) throws {
        var parser = parser
        let prefix = try parser.consumeOptionalValue(for: "--prefix")
        let extractionState = try parser.consumeOptionalValue(for: "--extraction-state") ?? "manual"
        let sourceRoot = try parser.consumeOptionalValue(for: "--source-root")
        let buildRoot = try parser.consumeOptionalValue(for: "--build-root")
        let dryRun = parser.consumeFlag("--dry-run")
        try parser.ensureExhausted()

        let catalog = try XCStringsCatalog.load(from: catalogURL)
        let candidateKeys = catalog.sortedKeys(prefix: prefix, extractionState: extractionState)
        let resolvedSourceRoot = try Self.resolveSourceRoot(for: catalogURL, override: sourceRoot)
        let resolvedBuildRoot = try Self.resolveBuildRoot(override: buildRoot)
        let scanner = CatalogUsageScanner(
            sourceRoot: resolvedSourceRoot,
            buildRoot: resolvedBuildRoot,
            tableName: Self.tableName(for: catalogURL)
        )

        let unusedReports = candidateKeys
            .map { scanner.report(for: $0) }
            .filter(\.isUnusedCandidate)
        let targetKeys = unusedReports.map(\.key)

        if !dryRun && !targetKeys.isEmpty {
            var editor = try XCStringsCatalogFileEditor(url: catalogURL)
            try editor.deleteEntries(keys: Set(targetKeys))
            try editor.write(to: catalogURL)
        }

        if format == .plain {
            if dryRun {
                if targetKeys.isEmpty {
                    writeLine("No unused keys to delete (dry-run)")
                } else {
                    for key in targetKeys {
                        writeLine("would-delete\t\(key)")
                    }
                }
            } else {
                writeLine("Deleted \(targetKeys.count) unused entr\(targetKeys.count == 1 ? "y" : "ies")")
            }
            return
        }

        let items = unusedReports.compactMap { report -> [String: Any]? in
            guard let entry = catalog.strings[report.key] else { return nil }
            return [
                "key": report.key,
                "extraction_state": (entry.extractionState as Any?) ?? NSNull(),
                "symbol": report.symbol.isEmpty ? NSNull() : report.symbol
            ]
        }

        emit(
            [
                "status": "ok",
                "tool": "xcstrings",
                "command": "delete-unused",
                "file": catalogURL.path,
                "dry_run": dryRun,
                "result": dryRun ? "dry_run" : (targetKeys.isEmpty ? "no_changes" : "updated"),
                "filters": [
                    "extraction_state": extractionState,
                    "prefix": (prefix as Any?) ?? NSNull(),
                    "source_root": resolvedSourceRoot.path,
                    "build_root": (resolvedBuildRoot?.path as Any?) ?? NSNull()
                ],
                "scanned_count": candidateKeys.count,
                "deleted_count": targetKeys.count,
                "deleted_keys": targetKeys,
                "items": items,
                "next_steps": deleteUnusedNextSteps(
                    catalogURL: catalogURL,
                    extractionState: extractionState,
                    prefix: prefix,
                    sourceRoot: sourceRoot,
                    buildRoot: buildRoot,
                    dryRun: dryRun,
                    deletedCount: targetKeys.count
                )
            ],
            format: format
        )
    }

    private func runPromoteManual(parser: ArgumentParser, catalogURL: URL, format: OutputFormat) throws {
        var parser = parser
        let key = parser.consumeOptionalPositional()
        let prefix = try parser.consumeOptionalValue(for: "--prefix")
        let includeStale = parser.consumeFlag("--include-stale")
        let includeNonSymbol = parser.consumeFlag("--include-non-symbol")
        let dryRun = parser.consumeFlag("--dry-run")
        try parser.ensureExhausted()

        if key != nil && prefix != nil {
            throw CLIError.invalidArgument("Cannot combine positional KEY with --prefix")
        }

        let catalog = try XCStringsCatalog.load(from: catalogURL)
        let candidateKeys: [String]
        if let key {
            guard catalog.strings[key] != nil else {
                throw XCStringsError.keyNotFound(key)
            }
            candidateKeys = [key]
        } else {
            candidateKeys = catalog.sortedKeys(prefix: prefix)
        }

        struct PromoteCandidate {
            let key: String
            let previousExtractionState: String?
            let predictedSymbol: String?
            let removedGeneratesSymbolFalse: Bool
        }

        struct SkippedCandidate {
            let key: String
            let extractionState: String?
            let reason: String
        }

        var toPromote: [PromoteCandidate] = []
        var skipped: [SkippedCandidate] = []

        for candidateKey in candidateKeys {
            guard let entry = catalog.strings[candidateKey] else { continue }

            if !entry.isPromotableToManual(includeStale: includeStale) {
                if key != nil {
                    let reason: String
                    switch entry.extractionState {
                    case "manual":
                        reason = "already_manual"
                    case "stale":
                        reason = "stale_excluded"
                    default:
                        reason = "unsupported_extraction_state"
                    }
                    skipped.append(
                        SkippedCandidate(
                            key: candidateKey,
                            extractionState: entry.extractionState,
                            reason: reason
                        )
                    )
                }
                continue
            }

            let predicted = CatalogUsageScanner.predictedSymbol(for: candidateKey)
            if predicted == nil && !includeNonSymbol {
                skipped.append(
                    SkippedCandidate(
                        key: candidateKey,
                        extractionState: entry.extractionState,
                        reason: "non_symbol"
                    )
                )
                continue
            }

            toPromote.append(
                PromoteCandidate(
                    key: candidateKey,
                    previousExtractionState: entry.extractionState,
                    predictedSymbol: predicted,
                    removedGeneratesSymbolFalse: !entry.generatesSymbol
                )
            )
        }

        if !dryRun && !toPromote.isEmpty {
            var editor = try XCStringsCatalogFileEditor(url: catalogURL)
            try editor.promoteEntriesToManual(keys: Set(toPromote.map(\.key)))
            try editor.write(to: catalogURL)
        }

        if format == .plain {
            for item in toPromote {
                let status = dryRun ? "would-promote" : "promoted"
                writeLine("\(status)\t\(item.key)\t\(item.predictedSymbol ?? "-")")
            }
            for item in skipped {
                writeLine("skipped\t\(item.key)\t\(item.reason)")
            }
            if toPromote.isEmpty && skipped.isEmpty {
                writeLine(dryRun ? "No keys to promote (dry-run)" : "No keys promoted")
            }
            return
        }

        let promotedPayload = toPromote.map { item -> [String: Any] in
            [
                "key": item.key,
                "previous_extraction_state": (item.previousExtractionState as Any?) ?? NSNull(),
                "extraction_state": "manual",
                "predicted_symbol": (item.predictedSymbol as Any?) ?? NSNull(),
                "removed_generates_symbol_false": item.removedGeneratesSymbolFalse
            ]
        }

        let skippedPayload = skipped.map { item -> [String: Any] in
            [
                "key": item.key,
                "extraction_state": (item.extractionState as Any?) ?? NSNull(),
                "reason": item.reason
            ]
        }

        emit(
            [
                "status": "ok",
                "tool": "xcstrings",
                "command": "promote-manual",
                "file": catalogURL.path,
                "dry_run": dryRun,
                "result": dryRun ? "dry_run" : (toPromote.isEmpty ? "no_changes" : "updated"),
                "filters": [
                    "key": (key as Any?) ?? NSNull(),
                    "prefix": (prefix as Any?) ?? NSNull(),
                    "include_stale": includeStale,
                    "include_non_symbol": includeNonSymbol
                ],
                "promoted_count": promotedPayload.count,
                "promoted": promotedPayload,
                "skipped_count": skippedPayload.count,
                "skipped": skippedPayload,
                "next_steps": promoteManualNextSteps(
                    catalogURL: catalogURL,
                    key: key,
                    prefix: prefix,
                    includeStale: includeStale,
                    includeNonSymbol: includeNonSymbol,
                    dryRun: dryRun,
                    promotedCount: toPromote.count
                )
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
                writeLine(key)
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

        let resolvedSourceRoot = try Self.resolveSourceRoot(for: catalogURL, override: sourceRoot)
        let resolvedBuildRoot = try Self.resolveBuildRoot(override: buildRoot)
        let scanner = CatalogUsageScanner(
            sourceRoot: resolvedSourceRoot,
            buildRoot: resolvedBuildRoot,
            tableName: Self.tableName(for: catalogURL)
        )
        let report = scanner.report(for: key)

        if format == .plain {
            writeLine("key\t\(report.key)")
            writeLine("symbol\t\(report.symbol)")
            writeLine("status\t\(report.isUnusedCandidate ? "unused-candidate" : "used")")
            return
        }

        let fileArg = "--file \(Self.shellQuote(catalogURL.path))"
        var unusedHint = "./xcstrings \(fileArg) unused"
        if let sourceRoot, !sourceRoot.isEmpty {
            unusedHint += " --source-root \(Self.shellQuote(sourceRoot))"
        }
        if let buildRoot, !buildRoot.isEmpty {
            unusedHint += " --build-root \(Self.shellQuote(buildRoot))"
        }

        emit(
            [
                "status": "ok",
                "tool": "xcstrings",
                "command": "usages",
                "file": catalogURL.path,
                "key": report.key,
                "symbol": report.symbol,
                "symbol_kind": (report.symbolKind?.rawValue as Any?) ?? NSNull(),
                "generated_symbol_definitions": report.generatedSymbolDefinitions,
                "symbol_usages": report.symbolUsages,
                "raw_key_usages": report.rawKeyUsages,
                "unused_candidate": report.isUnusedCandidate,
                "next_steps": [
                    unusedHint,
                    "./xcstrings \(fileArg) get \(Self.shellQuote(key))"
                ]
            ],
            format: format
        )
    }

    private func runUnused(parser: ArgumentParser, catalogURL: URL, format: OutputFormat) throws {
        var parser = parser
        let prefix = try parser.consumeOptionalValue(for: "--prefix")
        let extractionState = try parser.consumeOptionalValue(for: "--extraction-state")
        let sourceRoot = try parser.consumeOptionalValue(for: "--source-root")
        let buildRoot = try parser.consumeOptionalValue(for: "--build-root")
        try parser.ensureExhausted()

        let catalog = try XCStringsCatalog.load(from: catalogURL)
        let keys = catalog.sortedKeys(prefix: prefix, extractionState: extractionState)
        let resolvedSourceRoot = try Self.resolveSourceRoot(for: catalogURL, override: sourceRoot)
        let resolvedBuildRoot = try Self.resolveBuildRoot(override: buildRoot)
        let scanner = CatalogUsageScanner(
            sourceRoot: resolvedSourceRoot,
            buildRoot: resolvedBuildRoot,
            tableName: Self.tableName(for: catalogURL)
        )
        let unusedReports = keys
            .map { scanner.report(for: $0) }
            .filter(\.isUnusedCandidate)
        let unusedKeys = unusedReports.map(\.key)

        if format == .plain {
            for key in unusedKeys {
                writeLine(key)
            }
            return
        }

        let items = unusedReports.compactMap { report -> [String: Any]? in
            guard let entry = catalog.strings[report.key] else { return nil }
            return [
                "key": report.key,
                "comment": (entry.comment as Any?) ?? NSNull(),
                "should_translate": entry.shouldTranslate,
                "extraction_state": (entry.extractionState as Any?) ?? NSNull(),
                "symbol": report.symbol.isEmpty ? NSNull() : report.symbol
            ]
        }

        let fileArg = "--file \(Self.shellQuote(catalogURL.path))"
        let nextSteps: [String]
        if let firstUnusedKey = unusedKeys.first {
            var usagesParts = ["./xcstrings", fileArg, "usages", Self.shellQuote(firstUnusedKey)]
            var deleteParts = ["./xcstrings", fileArg, "delete-unused"]
            if let prefix {
                deleteParts.append("--prefix \(Self.shellQuote(prefix))")
            }
            if let extractionState {
                deleteParts.append("--extraction-state \(Self.shellQuote(extractionState))")
            }
            if let sourceRoot, !sourceRoot.isEmpty {
                let flag = "--source-root \(Self.shellQuote(sourceRoot))"
                usagesParts.append(flag)
                deleteParts.append(flag)
            }
            if let buildRoot, !buildRoot.isEmpty {
                let flag = "--build-root \(Self.shellQuote(buildRoot))"
                usagesParts.append(flag)
                deleteParts.append(flag)
            }
            deleteParts.append("--dry-run")
            nextSteps = [
                usagesParts.joined(separator: " "),
                deleteParts.joined(separator: " ")
            ]
        } else {
            nextSteps = [
                "./xcstrings \(fileArg) list",
                "./xcstrings \(fileArg) missing ko"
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
                    "prefix": (prefix as Any?) ?? NSNull(),
                    "extraction_state": (extractionState as Any?) ?? NSNull()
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
            writeOutput(Self.renderJSON(payload))
        case .llmText:
            writeOutput(Self.renderText(payload))
        }
    }

    private func writeOutput(_ text: String) {
        outputHandler(text)
    }

    private func writeLine(_ line: String) {
        outputHandler(line + "\n")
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

    private func promoteManualNextSteps(
        catalogURL: URL,
        key: String?,
        prefix: String?,
        includeStale: Bool,
        includeNonSymbol: Bool,
        dryRun: Bool,
        promotedCount: Int
    ) -> [String] {
        let fileArg = "--file \(Self.shellQuote(catalogURL.path))"
        if dryRun && promotedCount > 0 {
            var parts = ["./xcstrings", fileArg, "promote-manual"]
            if let key {
                parts.append(Self.shellQuote(key))
            }
            if let prefix {
                parts.append("--prefix \(Self.shellQuote(prefix))")
            }
            if includeStale {
                parts.append("--include-stale")
            }
            if includeNonSymbol {
                parts.append("--include-non-symbol")
            }
            return [
                parts.joined(separator: " "),
                "./xcstrings \(fileArg) list --extraction-state manual"
            ]
        }

        return [
            "./xcstrings \(fileArg) list --extraction-state manual",
            "./xcstrings \(fileArg) unused --extraction-state manual"
        ]
    }

    private func deleteUnusedNextSteps(
        catalogURL: URL,
        extractionState: String,
        prefix: String?,
        sourceRoot: String?,
        buildRoot: String?,
        dryRun: Bool,
        deletedCount: Int
    ) -> [String] {
        let fileArg = "--file \(Self.shellQuote(catalogURL.path))"
        var scopeFlags: [String] = []
        if let sourceRoot, !sourceRoot.isEmpty {
            scopeFlags.append("--source-root \(Self.shellQuote(sourceRoot))")
        }
        if let buildRoot, !buildRoot.isEmpty {
            scopeFlags.append("--build-root \(Self.shellQuote(buildRoot))")
        }

        var unusedCommand = ["./xcstrings", fileArg, "unused", "--extraction-state", Self.shellQuote(extractionState)]
        if let prefix {
            unusedCommand.append("--prefix \(Self.shellQuote(prefix))")
        }
        unusedCommand.append(contentsOf: scopeFlags)

        if dryRun && deletedCount > 0 {
            var parts = ["./xcstrings", fileArg, "delete-unused"]
            if extractionState != "manual" {
                parts.append("--extraction-state \(Self.shellQuote(extractionState))")
            }
            if let prefix {
                parts.append("--prefix \(Self.shellQuote(prefix))")
            }
            parts.append(contentsOf: scopeFlags)
            return [
                parts.joined(separator: " "),
                unusedCommand.joined(separator: " ")
            ]
        }

        return [
            unusedCommand.joined(separator: " "),
            "./xcstrings \(fileArg) list --extraction-state manual"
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

    private static func resolveSourceRoot(for catalogURL: URL, override: String?) throws -> URL {
        if let override, !override.isEmpty {
            let url = URL(fileURLWithPath: override)
            guard isExistingDirectory(url) else {
                throw CLIError.invalidArgument("Source root directory does not exist: \(override)")
            }
            return url
        }

        let fallback = catalogURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        guard isExistingDirectory(fallback) else {
            throw CLIError.invalidArgument(
                "Default source root directory does not exist: \(fallback.path). Pass --source-root PATH explicitly."
            )
        }
        return fallback
    }

    private static func resolveBuildRoot(override: String?) throws -> URL? {
        guard let override, !override.isEmpty else {
            return nil
        }

        let url = URL(fileURLWithPath: override)
        guard isExistingDirectory(url) else {
            throw CLIError.invalidArgument("Build root directory does not exist: \(override)")
        }
        return url
    }

    private static func isExistingDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    private static func tableName(for catalogURL: URL) -> String? {
        let name = catalogURL.deletingPathExtension().lastPathComponent
        return name.isEmpty ? nil : name
    }

    private static func isHelpRequest(arguments: [String]) -> Bool {
        if arguments.isEmpty {
            return true
        }

        let scan = scanHelpArguments(arguments)
        if scan.hasHelpFlag {
            return true
        }

        return scan.positionals.first == "help"
    }

    private static func helpCommand(from arguments: [String]) -> String? {
        let scan = scanHelpArguments(arguments)

        if scan.positionals.first == "help" {
            return scan.positionals.dropFirst().first
        }

        if scan.hasHelpFlag,
           let first = scan.positionals.first,
           supportedCommands.contains(first) {
            return first
        }

        return nil
    }

    private static func scanHelpArguments(_ arguments: [String]) -> (hasHelpFlag: Bool, positionals: [String]) {
        var hasHelpFlag = false
        var positionals: [String] = []
        var index = 0

        while index < arguments.count {
            let argument = arguments[index]
            if argument == "--" {
                if index + 1 < arguments.count {
                    positionals.append(contentsOf: arguments[(index + 1)...])
                }
                break
            }

            if argument == "--help" || argument == "-h" {
                hasHelpFlag = true
                index += 1
                continue
            }

            if ArgumentParser.knownValueOptions.contains(argument) {
                index += min(2, arguments.count - index)
                continue
            }

            if ArgumentParser.knownFlags.contains(argument) || argument.hasPrefix("--") {
                index += 1
                continue
            }

            positionals.append(argument)
            index += 1
        }

        return (hasHelpFlag, positionals)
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
                "set, add, rename, delete, delete-stale, delete-unused, and promote-manual update only affected entries in place. When existing keys are already sorted in Xcode's literal order, add/set/rename insert at the matching alphabetical position instead of appending.",
                "sort reorders top-level strings keys into Xcode's literal alphabetical order while keeping each entry's raw formatting intact.",
                "missing excludes shouldTranslate:false entries unless --include-non-translatable is passed.",
                "delete-unused defaults to --extraction-state manual to avoid removing automatic interpolated keys; pass --extraction-state all to scan every key."
            ],
            "commands": commands,
            "common_workflows": [
                [
                    "name": "Find untranslated Korean keys",
                    "command": "./xcstrings --file /absolute/path/to/Localizable.xcstrings missing ko"
                ],
                [
                    "name": "Preview promoting automatic keys to managed manual keys",
                    "command": "./xcstrings --file /absolute/path/to/Localizable.xcstrings promote-manual --dry-run"
                ],
                [
                    "name": "Preview deleting unused manual keys",
                    "command": "./xcstrings --file /absolute/path/to/Localizable.xcstrings delete-unused --source-root /repo --build-root /DerivedData/App --dry-run"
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
                "purpose": "Add a new key with one or more locale translations. Inserts in alphabetical position when existing keys are sorted.",
                "examples": [
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings add Common_Hello --translation en=Hello --translation ko=안녕하세요",
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings add Browse --translation en=Browse --comment 'Files title'"
                ]
            ],
            [
                "name": "rename",
                "usage": "xcstrings --file PATH [--format FORMAT] rename OLD_KEY NEW_KEY [--dry-run]",
                "purpose": "Rename an existing key in place while preserving its raw entry content. Repositions into alphabetical order when existing keys are sorted.",
                "examples": [
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings rename Old_Key New_Key --dry-run",
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings rename Old_Key New_Key"
                ]
            ],
            [
                "name": "sort",
                "usage": "xcstrings --file PATH [--format FORMAT] sort [--dry-run]",
                "purpose": "Sort top-level string keys into Xcode's literal alphabetical order while keeping each entry's formatting intact.",
                "examples": [
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings sort --dry-run",
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings sort"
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
                "name": "delete-unused",
                "usage": "xcstrings --file PATH [--format FORMAT] delete-unused [--prefix PREFIX] [--extraction-state STATE] [--source-root PATH] [--build-root PATH] [--dry-run]",
                "purpose": "Delete unused entries in place. Defaults to --extraction-state manual to protect automatic interpolated keys; pass --extraction-state all to include all extraction states.",
                "examples": [
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings delete-unused --source-root /repo --build-root /DerivedData/App --dry-run",
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings delete-unused --prefix CONNECT_ --source-root /repo",
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings delete-unused --extraction-state all --source-root /repo --dry-run"
                ]
            ],
            [
                "name": "promote-manual",
                "usage": "xcstrings --file PATH [--format FORMAT] promote-manual [KEY] [--prefix PREFIX] [--include-stale] [--include-non-symbol] [--dry-run]",
                "purpose": "Promote automatic, extracted_with_value, or migrated entries (and stale with --include-stale) to managed manual entries in place and remove generatesSymbol:false. Skips keys that cannot produce a valid Swift symbol unless --include-non-symbol is set.",
                "examples": [
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings promote-manual --dry-run",
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings promote-manual Camera_Front",
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings promote-manual --prefix Camera_ --include-stale"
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
                "purpose": "Inspect whether a key is referenced by generated symbols (static var / static func) or raw key strings in source files.",
                "examples": [
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings usages CONNECT_SERVER_FILL_MOCK_SERVER",
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings usages SETTINGS_SERVER_URL --source-root /repo --build-root /DerivedData/App"
                ]
            ],
            [
                "name": "unused",
                "usage": "xcstrings --file PATH [--format FORMAT] unused [--prefix PREFIX] [--extraction-state STATE] [--source-root PATH] [--build-root PATH]",
                "purpose": "List keys with no generated symbol usage and no raw key usage in source files.",
                "examples": [
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings unused",
                    "./xcstrings --file /absolute/path/to/Localizable.xcstrings unused --extraction-state manual --source-root /repo --build-root /DerivedData/App",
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
              xcstrings --file PATH [--format FORMAT] rename OLD_KEY NEW_KEY [--dry-run]
              xcstrings --file PATH [--format FORMAT] sort [--dry-run]
              xcstrings --file PATH [--format FORMAT] delete KEY
              xcstrings --file PATH [--format FORMAT] delete-stale [--prefix PREFIX]
              xcstrings --file PATH [--format FORMAT] delete-unused [--prefix PREFIX] [--extraction-state STATE] [--source-root PATH] [--build-root PATH] [--dry-run]
              xcstrings --file PATH [--format FORMAT] promote-manual [KEY] [--prefix PREFIX] [--include-stale] [--include-non-symbol] [--dry-run]
              xcstrings --file PATH [--format FORMAT] missing LOCALE [--prefix PREFIX] [--include-non-translatable]
              xcstrings --file PATH [--format FORMAT] usages KEY [--source-root PATH] [--build-root PATH]
              xcstrings --file PATH [--format FORMAT] unused [--prefix PREFIX] [--extraction-state STATE] [--source-root PATH] [--build-root PATH]

            Examples:
              ./xcstrings --file /absolute/path/to/Localizable.xcstrings missing ko
              ./xcstrings --file /absolute/path/to/Localizable.xcstrings get Camera_Front
              ./xcstrings --file /absolute/path/to/Localizable.xcstrings --format json list --locale ko --state translated
              ./xcstrings --file /absolute/path/to/Localizable.xcstrings list --extraction-state stale
              ./xcstrings --file /absolute/path/to/Localizable.xcstrings promote-manual --dry-run
              ./xcstrings --file /absolute/path/to/Localizable.xcstrings delete-stale
              ./xcstrings --file /absolute/path/to/Localizable.xcstrings unused --extraction-state manual
              ./xcstrings --file /absolute/path/to/Localizable.xcstrings delete-unused --dry-run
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
        "rename",
        "sort",
        "delete",
        "delete-stale",
        "delete-unused",
        "promote-manual",
        "missing",
        "usages",
        "unused"
    ]
}

private struct ArgumentParser {
    static let knownFlags: Set<String> = [
        "--no-create",
        "--include-non-translatable",
        "--include-stale",
        "--include-non-symbol",
        "--dry-run",
        "--help",
        "-h"
    ]

    static let knownValueOptions: Set<String> = [
        "--file",
        "--format",
        "--prefix",
        "--locale",
        "--state",
        "--extraction-state",
        "--comment",
        "--translation",
        "--source-root",
        "--build-root"
    ]

    private var positionals: [String]
    private var options: [String: [String]]
    private var flags: Set<String>
    private var missingValueOptions: [String]

    init(arguments: [String]) {
        var positionals: [String] = []
        var options: [String: [String]] = [:]
        var flags: Set<String> = []
        var missingValueOptions: [String] = []

        var index = 0
        while index < arguments.count {
            let argument = arguments[index]

            if argument == "--" {
                if index + 1 < arguments.count {
                    positionals.append(contentsOf: arguments[(index + 1)...])
                }
                break
            }

            if Self.knownFlags.contains(argument) {
                flags.insert(argument)
                index += 1
            } else if Self.knownValueOptions.contains(argument) {
                if index + 1 < arguments.count {
                    options[argument, default: []].append(arguments[index + 1])
                    index += 2
                } else {
                    missingValueOptions.append(argument)
                    index += 1
                }
            } else if argument.hasPrefix("--") {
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
        self.missingValueOptions = missingValueOptions
    }

    mutating func consumeRequiredPositional(_ name: String) throws -> String {
        guard !positionals.isEmpty else {
            throw CLIError.invalidArgument("Missing required argument '\(name)'.")
        }
        return positionals.removeFirst()
    }

    mutating func consumeOptionalPositional() -> String? {
        guard !positionals.isEmpty else {
            return nil
        }
        return positionals.removeFirst()
    }

    mutating func consumeOptionalValue(for option: String) throws -> String? {
        if let missingIndex = missingValueOptions.firstIndex(of: option) {
            missingValueOptions.remove(at: missingIndex)
            throw CLIError.invalidArgument("Missing value for option '\(option)'")
        }

        guard let values = options.removeValue(forKey: option) else {
            return nil
        }

        guard values.count == 1, let value = values.first else {
            throw CLIError.invalidArgument("Option '\(option)' must be passed exactly once")
        }

        return value
    }

    mutating func consumeRepeatedValues(for option: String) throws -> [String] {
        if let missingIndex = missingValueOptions.firstIndex(of: option) {
            missingValueOptions.remove(at: missingIndex)
            throw CLIError.invalidArgument("Missing value for option '\(option)'")
        }

        return options.removeValue(forKey: option) ?? []
    }

    mutating func consumeFlag(_ option: String) -> Bool {
        flags.remove(option) != nil
    }

    mutating func ensureExhausted() throws {
        if let missing = missingValueOptions.first {
            throw CLIError.invalidArgument("Missing value for option '\(missing)'")
        }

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

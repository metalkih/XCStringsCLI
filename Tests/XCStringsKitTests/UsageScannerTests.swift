import XCTest
@testable import XCStringsKit

final class UsageScannerTests: XCTestCase {
    private func resolvedPaths(_ paths: [String]) -> [String] {
        paths.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
    }

    func testKeyToSymbolConvertsCatalogKeyToGeneratedSymbolName() {
        XCTAssertEqual(
            CatalogUsageScanner.keyToSymbol("CONNECT_SERVER_FILL_MOCK_SERVER"),
            "connectServerFillMockServer"
        )
        XCTAssertEqual(
            CatalogUsageScanner.keyToSymbol("PAYWALL_PAYWALL_TITLE"),
            "paywallPaywallTitle"
        )
    }

    func testReportFindsGeneratedSymbolAndUsageSites() throws {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let sourceRoot = tempDirectory.appendingPathComponent("Repo", isDirectory: true)
        let buildRoot = tempDirectory.appendingPathComponent("DerivedData", isDirectory: true)

        try FileManager.default.createDirectory(at: sourceRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: buildRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let sourceFile = sourceRoot.appendingPathComponent("Example.swift")
        try """
        import SwiftUI

        struct ExampleView: View {
            var body: some View {
                Text(.connectServerFillMockServer)
            }
        }
        """.write(to: sourceFile, atomically: true, encoding: .utf8)

        let generatedFile = buildRoot.appendingPathComponent("GeneratedStringSymbols_Localizable.swift")
        try """
        extension LocalizedStringResource {
            static var connectServerFillMockServer: LocalizedStringResource {
                LocalizedStringResource("CONNECT_SERVER_FILL_MOCK_SERVER", table: "Localizable")
            }
        }
        """.write(to: generatedFile, atomically: true, encoding: .utf8)

        let scanner = CatalogUsageScanner(sourceRoot: sourceRoot, buildRoot: buildRoot)
        let report = scanner.report(for: "CONNECT_SERVER_FILL_MOCK_SERVER")

        XCTAssertEqual(report.symbol, "connectServerFillMockServer")
        XCTAssertEqual(
            resolvedPaths(report.generatedSymbolDefinitions),
            resolvedPaths([generatedFile.path])
        )
        XCTAssertEqual(
            resolvedPaths(report.symbolUsages),
            resolvedPaths([sourceFile.path])
        )
        XCTAssertTrue(report.rawKeyUsages.isEmpty)
        XCTAssertFalse(report.isUnusedCandidate)
    }

    func testUnusedKeysIncludesOnlyUnreferencedEntries() throws {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let sourceRoot = tempDirectory.appendingPathComponent("Repo", isDirectory: true)

        try FileManager.default.createDirectory(at: sourceRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let sourceFile = sourceRoot.appendingPathComponent("Example.swift")
        try """
        enum Example {
            static let label = String(localized: .settingsTeslamateHome)
        }
        """.write(to: sourceFile, atomically: true, encoding: .utf8)

        let scanner = CatalogUsageScanner(sourceRoot: sourceRoot, buildRoot: nil)
        let unused = scanner.unusedKeys([
            "SETTINGS_TESLAMATE_HOME",
            "CONNECT_SERVER_FILL_MOCK_SERVER"
        ])

        XCTAssertEqual(unused, ["CONNECT_SERVER_FILL_MOCK_SERVER"])
    }

    func testPredictedSymbolHandlesFormatSpecifiersAndNonSymbolKeys() {
        XCTAssertEqual(CatalogUsageScanner.predictedSymbol(for: "Camera_Front"), "cameraFront")
        XCTAssertEqual(CatalogUsageScanner.predictedSymbol(for: "Hello World"), "helloWorld")
        XCTAssertEqual(CatalogUsageScanner.predictedSymbol(for: "Hello, %@!"), "hello")
        XCTAssertEqual(CatalogUsageScanner.predictedSymbol(for: "%lld items"), "items")
        XCTAssertEqual(CatalogUsageScanner.predictedSymbol(for: "settings.server.url"), "settingsServerUrl")
        XCTAssertEqual(CatalogUsageScanner.predictedSymbol(for: "iCloudSync"), "iCloudSync")

        XCTAssertNil(CatalogUsageScanner.predictedSymbol(for: "%@ %@"))
        XCTAssertNil(CatalogUsageScanner.predictedSymbol(for: "0"))
        XCTAssertNil(CatalogUsageScanner.predictedSymbol(for: "%lld"))
        XCTAssertNil(CatalogUsageScanner.predictedSymbol(for: "---"))
        XCTAssertNil(CatalogUsageScanner.predictedSymbol(for: ""))
    }

    func testReportFindsStaticFuncGeneratedSymbolsAndFormatUsages() throws {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let sourceRoot = tempDirectory.appendingPathComponent("Repo", isDirectory: true)
        let buildRoot = tempDirectory.appendingPathComponent("DerivedData", isDirectory: true)

        try FileManager.default.createDirectory(at: sourceRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: buildRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let viewFile = sourceRoot.appendingPathComponent("DriveView.swift")
        try """
        import SwiftUI

        struct DriveView: View {
            var body: some View {
                Text(.driveCount(5))
            }
        }
        """.write(to: viewFile, atomically: true, encoding: .utf8)

        let modelFile = sourceRoot.appendingPathComponent("DriveStats.swift")
        try """
        struct DriveStats {
            let driveRange: String
            func summary() -> String {
                self.driveRange
            }
        }
        """.write(to: modelFile, atomically: true, encoding: .utf8)

        let generatedFile = buildRoot.appendingPathComponent("GeneratedStringSymbols_Localizable.swift")
        try #"""
        nonisolated extension LocalizedStringResource {
            static func driveCount(_ arg1: Int) -> LocalizedStringResource {
                LocalizedStringResource("DRIVE_COUNT", defaultValue: "\(arg1, specifier: "%lld")", table: "Localizable", bundle: resourceBundleDescription)
            }

            static func driveRange(_ arg1: String, _ arg2: String) -> LocalizedStringResource {
                LocalizedStringResource("DRIVE_RANGE", defaultValue: "\(arg1)\(arg2)", table: "Localizable", bundle: resourceBundleDescription)
            }
        }
        """#.write(to: generatedFile, atomically: true, encoding: .utf8)

        let scanner = CatalogUsageScanner(
            sourceRoot: sourceRoot,
            buildRoot: buildRoot,
            tableName: "Localizable"
        )

        let usedReport = scanner.report(for: "DRIVE_COUNT")
        XCTAssertEqual(usedReport.symbol, "driveCount")
        XCTAssertEqual(usedReport.symbolKind, .function)
        XCTAssertEqual(
            resolvedPaths(usedReport.generatedSymbolDefinitions),
            resolvedPaths([generatedFile.path])
        )
        XCTAssertEqual(
            resolvedPaths(usedReport.symbolUsages),
            resolvedPaths([viewFile.path])
        )
        XCTAssertFalse(usedReport.isUnusedCandidate)

        let unusedReport = scanner.report(for: "DRIVE_RANGE")
        XCTAssertEqual(unusedReport.symbol, "driveRange")
        XCTAssertEqual(unusedReport.symbolKind, .function)
        XCTAssertEqual(
            resolvedPaths(unusedReport.generatedSymbolDefinitions),
            resolvedPaths([generatedFile.path])
        )
        XCTAssertTrue(unusedReport.symbolUsages.isEmpty)
        XCTAssertTrue(unusedReport.isUnusedCandidate)
    }

    func testReportPrioritizesActualGeneratedSymbolFromBuildRoot() throws {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let sourceRoot = tempDirectory.appendingPathComponent("Repo", isDirectory: true)
        let buildRoot = tempDirectory.appendingPathComponent("DerivedData", isDirectory: true)

        try FileManager.default.createDirectory(at: sourceRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: buildRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let sourceFile = sourceRoot.appendingPathComponent("Example.swift")
        try """
        import SwiftUI

        struct ExampleView: View {
            var body: some View {
                VStack {
                    Text(._0)
                    Text(.customRenamed("hello"))
                    Text(.Settings.`default`)
                }
            }
        }
        """.write(to: sourceFile, atomically: true, encoding: .utf8)

        let generatedLocalizable = buildRoot.appendingPathComponent("GeneratedStringSymbols_Localizable.swift")
        try #"""
        nonisolated extension LocalizedStringResource {
            static var _0: LocalizedStringResource {
                LocalizedStringResource("0", table: "Localizable", bundle: resourceBundleDescription)
            }

            static func customRenamed(_ arg1: String) -> LocalizedStringResource {
                LocalizedStringResource("LEGACY_KEY", defaultValue: "\(arg1)", table: "Localizable", bundle: resourceBundleDescription)
            }
        }
        """#.write(to: generatedLocalizable, atomically: true, encoding: .utf8)

        let generatedSettings = buildRoot.appendingPathComponent("GeneratedStringSymbols_Settings.swift")
        try """
        nonisolated extension LocalizedStringResource {
            enum Settings {
                static var `default`: LocalizedStringResource {
                    LocalizedStringResource("default", table: "Settings", bundle: resourceBundleDescription)
                }
            }
        }
        """.write(to: generatedSettings, atomically: true, encoding: .utf8)

        let localizableScanner = CatalogUsageScanner(
            sourceRoot: sourceRoot,
            buildRoot: buildRoot,
            tableName: "Localizable"
        )
        let zeroReport = localizableScanner.report(for: "0")
        XCTAssertEqual(zeroReport.symbol, "_0")
        XCTAssertEqual(zeroReport.symbolKind, .property)
        XCTAssertEqual(resolvedPaths(zeroReport.symbolUsages), resolvedPaths([sourceFile.path]))
        XCTAssertFalse(zeroReport.isUnusedCandidate)

        let renamedReport = localizableScanner.report(for: "LEGACY_KEY")
        XCTAssertEqual(renamedReport.symbol, "customRenamed")
        XCTAssertEqual(renamedReport.symbolKind, .function)
        XCTAssertEqual(resolvedPaths(renamedReport.symbolUsages), resolvedPaths([sourceFile.path]))
        XCTAssertFalse(renamedReport.isUnusedCandidate)

        let settingsScanner = CatalogUsageScanner(
            sourceRoot: sourceRoot,
            buildRoot: buildRoot,
            tableName: "Settings"
        )
        let defaultReport = settingsScanner.report(for: "default")
        XCTAssertEqual(defaultReport.symbol, "default")
        XCTAssertEqual(
            resolvedPaths(defaultReport.generatedSymbolDefinitions),
            resolvedPaths([generatedSettings.path])
        )
        XCTAssertEqual(resolvedPaths(defaultReport.symbolUsages), resolvedPaths([sourceFile.path]))
        XCTAssertFalse(defaultReport.isUnusedCandidate)
    }

    func testReportIgnoresGeneratedFilesInSourceRootAndSubstringRawKeyMatches() throws {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let sourceRoot = tempDirectory.appendingPathComponent("Repo", isDirectory: true)

        try FileManager.default.createDirectory(at: sourceRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let generatedInsideSource = sourceRoot.appendingPathComponent("GeneratedStringSymbols_Localizable.swift")
        try """
        extension LocalizedStringResource {
            static var unusedKey: LocalizedStringResource {
                LocalizedStringResource("UNUSED_KEY", table: "Localizable")
            }
        }
        """.write(to: generatedInsideSource, atomically: true, encoding: .utf8)

        let sourceFile = sourceRoot.appendingPathComponent("Actions.swift")
        try """
        struct Actions {
            func addItem() {}
            let exact = NSLocalizedString("RAW_USED_KEY", comment: "")
        }
        """.write(to: sourceFile, atomically: true, encoding: .utf8)

        let scanner = CatalogUsageScanner(sourceRoot: sourceRoot, buildRoot: nil)
        XCTAssertTrue(scanner.report(for: "UNUSED_KEY").isUnusedCandidate)
        XCTAssertTrue(scanner.report(for: "Add").isUnusedCandidate)
        XCTAssertTrue(scanner.report(for: "%@ %@").isUnusedCandidate)
        XCTAssertEqual(
            resolvedPaths(scanner.report(for: "RAW_USED_KEY").rawKeyUsages),
            resolvedPaths([sourceFile.path])
        )
    }

    func testPredictedSymbolPreservesLiteralPercentTextAndStripsIntegerSpecifiers() {
        XCTAssertEqual(CatalogUsageScanner.predictedSymbol(for: "Save 50% off"), "save50Off")
        XCTAssertEqual(CatalogUsageScanner.predictedSymbol(for: "Battery % left"), "batteryLeft")
        XCTAssertEqual(CatalogUsageScanner.predictedSymbol(for: "Charge 80% complete"), "charge80Complete")
        XCTAssertEqual(CatalogUsageScanner.predictedSymbol(for: "%i items"), "items")
        XCTAssertEqual(CatalogUsageScanner.predictedSymbol(for: "%lli items"), "items")
    }

    func testParseGeneratedSymbolsSupportsRawStringsTripleQuotesGenericsAndCRLFComments() throws {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let sourceRoot = tempDirectory.appendingPathComponent("Repo", isDirectory: true)
        let buildRoot = tempDirectory.appendingPathComponent("DerivedData", isDirectory: true)

        try FileManager.default.createDirectory(at: sourceRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: buildRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let sourceFile = sourceRoot.appendingPathComponent("Demo.swift")
        try """
        struct Demo {
            let a = String(localized: .rawQuoted)
            let b = String(localized: .genericCount(3))
            let c = String(localized: .multilineKey)
        }
        """.write(to: sourceFile, atomically: true, encoding: .utf8)

        let generatedLines = [
            "// Header comment with CRLF",
            "nonisolated extension LocalizedStringResource {",
            "    // Commented out: static var fakeSymbol: LocalizedStringResource { LocalizedStringResource(\"FAKE_KEY\") }",
            "    static var rawQuoted: LocalizedStringResource {",
            "        LocalizedStringResource(#\"Say \"Hi\"\"#, table: \"Localizable\", bundle: resourceBundleDescription)",
            "    }",
            "    static func genericCount<T>(_ arg1: T) -> LocalizedStringResource where T: CustomStringConvertible {",
            "        LocalizedStringResource(\"GENERIC_COUNT\", defaultValue: \"\"\"",
            "            \\(arg1)",
            "            \"\"\", table: \"Localizable\", bundle: resourceBundleDescription)",
            "    }",
            "    static var multilineKey: LocalizedStringResource {",
            "        LocalizedStringResource(\"\"\"",
            "            Line 1",
            "            Line 2",
            "            \"\"\", table: \"Localizable\", bundle: resourceBundleDescription)",
            "    }",
            "}"
        ].joined(separator: "\r\n")

        let generatedFile = buildRoot.appendingPathComponent("GeneratedStringSymbols_Localizable.swift")
        try generatedLines.write(to: generatedFile, atomically: true, encoding: .utf8)

        let scanner = CatalogUsageScanner(
            sourceRoot: sourceRoot,
            buildRoot: buildRoot,
            tableName: "Localizable"
        )

        let fakeReport = scanner.report(for: "FAKE_KEY")
        XCTAssertTrue(fakeReport.generatedSymbolDefinitions.isEmpty)

        let rawReport = scanner.report(for: "Say \"Hi\"")
        XCTAssertEqual(rawReport.symbol, "rawQuoted")
        XCTAssertEqual(rawReport.symbolKind, .property)
        XCTAssertFalse(rawReport.isUnusedCandidate)

        let genericReport = scanner.report(for: "GENERIC_COUNT")
        XCTAssertEqual(genericReport.symbol, "genericCount")
        XCTAssertEqual(genericReport.symbolKind, .function)
        XCTAssertFalse(genericReport.isUnusedCandidate)

        let multilineReport = scanner.report(for: "Line 1\nLine 2")
        XCTAssertEqual(multilineReport.symbol, "multilineKey")
        XCTAssertEqual(multilineReport.symbolKind, .property)
        XCTAssertFalse(multilineReport.isUnusedCandidate)
    }

    func testParseGeneratedSymbolsHandlesWhereBodylessProtocolArrowGenericsBodyCommentsAndMultilineEscapes() throws {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let sourceRoot = tempDirectory.appendingPathComponent("Repo", isDirectory: true)
        let buildRoot = tempDirectory.appendingPathComponent("DerivedData", isDirectory: true)

        try FileManager.default.createDirectory(at: sourceRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: buildRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let sourceFile = sourceRoot.appendingPathComponent("Consumer.swift")
        try """
        struct Consumer {
            let a = String(localized: .realSymbol)
            let b = String(localized: .arrowGeneric(formatter))
            let c = String(localized: .welcome)
            let d = String(localized: .escapedIndent)
            let e = String(localized: .lineContinuation)
            let f = String(localized: .overIndentedBlankLine)
        }
        """.write(to: sourceFile, atomically: true, encoding: .utf8)

        let generatedFile = buildRoot.appendingPathComponent("GeneratedStringSymbols_Localizable.swift")
        try #"""
        protocol LocalizableSymbols {
            static func bodyless<T>(_ x: T) -> LocalizedStringResource where T: CustomStringConvertible
        }

        extension LocalizedStringResource {
            static var realSymbol: LocalizedStringResource {
                LocalizedStringResource("REAL_KEY", table: "Localizable")
            }

            static func arrowGeneric<T: Formatter<() -> String>>(_ arg1: T) -> LocalizedStringResource {
                LocalizedStringResource("ARROW_GENERIC", defaultValue: "\(arg1)", table: "Localizable")
            }

            static var welcome: LocalizedStringResource {
                // Formerly LocalizedStringResource("OLD_KEY")
                let _ = makeLocalizedStringResource("HELPER_KEY")
                return LocalizedStringResource("NEW_KEY", table: "Localizable")
            }

            static var escapedIndent: LocalizedStringResource {
                LocalizedStringResource("""
                    Line 1\n    Indented
                    """, table: "Localizable")
            }

            static var lineContinuation: LocalizedStringResource {
                LocalizedStringResource("""
                    Hello \
                    World
                    """, table: "Localizable")
            }

            static var overIndentedBlankLine: LocalizedStringResource {
                LocalizedStringResource("""
                    Line 1
                      
                    Line 2
                    """, table: "Localizable")
            }
        }
        """#.write(to: generatedFile, atomically: true, encoding: .utf8)

        let scanner = CatalogUsageScanner(
            sourceRoot: sourceRoot,
            buildRoot: buildRoot,
            tableName: "Localizable"
        )

        let realReport = scanner.report(for: "REAL_KEY")
        XCTAssertEqual(realReport.symbol, "realSymbol")
        XCTAssertEqual(realReport.symbolKind, .property)
        XCTAssertFalse(realReport.isUnusedCandidate)

        let arrowReport = scanner.report(for: "ARROW_GENERIC")
        XCTAssertEqual(arrowReport.symbol, "arrowGeneric")
        XCTAssertEqual(arrowReport.symbolKind, .function)
        XCTAssertFalse(arrowReport.isUnusedCandidate)

        let welcomeReport = scanner.report(for: "NEW_KEY")
        XCTAssertEqual(welcomeReport.symbol, "welcome")
        XCTAssertFalse(welcomeReport.isUnusedCandidate)
        XCTAssertTrue(scanner.report(for: "OLD_KEY").generatedSymbolDefinitions.isEmpty)
        XCTAssertTrue(scanner.report(for: "HELPER_KEY").generatedSymbolDefinitions.isEmpty)

        let escapedIndentReport = scanner.report(for: "Line 1\n    Indented")
        XCTAssertEqual(escapedIndentReport.symbol, "escapedIndent")
        XCTAssertFalse(escapedIndentReport.isUnusedCandidate)

        let continuationReport = scanner.report(for: "Hello World")
        XCTAssertEqual(continuationReport.symbol, "lineContinuation")
        XCTAssertFalse(continuationReport.isUnusedCandidate)

        let overIndentedReport = scanner.report(for: "Line 1\n  \nLine 2")
        XCTAssertEqual(overIndentedReport.symbol, "overIndentedBlankLine")
        XCTAssertFalse(overIndentedReport.isUnusedCandidate)
    }
}

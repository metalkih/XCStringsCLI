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
}

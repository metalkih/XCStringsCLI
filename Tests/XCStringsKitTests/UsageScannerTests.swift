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
}

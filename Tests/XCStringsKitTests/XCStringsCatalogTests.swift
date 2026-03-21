import XCTest
@testable import XCStringsKit

final class XCStringsCatalogTests: XCTestCase {
    func testAddSetDeleteEntry() throws {
        var catalog = XCStringsCatalog(sourceLanguage: "en")

        try catalog.addEntry(
            key: "Common_Hello",
            values: [
                "en": "Hello",
                "ko": "안녕하세요"
            ],
            comment: "Greeting"
        )

        XCTAssertEqual(try catalog.value(for: "Common_Hello", locale: "en"), "Hello")
        XCTAssertEqual(try catalog.value(for: "Common_Hello", locale: "ko"), "안녕하세요")

        try catalog.setValue(for: "Common_Hello", locale: "fr", value: "Bonjour")
        XCTAssertEqual(try catalog.value(for: "Common_Hello", locale: "fr"), "Bonjour")

        try catalog.deleteEntry(key: "Common_Hello")
        XCTAssertThrowsError(try catalog.value(for: "Common_Hello", locale: "en"))
    }

    func testMissingKeysDetectsEmptyAndAbsentLocalizations() throws {
        var catalog = XCStringsCatalog(sourceLanguage: "en")

        try catalog.addEntry(
            key: "Camera_Front",
            values: [
                "en": "Front",
                "ko": "전면"
            ]
        )

        try catalog.addEntry(
            key: "Camera_Rear",
            values: [
                "en": "Rear",
                "ko": ""
            ]
        )

        XCTAssertEqual(catalog.missingKeys(locale: "fr"), ["Camera_Front", "Camera_Rear"])
        XCTAssertEqual(catalog.missingKeys(locale: "ko"), ["Camera_Rear"])
    }

    func testDecodePreservesUnknownFields() throws {
        let raw = """
        {
          "sourceLanguage" : "en",
          "strings" : {
            "Common_Hello" : {
              "comment" : "Greeting",
              "customFlag" : true,
              "localizations" : {
                "en" : {
                  "stringUnit" : {
                    "state" : "translated",
                    "value" : "Hello"
                  }
                }
              }
            }
          },
          "version" : "1.0"
        }
        """

        let catalog = try JSONDecoder().decode(XCStringsCatalog.self, from: Data(raw.utf8))
        XCTAssertEqual(catalog.extras["version"], .string("1.0"))
        XCTAssertEqual(catalog.strings["Common_Hello"]?.extras["customFlag"], .bool(true))
        XCTAssertEqual(try catalog.value(for: "Common_Hello", locale: "en"), "Hello")
    }

    func testSortedKeysCanFilterByState() throws {
        var catalog = XCStringsCatalog(sourceLanguage: "en")

        try catalog.addEntry(
            key: "Camera_Front",
            values: [
                "en": "Front",
                "ko": "전면"
            ],
            comment: nil,
            extractionState: "manual",
            state: "translated"
        )

        try catalog.addEntry(
            key: "Camera_Rear",
            values: [
                "en": "Rear"
            ],
            comment: nil,
            extractionState: "manual",
            state: "new"
        )

        XCTAssertEqual(
            catalog.sortedKeys(prefix: "Camera_", locale: "en", state: "translated"),
            ["Camera_Front"]
        )
        XCTAssertEqual(
            catalog.sortedKeys(prefix: "Camera_", locale: "en", state: "new"),
            ["Camera_Rear"]
        )
        XCTAssertEqual(
            catalog.sortedKeys(prefix: "Camera_", state: "translated"),
            ["Camera_Front"]
        )
    }

    func testSortedKeysCanFilterByExtractionState() throws {
        var catalog = XCStringsCatalog(sourceLanguage: "en")

        try catalog.addEntry(
            key: "Camera_Front",
            values: [
                "en": "Front"
            ],
            extractionState: "manual",
            state: "translated"
        )

        try catalog.addEntry(
            key: "Camera_Rear",
            values: [
                "en": "Rear"
            ],
            extractionState: "stale",
            state: "translated"
        )

        XCTAssertEqual(
            catalog.sortedKeys(prefix: "Camera_", extractionState: "manual"),
            ["Camera_Front"]
        )
        XCTAssertEqual(
            catalog.sortedKeys(prefix: "Camera_", extractionState: "stale"),
            ["Camera_Rear"]
        )
        XCTAssertEqual(
            catalog.sortedKeys(prefix: "Camera_", state: "translated", extractionState: "stale"),
            ["Camera_Rear"]
        )
    }

    func testMissingKeysSkipsNonTranslatableEntriesByDefault() throws {
        var catalog = XCStringsCatalog(sourceLanguage: "en")

        try catalog.addEntry(
            key: "Common_Visible",
            values: [
                "en": "Visible"
            ]
        )

        try catalog.addEntry(
            key: "Common_Internal",
            values: [
                "en": "Internal"
            ]
        )

        catalog.strings["Common_Internal"]?.extras["shouldTranslate"] = .bool(false)

        XCTAssertEqual(catalog.missingKeys(locale: "ko"), ["Common_Visible"])
        XCTAssertEqual(
            catalog.missingKeys(locale: "ko", includeNonTranslatable: true),
            ["Common_Internal", "Common_Visible"]
        )
    }

    func testOutputFormatDefaultsToLLMText() {
        XCTAssertEqual(XCStringsCLI.outputFormat(from: []), .llmText)
        XCTAssertEqual(XCStringsCLI.outputFormat(from: ["--format", "json"]), .json)
        XCTAssertEqual(XCStringsCLI.outputFormat(from: ["--format", "plain"]), .plain)
    }

    func testRenderErrorUsesStructuredTextForLLMFormat() {
        let rendered = XCStringsCLI.renderError(
            CLIError.invalidArgument("bad input"),
            format: .llmText
        )

        XCTAssertTrue(rendered.contains("status: \"error\""))
        XCTAssertTrue(rendered.contains("message: \"bad input\""))
        XCTAssertTrue(rendered.contains("next_steps:"))
    }

    func testCLISetAcceptsValueAfterDoubleDashSeparator() throws {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let catalogURL = tempDirectory.appendingPathComponent("Localizable.xcstrings")
        var catalog = XCStringsCatalog(sourceLanguage: "en")
        try catalog.addEntry(
            key: "PLACEHOLDER",
            values: [
                "en": "--"
            ]
        )
        try catalog.save(to: catalogURL)

        let cli = XCStringsCLI()
        try cli.run(arguments: [
            "--file", catalogURL.path,
            "set",
            "PLACEHOLDER",
            "es",
            "--state", "translated",
            "--",
            "--"
        ])

        let reloadedCatalog = try XCStringsCatalog.load(from: catalogURL)
        XCTAssertEqual(try reloadedCatalog.value(for: "PLACEHOLDER", locale: "es"), "--")
    }
}

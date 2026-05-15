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

    func testCLISetUpdatesEntryInPlaceWithoutSortingOtherKeys() throws {
        try withTemporaryCatalog(
            """
            {
              "sourceLanguage" : "en",
              "strings" : {
                "Z_Last" : {
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Zed"
                      }
                    }
                  }
                },
                "A_First" : {
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "First"
                      }
                    }
                  }
                }
              },
              "version" : "1.0"
            }
            """
        ) { catalogURL in
            let cli = XCStringsCLI()
            try cli.run(arguments: [
                "--file", catalogURL.path,
                "set",
                "A_First",
                "ko",
                "처음"
            ])

            let updated = try String(contentsOf: catalogURL, encoding: .utf8)
            XCTAssertLessThan(
                try XCTUnwrap(updated.range(of: "\"Z_Last\"")).lowerBound,
                try XCTUnwrap(updated.range(of: "\"A_First\"")).lowerBound
            )
            XCTAssertTrue(
                updated.contains(
                    """
                        "Z_Last" : {
                          "localizations" : {
                            "en" : {
                              "stringUnit" : {
                                "state" : "translated",
                                "value" : "Zed"
                              }
                            }
                          }
                        },
                    """
                )
            )

            let reloadedCatalog = try XCStringsCatalog.load(from: catalogURL)
            XCTAssertEqual(try reloadedCatalog.value(for: "A_First", locale: "ko"), "처음")
        }
    }

    func testCLISetPreservesExistingLocalizationOrder() throws {
        try withTemporaryCatalog(
            """
            {
              "sourceLanguage" : "en",
              "strings" : {
                "Greeting" : {
                  "comment" : "Keep entry fields stable",
                  "localizations" : {
                    "ko" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "안녕하세요"
                      }
                    },
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Hello"
                      }
                    },
                    "ja" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "こんにちは"
                      }
                    }
                  }
                }
              },
              "version" : "1.0"
            }
            """
        ) { catalogURL in
            let cli = XCStringsCLI()
            try cli.run(arguments: [
                "--file", catalogURL.path,
                "set",
                "Greeting",
                "en",
                "Hi"
            ])
            try cli.run(arguments: [
                "--file", catalogURL.path,
                "set",
                "Greeting",
                "de",
                "Hallo"
            ])

            let updated = try String(contentsOf: catalogURL, encoding: .utf8)
            let koRange = try XCTUnwrap(updated.range(of: #"        "ko" : {"#))
            let enRange = try XCTUnwrap(updated.range(of: #"        "en" : {"#))
            let jaRange = try XCTUnwrap(updated.range(of: #"        "ja" : {"#))
            let deRange = try XCTUnwrap(updated.range(of: #"        "de" : {"#))
            XCTAssertLessThan(koRange.lowerBound, enRange.lowerBound)
            XCTAssertLessThan(enRange.lowerBound, jaRange.lowerBound)
            XCTAssertLessThan(jaRange.lowerBound, deRange.lowerBound)

            let reloadedCatalog = try XCStringsCatalog.load(from: catalogURL)
            XCTAssertEqual(try reloadedCatalog.value(for: "Greeting", locale: "en"), "Hi")
            XCTAssertEqual(try reloadedCatalog.value(for: "Greeting", locale: "de"), "Hallo")
        }
    }

    func testCLIAddAppendsEntryInPlaceWithoutSortingExistingKeys() throws {
        try withTemporaryCatalog(
            """
            {
              "sourceLanguage" : "en",
              "strings" : {
                "B_Second" : {
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Second"
                      }
                    }
                  }
                },
                "D_Fourth" : {
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Fourth"
                      }
                    }
                  }
                }
              },
              "version" : "1.0"
            }
            """
        ) { catalogURL in
            let cli = XCStringsCLI()
            try cli.run(arguments: [
                "--file", catalogURL.path,
                "add",
                "A_First",
                "--translation", "en=First"
            ])

            let updated = try String(contentsOf: catalogURL, encoding: .utf8)
            let bRange = try XCTUnwrap(updated.range(of: "\"B_Second\""))
            let dRange = try XCTUnwrap(updated.range(of: "\"D_Fourth\""))
            let aRange = try XCTUnwrap(updated.range(of: "\"A_First\""))
            XCTAssertLessThan(bRange.lowerBound, dRange.lowerBound)
            XCTAssertLessThan(dRange.lowerBound, aRange.lowerBound)

            let reloadedCatalog = try XCStringsCatalog.load(from: catalogURL)
            XCTAssertEqual(try reloadedCatalog.value(for: "A_First", locale: "en"), "First")
            XCTAssertNil(reloadedCatalog.strings["A_First"]?.extractionState)
        }
    }

    func testCLIAddPreservesTranslationArgumentOrder() throws {
        try withTemporaryCatalog(
            """
            {
              "sourceLanguage" : "en",
              "strings" : {
              },
              "version" : "1.0"
            }
            """
        ) { catalogURL in
            let cli = XCStringsCLI()
            try cli.run(arguments: [
                "--file", catalogURL.path,
                "add",
                "Greeting",
                "--translation", "ko=안녕하세요",
                "--translation", "en=Hello",
                "--translation", "ja=こんにちは"
            ])

            let updated = try String(contentsOf: catalogURL, encoding: .utf8)
            let koRange = try XCTUnwrap(updated.range(of: #"        "ko" : {"#))
            let enRange = try XCTUnwrap(updated.range(of: #"        "en" : {"#))
            let jaRange = try XCTUnwrap(updated.range(of: #"        "ja" : {"#))
            XCTAssertLessThan(koRange.lowerBound, enRange.lowerBound)
            XCTAssertLessThan(enRange.lowerBound, jaRange.lowerBound)
        }
    }

    func testCLISetCreatesEntryWithoutManualExtractionState() throws {
        try withTemporaryCatalog(
            """
            {
              "sourceLanguage" : "en",
              "strings" : {
              },
              "version" : "1.0"
            }
            """
        ) { catalogURL in
            let cli = XCStringsCLI()
            try cli.run(arguments: [
                "--file", catalogURL.path,
                "set",
                "Created",
                "en",
                "Created value"
            ])

            let reloadedCatalog = try XCStringsCatalog.load(from: catalogURL)
            XCTAssertEqual(try reloadedCatalog.value(for: "Created", locale: "en"), "Created value")
            XCTAssertNil(reloadedCatalog.strings["Created"]?.extractionState)
        }
    }

    func testCLIDeleteRemovesOnlyTargetEntryInPlace() throws {
        try withTemporaryCatalog(
            """
            {
              "sourceLanguage" : "en",
              "strings" : {
                "A_First" : {
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "First"
                      }
                    }
                  }
                },
                "B_Second" : {
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Second"
                      }
                    }
                  }
                },
                "C_Third" : {
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Third"
                      }
                    }
                  }
                }
              },
              "version" : "1.0"
            }
            """
        ) { catalogURL in
            let cli = XCStringsCLI()
            try cli.run(arguments: [
                "--file", catalogURL.path,
                "delete",
                "B_Second"
            ])

            let updated = try String(contentsOf: catalogURL, encoding: .utf8)
            XCTAssertNil(updated.range(of: "\"B_Second\""))
            XCTAssertLessThan(
                try XCTUnwrap(updated.range(of: "\"A_First\"")).lowerBound,
                try XCTUnwrap(updated.range(of: "\"C_Third\"")).lowerBound
            )

            let reloadedCatalog = try XCStringsCatalog.load(from: catalogURL)
            XCTAssertThrowsError(try reloadedCatalog.value(for: "B_Second", locale: "en"))
            XCTAssertEqual(try reloadedCatalog.value(for: "A_First", locale: "en"), "First")
            XCTAssertEqual(try reloadedCatalog.value(for: "C_Third", locale: "en"), "Third")
        }
    }

    func testCLIDeleteStaleRemovesOnlyStaleEntriesInPlace() throws {
        try withTemporaryCatalog(
            """
            {
              "sourceLanguage" : "en",
              "strings" : {
                "Z_Last" : {
                  "extractionState" : "manual",
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Zed"
                      }
                    }
                  }
                },
                "B_Second" : {
                  "comment" : "Second item",
                  "extractionState" : "stale",
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Second"
                      }
                    }
                  }
                },
                "A_First" : {
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "First"
                      }
                    }
                  }
                }
              },
              "version" : "1.0"
            }
            """
        ) { catalogURL in
            let cli = XCStringsCLI()
            try cli.run(arguments: [
                "--file", catalogURL.path,
                "delete-stale"
            ])

            let updated = try String(contentsOf: catalogURL, encoding: .utf8)
            XCTAssertLessThan(
                try XCTUnwrap(updated.range(of: "\"Z_Last\"")).lowerBound,
                try XCTUnwrap(updated.range(of: "\"A_First\"")).lowerBound
            )
            XCTAssertTrue(updated.contains("\"extractionState\" : \"manual\""))
            XCTAssertFalse(updated.contains("\"extractionState\" : \"stale\""))
            XCTAssertFalse(updated.contains("\"B_Second\""))
            XCTAssertFalse(updated.contains("\"comment\" : \"Second item\""))

            let reloadedCatalog = try XCStringsCatalog.load(from: catalogURL)
            XCTAssertEqual(reloadedCatalog.strings["Z_Last"]?.extractionState, "manual")
            XCTAssertNil(reloadedCatalog.strings["B_Second"])
            XCTAssertNil(reloadedCatalog.strings["A_First"]?.extractionState)
        }
    }

    func testCLIDeleteStaleSupportsPrefix() throws {
        try withTemporaryCatalog(
            """
            {
              "sourceLanguage" : "en",
              "strings" : {
                "Camera_Front" : {
                  "extractionState" : "stale",
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Front"
                      }
                    }
                  }
                },
                "Other" : {
                  "extractionState" : "stale",
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Other"
                      }
                    }
                  }
                }
              },
              "version" : "1.0"
            }
            """
        ) { catalogURL in
            let cli = XCStringsCLI()
            try cli.run(arguments: [
                "--file", catalogURL.path,
                "delete-stale",
                "--prefix", "Camera_"
            ])

            let reloadedCatalog = try XCStringsCatalog.load(from: catalogURL)
            XCTAssertNil(reloadedCatalog.strings["Camera_Front"])
            XCTAssertEqual(reloadedCatalog.strings["Other"]?.extractionState, "stale")
        }
    }

    private func withTemporaryCatalog(
        _ contents: String,
        body: (URL) throws -> Void
    ) throws {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let catalogURL = tempDirectory.appendingPathComponent("Localizable.xcstrings")
        try contents.write(to: catalogURL, atomically: true, encoding: .utf8)
        try body(catalogURL)
    }
}

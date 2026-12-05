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
                "D_Fourth" : {
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Fourth"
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
            let dRange = try XCTUnwrap(updated.range(of: "\"D_Fourth\""))
            let bRange = try XCTUnwrap(updated.range(of: "\"B_Second\""))
            let aRange = try XCTUnwrap(updated.range(of: "\"A_First\""))
            XCTAssertLessThan(dRange.lowerBound, bRange.lowerBound)
            XCTAssertLessThan(bRange.lowerBound, aRange.lowerBound)

            let reloadedCatalog = try XCStringsCatalog.load(from: catalogURL)
            XCTAssertEqual(try reloadedCatalog.value(for: "A_First", locale: "en"), "First")
            XCTAssertNil(reloadedCatalog.strings["A_First"]?.extractionState)
        }
    }

    func testCLIAddAndSetInsertAlphabeticallyWhenCatalogIsSorted() throws {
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
                    },
                    "ko" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "두번째"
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
            let cli = XCStringsCLI(outputHandler: { _ in })
            try cli.run(arguments: [
                "--file", catalogURL.path,
                "add",
                "A_First",
                "--translation", "en=First"
            ])
            try cli.run(arguments: [
                "--file", catalogURL.path,
                "add",
                "C_Third",
                "--translation", "en=Third"
            ])
            try cli.run(arguments: [
                "--file", catalogURL.path,
                "set",
                "E_Fifth",
                "en",
                "Fifth"
            ])
            try cli.run(arguments: [
                "--file", catalogURL.path,
                "set",
                "Camera_Front",
                "en",
                "Front"
            ])
            try cli.run(arguments: [
                "--file", catalogURL.path,
                "set",
                "CAMERA_BACK",
                "en",
                "Back"
            ])
            try cli.run(arguments: [
                "--file", catalogURL.path,
                "set",
                "B_Second",
                "de",
                "Zweite"
            ])
            try cli.run(arguments: [
                "--file", catalogURL.path,
                "set",
                "B_Second",
                "ja",
                "二番目"
            ])

            let updated = try String(contentsOf: catalogURL, encoding: .utf8)
            let expectedOrder = [
                "\"A_First\"",
                "\"B_Second\"",
                "\"CAMERA_BACK\"",
                "\"C_Third\"",
                "\"Camera_Front\"",
                "\"D_Fourth\"",
                "\"E_Fifth\""
            ]
            let positions = try expectedOrder.map { token in
                try XCTUnwrap(updated.range(of: token)).lowerBound
            }
            for index in 1..<positions.count {
                XCTAssertLessThan(positions[index - 1], positions[index])
            }

            let bStart = try XCTUnwrap(updated.range(of: "\"B_Second\"")).lowerBound
            let cStart = try XCTUnwrap(updated.range(of: "\"CAMERA_BACK\"")).lowerBound
            let bSlice = String(updated[bStart..<cStart])
            let deRange = try XCTUnwrap(bSlice.range(of: "\"de\" : {"))
            let enRange = try XCTUnwrap(bSlice.range(of: "\"en\" : {"))
            let jaRange = try XCTUnwrap(bSlice.range(of: "\"ja\" : {"))
            let koRange = try XCTUnwrap(bSlice.range(of: "\"ko\" : {"))
            XCTAssertLessThan(deRange.lowerBound, enRange.lowerBound)
            XCTAssertLessThan(enRange.lowerBound, jaRange.lowerBound)
            XCTAssertLessThan(jaRange.lowerBound, koRange.lowerBound)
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

    func testCLIPromoteManualPromotesEligibleKeysInPlaceAndRemovesGeneratesSymbolFalse() throws {
        try withTemporaryCatalog(
            """
            {
              "sourceLanguage" : "en",
              "strings" : {
                "Z_Auto" : {
                  "comment" : "Auto key",
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Z Auto"
                      }
                    }
                  }
                },
                "M_Extracted" : {
                  "extractionState" : "extracted_with_value",
                  "generatesSymbol" : false,
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Extracted"
                      }
                    }
                  }
                },
                "A_Migrated" : {
                  "extractionState" : "migrated",
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Migrated"
                      }
                    }
                  }
                },
                "E_Empty" : {

                },
                "S_Stale" : {
                  "extractionState" : "stale",
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Stale"
                      }
                    }
                  }
                },
                "K_Manual" : {
                  "extractionState" : "manual",
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Manual"
                      }
                    }
                  }
                },
                "%@ %@" : {
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "%@ %@"
                      }
                    }
                  }
                },
                "0" : {
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "0"
                      }
                    }
                  }
                }
              },
              "version" : "1.0"
            }
            """
        ) { catalogURL in
            let payload = try runCLIJSON([
                "--file", catalogURL.path,
                "--format", "json",
                "promote-manual"
            ])

            XCTAssertEqual(payload["command"] as? String, "promote-manual")
            XCTAssertEqual(payload["dry_run"] as? Bool, false)
            XCTAssertEqual(payload["result"] as? String, "updated")
            XCTAssertEqual(payload["promoted_count"] as? Int, 4)
            XCTAssertEqual(payload["skipped_count"] as? Int, 2)

            let promoted = try XCTUnwrap(payload["promoted"] as? [[String: Any]])
            XCTAssertEqual(
                promoted.compactMap { $0["key"] as? String },
                ["A_Migrated", "E_Empty", "M_Extracted", "Z_Auto"]
            )
            let extractedInfo = try XCTUnwrap(promoted.first { ($0["key"] as? String) == "M_Extracted" })
            XCTAssertEqual(extractedInfo["removed_generates_symbol_false"] as? Bool, true)
            XCTAssertEqual(extractedInfo["predicted_symbol"] as? String, "mExtracted")

            let skipped = try XCTUnwrap(payload["skipped"] as? [[String: Any]])
            XCTAssertEqual(skipped.compactMap { $0["key"] as? String }, ["%@ %@", "0"])
            XCTAssertTrue(skipped.allSatisfy { ($0["reason"] as? String) == "non_symbol" })

            let updated = try String(contentsOf: catalogURL, encoding: .utf8)
            XCTAssertLessThan(
                try XCTUnwrap(updated.range(of: "\"Z_Auto\"")).lowerBound,
                try XCTUnwrap(updated.range(of: "\"M_Extracted\"")).lowerBound
            )
            XCTAssertLessThan(
                try XCTUnwrap(updated.range(of: "\"M_Extracted\"")).lowerBound,
                try XCTUnwrap(updated.range(of: "\"A_Migrated\"")).lowerBound
            )
            XCTAssertLessThan(
                try XCTUnwrap(updated.range(of: "\"A_Migrated\"")).lowerBound,
                try XCTUnwrap(updated.range(of: "\"E_Empty\"")).lowerBound
            )
            XCTAssertFalse(updated.contains("\"generatesSymbol\""))

            let reloaded = try XCStringsCatalog.load(from: catalogURL)
            XCTAssertEqual(reloaded.strings["Z_Auto"]?.extractionState, "manual")
            XCTAssertEqual(reloaded.strings["M_Extracted"]?.extractionState, "manual")
            XCTAssertTrue(reloaded.strings["M_Extracted"]?.generatesSymbol ?? false)
            XCTAssertEqual(reloaded.strings["A_Migrated"]?.extractionState, "manual")
            XCTAssertEqual(reloaded.strings["E_Empty"]?.extractionState, "manual")
            XCTAssertEqual(reloaded.strings["S_Stale"]?.extractionState, "stale")
            XCTAssertEqual(reloaded.strings["K_Manual"]?.extractionState, "manual")
            XCTAssertNil(reloaded.strings["%@ %@"]?.extractionState)
            XCTAssertNil(reloaded.strings["0"]?.extractionState)
        }
    }

    func testCLIPromoteManualDryRunPreviewsWithoutModifyingFile() throws {
        let original = """
        {
          "sourceLanguage" : "en",
          "strings" : {
            "Camera_Front" : {
              "generatesSymbol" : false,
              "localizations" : {
                "en" : {
                  "stringUnit" : {
                    "state" : "translated",
                    "value" : "Front"
                  }
                }
              }
            },
            "Hello, %@!" : {
              "localizations" : {
                "en" : {
                  "stringUnit" : {
                    "state" : "translated",
                    "value" : "Hello, %@!"
                  }
                }
              }
            },
            "%@ %@" : {
              "localizations" : {
                "en" : {
                  "stringUnit" : {
                    "state" : "translated",
                    "value" : "%@ %@"
                  }
                }
              }
            }
          },
          "version" : "1.0"
        }
        """

        try withTemporaryCatalog(original) { catalogURL in
            let payload = try runCLIJSON([
                "--file", catalogURL.path,
                "--format", "json",
                "promote-manual",
                "--dry-run"
            ])

            XCTAssertEqual(payload["dry_run"] as? Bool, true)
            XCTAssertEqual(payload["result"] as? String, "dry_run")
            XCTAssertEqual(payload["promoted_count"] as? Int, 2)
            XCTAssertEqual(payload["skipped_count"] as? Int, 1)

            let promoted = try XCTUnwrap(payload["promoted"] as? [[String: Any]])
            let byKey = Dictionary(uniqueKeysWithValues: promoted.compactMap { item -> (String, [String: Any])? in
                guard let key = item["key"] as? String else { return nil }
                return (key, item)
            })
            XCTAssertEqual(byKey["Camera_Front"]?["predicted_symbol"] as? String, "cameraFront")
            XCTAssertEqual(byKey["Camera_Front"]?["removed_generates_symbol_false"] as? Bool, true)
            XCTAssertEqual(byKey["Hello, %@!"]?["predicted_symbol"] as? String, "hello")

            let after = try String(contentsOf: catalogURL, encoding: .utf8)
            XCTAssertEqual(after, original)
        }
    }

    func testCLIPromoteManualSupportsSingleKeyPrefixIncludeStaleAndIncludeNonSymbol() throws {
        try withTemporaryCatalog(
            """
            {
              "sourceLanguage" : "en",
              "strings" : {
                "Camera_Front" : {
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Front"
                      }
                    }
                  }
                },
                "Camera_Stale" : {
                  "extractionState" : "stale",
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Stale"
                      }
                    }
                  }
                },
                "Other_Key" : {
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Other"
                      }
                    }
                  }
                },
                "%@ %@" : {
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "%@ %@"
                      }
                    }
                  }
                }
              },
              "version" : "1.0"
            }
            """
        ) { catalogURL in
            let stalePreview = try runCLIJSON([
                "--file", catalogURL.path,
                "--format", "json",
                "promote-manual",
                "--dry-run",
                "Camera_Stale"
            ])
            XCTAssertEqual(stalePreview["promoted_count"] as? Int, 0)
            let skipped = try XCTUnwrap(stalePreview["skipped"] as? [[String: Any]])
            XCTAssertEqual(skipped.first?["reason"] as? String, "stale_excluded")

            _ = try runCLIJSON([
                "--file", catalogURL.path,
                "--format", "json",
                "promote-manual",
                "--prefix", "Camera_",
                "--include-stale"
            ])

            var reloaded = try XCStringsCatalog.load(from: catalogURL)
            XCTAssertEqual(reloaded.strings["Camera_Front"]?.extractionState, "manual")
            XCTAssertEqual(reloaded.strings["Camera_Stale"]?.extractionState, "manual")
            XCTAssertNil(reloaded.strings["Other_Key"]?.extractionState)
            XCTAssertNil(reloaded.strings["%@ %@"]?.extractionState)

            _ = try runCLIJSON([
                "--file", catalogURL.path,
                "--format", "json",
                "promote-manual",
                "%@ %@",
                "--include-non-symbol"
            ])

            reloaded = try XCStringsCatalog.load(from: catalogURL)
            XCTAssertEqual(reloaded.strings["%@ %@"]?.extractionState, "manual")

            XCTAssertThrowsError(
                try XCStringsCLI(outputHandler: { _ in }).run(arguments: [
                    "--file", catalogURL.path,
                    "promote-manual",
                    "Other_Key",
                    "--prefix", "Other_"
                ])
            )
        }
    }

    func testCLIUnusedFiltersByExtractionStateAndUsesGeneratedFuncSymbols() throws {
        try withTemporaryWorkspace(
            catalog: """
            {
              "sourceLanguage" : "en",
              "strings" : {
                "DRIVE_COUNT" : {
                  "extractionState" : "manual",
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "%lld drives"
                      }
                    }
                  }
                },
                "UNUSED_MANUAL" : {
                  "extractionState" : "manual",
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Unused Manual"
                      }
                    }
                  }
                },
                "%@ %@" : {
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "%@ %@"
                      }
                    }
                  }
                },
                "STALE_KEY" : {
                  "extractionState" : "stale",
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Stale"
                      }
                    }
                  }
                }
              },
              "version" : "1.0"
            }
            """,
            sourceFiles: [
                "View.swift": """
                import SwiftUI
                struct ContentView: View {
                    var body: some View { Text(.driveCount(2)) }
                }
                """
            ],
            generatedFiles: [
                "GeneratedStringSymbols_Localizable.swift": #"""
                nonisolated extension LocalizedStringResource {
                    static func driveCount(_ arg1: Int) -> LocalizedStringResource {
                        LocalizedStringResource("DRIVE_COUNT", defaultValue: "\(arg1, specifier: "%lld")", table: "Localizable", bundle: resourceBundleDescription)
                    }
                }
                """#
            ]
        ) { catalogURL, sourceRoot, buildRoot in
            let manualUnused = try runCLIJSON([
                "--file", catalogURL.path,
                "--format", "json",
                "unused",
                "--extraction-state", "manual",
                "--source-root", sourceRoot.path,
                "--build-root", buildRoot.path
            ])

            XCTAssertEqual(manualUnused["count"] as? Int, 1)
            let manualItems = try XCTUnwrap(manualUnused["items"] as? [[String: Any]])
            XCTAssertEqual(manualItems.compactMap { $0["key"] as? String }, ["UNUSED_MANUAL"])

            let autoUnused = try runCLIJSON([
                "--file", catalogURL.path,
                "--format", "json",
                "unused",
                "--extraction-state", "automatic",
                "--source-root", sourceRoot.path,
                "--build-root", buildRoot.path
            ])
            let autoItems = try XCTUnwrap(autoUnused["items"] as? [[String: Any]])
            XCTAssertEqual(autoItems.compactMap { $0["key"] as? String }, ["%@ %@"])
        }
    }

    func testCLIDeleteUnusedDefaultsToManualSupportsDryRunAndPreservesAutomaticKeys() throws {
        let catalogText = """
        {
          "sourceLanguage" : "en",
          "strings" : {
            "Z_Used_Func" : {
              "extractionState" : "manual",
              "localizations" : {
                "en" : {
                  "stringUnit" : {
                    "state" : "translated",
                    "value" : "%lld items"
                  }
                }
              }
            },
            "%@ %@" : {
              "localizations" : {
                "en" : {
                  "stringUnit" : {
                    "state" : "translated",
                    "value" : "%@ %@"
                  }
                }
              }
            },
            "M_Unused_One" : {
              "extractionState" : "manual",
              "localizations" : {
                "en" : {
                  "stringUnit" : {
                    "state" : "translated",
                    "value" : "Unused 1"
                  }
                }
              }
            },
            "A_Unused_Two" : {
              "extractionState" : "manual",
              "localizations" : {
                "en" : {
                  "stringUnit" : {
                    "state" : "translated",
                    "value" : "Unused 2"
                  }
                }
              }
            }
          },
          "version" : "1.0"
        }
        """

        try withTemporaryWorkspace(
            catalog: catalogText,
            sourceFiles: [
                "Screen.swift": """
                struct Screen {
                    let text = String(localized: .zUsedFunc(3))
                }
                """
            ],
            generatedFiles: [
                "GeneratedStringSymbols_Localizable.swift": #"""
                nonisolated extension LocalizedStringResource {
                    static func zUsedFunc(_ arg1: Int) -> LocalizedStringResource {
                        LocalizedStringResource("Z_Used_Func", defaultValue: "\(arg1, specifier: "%lld")", table: "Localizable", bundle: resourceBundleDescription)
                    }
                }
                """#
            ]
        ) { catalogURL, sourceRoot, buildRoot in
            let dryRunPayload = try runCLIJSON([
                "--file", catalogURL.path,
                "--format", "json",
                "delete-unused",
                "--source-root", sourceRoot.path,
                "--build-root", buildRoot.path,
                "--dry-run"
            ])

            XCTAssertEqual(dryRunPayload["command"] as? String, "delete-unused")
            XCTAssertEqual(dryRunPayload["dry_run"] as? Bool, true)
            XCTAssertEqual(dryRunPayload["result"] as? String, "dry_run")
            XCTAssertEqual(dryRunPayload["deleted_keys"] as? [String], ["A_Unused_Two", "M_Unused_One"])
            let filters = try XCTUnwrap(dryRunPayload["filters"] as? [String: Any])
            XCTAssertEqual(filters["extraction_state"] as? String, "manual")

            XCTAssertEqual(try String(contentsOf: catalogURL, encoding: .utf8), catalogText)

            let deletePayload = try runCLIJSON([
                "--file", catalogURL.path,
                "--format", "json",
                "delete-unused",
                "--source-root", sourceRoot.path,
                "--build-root", buildRoot.path
            ])
            XCTAssertEqual(deletePayload["dry_run"] as? Bool, false)
            XCTAssertEqual(deletePayload["result"] as? String, "updated")
            XCTAssertEqual(deletePayload["deleted_keys"] as? [String], ["A_Unused_Two", "M_Unused_One"])

            let updatedText = try String(contentsOf: catalogURL, encoding: .utf8)
            XCTAssertLessThan(
                try XCTUnwrap(updatedText.range(of: "\"Z_Used_Func\"")).lowerBound,
                try XCTUnwrap(updatedText.range(of: "\"%@ %@\"")).lowerBound
            )

            let reloaded = try XCStringsCatalog.load(from: catalogURL)
            XCTAssertEqual(reloaded.sortedKeys(), ["%@ %@", "Z_Used_Func"])
        }
    }

    func testCLIDeleteUnusedSupportsPrefixAndExtractionStateAll() throws {
        try withTemporaryWorkspace(
            catalog: """
            {
              "sourceLanguage" : "en",
              "strings" : {
                "Keep_Used" : {
                  "extractionState" : "manual",
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Keep"
                      }
                    }
                  }
                },
                "Foo_Unused" : {
                  "extractionState" : "manual",
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Foo"
                      }
                    }
                  }
                },
                "Bar_Unused" : {
                  "extractionState" : "manual",
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Bar"
                      }
                    }
                  }
                },
                "%@ %@" : {
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "%@ %@"
                      }
                    }
                  }
                }
              },
              "version" : "1.0"
            }
            """,
            sourceFiles: [
                "Keep.swift": """
                let keep = String(localized: .keepUsed)
                """
            ],
            generatedFiles: [:]
        ) { catalogURL, sourceRoot, _ in
            _ = try runCLIJSON([
                "--file", catalogURL.path,
                "--format", "json",
                "delete-unused",
                "--prefix", "Foo_",
                "--source-root", sourceRoot.path
            ])

            var reloaded = try XCStringsCatalog.load(from: catalogURL)
            XCTAssertEqual(reloaded.sortedKeys(), ["%@ %@", "Bar_Unused", "Keep_Used"])

            let allPayload = try runCLIJSON([
                "--file", catalogURL.path,
                "--format", "json",
                "delete-unused",
                "--extraction-state", "all",
                "--source-root", sourceRoot.path
            ])
            XCTAssertEqual(allPayload["deleted_keys"] as? [String], ["%@ %@", "Bar_Unused"])

            reloaded = try XCStringsCatalog.load(from: catalogURL)
            XCTAssertEqual(reloaded.sortedKeys(), ["Keep_Used"])
        }
    }

    func testCLIRenameRepositionsInSortedCatalogAndPreservesRawEntry() throws {
        let sortedCatalog = """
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
            "C_Third" : {
              "comment" : "Keep verbatim",
              "customMeta" : 42,
              "extractionState" : "manual",
              "localizations" : {
                "ko" : {
                  "stringUnit" : {
                    "state" : "translated",
                    "value" : "셋째"
                  }
                },
                "en" : {
                  "stringUnit" : {
                    "state" : "translated",
                    "value" : "Third"
                  }
                }
              }
            },
            "E_Fifth" : {
              "localizations" : {
                "en" : {
                  "stringUnit" : {
                    "state" : "translated",
                    "value" : "Fifth"
                  }
                }
              }
            }
          },
          "version" : "1.0"
        }
        """

        try withTemporaryCatalog(sortedCatalog) { catalogURL in
            let dryRun = try runCLIJSON([
                "--file", catalogURL.path,
                "--format", "json",
                "rename",
                "C_Third",
                "Z_Renamed",
                "--dry-run"
            ])
            XCTAssertEqual(dryRun["dry_run"] as? Bool, true)
            XCTAssertEqual(dryRun["result"] as? String, "dry_run")
            XCTAssertEqual(dryRun["repositioned"] as? Bool, true)
            XCTAssertEqual(try String(contentsOf: catalogURL, encoding: .utf8), sortedCatalog)

            let renamed = try runCLIJSON([
                "--file", catalogURL.path,
                "--format", "json",
                "rename",
                "C_Third",
                "Z_Renamed"
            ])
            XCTAssertEqual(renamed["result"] as? String, "renamed")
            XCTAssertEqual(renamed["repositioned"] as? Bool, true)

            let updated = try String(contentsOf: catalogURL, encoding: .utf8)
            XCTAssertNil(updated.range(of: "\"C_Third\""))
            let aPos = try XCTUnwrap(updated.range(of: "\"A_First\"")).lowerBound
            let ePos = try XCTUnwrap(updated.range(of: "\"E_Fifth\"")).lowerBound
            let zPos = try XCTUnwrap(updated.range(of: "\"Z_Renamed\"")).lowerBound
            XCTAssertLessThan(aPos, ePos)
            XCTAssertLessThan(ePos, zPos)

            let zSlice = String(updated[zPos...])
            XCTAssertLessThan(
                try XCTUnwrap(zSlice.range(of: "\"ko\" : {")).lowerBound,
                try XCTUnwrap(zSlice.range(of: "\"en\" : {")).lowerBound
            )

            let reloaded = try XCStringsCatalog.load(from: catalogURL)
            XCTAssertNil(reloaded.strings["C_Third"])
            XCTAssertEqual(reloaded.strings["Z_Renamed"]?.comment, "Keep verbatim")
            XCTAssertEqual(reloaded.strings["Z_Renamed"]?.extractionState, "manual")
            XCTAssertEqual(reloaded.strings["Z_Renamed"]?.extras["customMeta"], .number(.int(42)))

            XCTAssertThrowsError(
                try XCStringsCLI(outputHandler: { _ in }).run(arguments: [
                    "--file", catalogURL.path,
                    "rename", "Z_Renamed", "A_First"
                ])
            )
            XCTAssertThrowsError(
                try XCStringsCLI(outputHandler: { _ in }).run(arguments: [
                    "--file", catalogURL.path,
                    "rename", "Missing_Key", "New_Key"
                ])
            )
            XCTAssertThrowsError(
                try XCStringsCLI(outputHandler: { _ in }).run(arguments: [
                    "--file", catalogURL.path,
                    "rename", "A_First", "A_First"
                ])
            )
        }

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
                        "value" : "Last"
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
            let renamed = try runCLIJSON([
                "--file", catalogURL.path,
                "--format", "json",
                "rename",
                "Z_Last",
                "B_Renamed"
            ])
            XCTAssertEqual(renamed["repositioned"] as? Bool, false)

            let updated = try String(contentsOf: catalogURL, encoding: .utf8)
            XCTAssertLessThan(
                try XCTUnwrap(updated.range(of: "\"B_Renamed\"")).lowerBound,
                try XCTUnwrap(updated.range(of: "\"A_First\"")).lowerBound
            )
        }
    }

    func testCLISortReordersTopLevelKeysInXcodeLiteralOrderAndSupportsDryRun() throws {
        let unsorted = """
        {
          "sourceLanguage" : "en",
          "strings" : {
            "z_lower" : {
              "localizations" : {
                "en" : {
                  "stringUnit" : {
                    "state" : "translated",
                    "value" : "z"
                  }
                }
              }
            },
            "Camera_Front" : {
              "comment" : "Keep entry body untouched",
              "localizations" : {
                "ko" : {
                  "stringUnit" : {
                    "state" : "translated",
                    "value" : "전면"
                  }
                },
                "en" : {
                  "stringUnit" : {
                    "state" : "translated",
                    "value" : "Front"
                  }
                }
              }
            },
            "CAMERA_BACK" : {
              "extractionState" : "manual"
            },
            "2_two" : {

            },
            "10_ten" : {

            },
            "_underscore" : {

            },
            "%@ %@" : {

            },
            "가나다" : {

            }
          },
          "version" : "1.0"
        }
        """

        try withTemporaryCatalog(unsorted) { catalogURL in
            let dryRun = try runCLIJSON([
                "--file", catalogURL.path,
                "--format", "json",
                "sort",
                "--dry-run"
            ])
            XCTAssertEqual(dryRun["dry_run"] as? Bool, true)
            XCTAssertEqual(dryRun["result"] as? String, "dry_run")
            XCTAssertEqual(dryRun["already_sorted"] as? Bool, false)
            XCTAssertEqual(dryRun["key_count"] as? Int, 8)
            XCTAssertGreaterThan(dryRun["moved_count"] as? Int ?? 0, 0)
            XCTAssertEqual(try String(contentsOf: catalogURL, encoding: .utf8), unsorted)

            let sorted = try runCLIJSON([
                "--file", catalogURL.path,
                "--format", "json",
                "sort"
            ])
            XCTAssertEqual(sorted["dry_run"] as? Bool, false)
            XCTAssertEqual(sorted["result"] as? String, "sorted")
            XCTAssertEqual(sorted["already_sorted"] as? Bool, false)

            let updated = try String(contentsOf: catalogURL, encoding: .utf8)
            let expectedOrder = [
                "\"%@ %@\"",
                "\"10_ten\"",
                "\"2_two\"",
                "\"CAMERA_BACK\"",
                "\"Camera_Front\"",
                "\"_underscore\"",
                "\"z_lower\"",
                "\"가나다\""
            ]
            let positions = try expectedOrder.map { token in
                try XCTUnwrap(updated.range(of: token)).lowerBound
            }
            for index in 1..<positions.count {
                XCTAssertLessThan(positions[index - 1], positions[index])
            }

            let cameraStart = try XCTUnwrap(updated.range(of: "\"Camera_Front\"")).lowerBound
            let underscoreStart = try XCTUnwrap(updated.range(of: "\"_underscore\"")).lowerBound
            let cameraSlice = String(updated[cameraStart..<underscoreStart])
            XCTAssertTrue(cameraSlice.contains("\"comment\" : \"Keep entry body untouched\""))
            XCTAssertLessThan(
                try XCTUnwrap(cameraSlice.range(of: "\"ko\" : {")).lowerBound,
                try XCTUnwrap(cameraSlice.range(of: "\"en\" : {")).lowerBound
            )

            let secondRun = try runCLIJSON([
                "--file", catalogURL.path,
                "--format", "json",
                "sort"
            ])
            XCTAssertEqual(secondRun["already_sorted"] as? Bool, true)
            XCTAssertEqual(secondRun["result"] as? String, "no_changes")
            XCTAssertEqual(secondRun["moved_count"] as? Int, 0)
            XCTAssertEqual(try String(contentsOf: catalogURL, encoding: .utf8), updated)
        }
    }

    func testCLIHelpIncludesPromoteManualAndDeleteUnused() throws {
        var promoteHelp = ""
        try XCStringsCLI(outputHandler: { promoteHelp += $0 }).run(arguments: [
            "--format", "plain",
            "promote-manual",
            "--help"
        ])
        XCTAssertTrue(promoteHelp.contains("Command: promote-manual"))
        XCTAssertTrue(promoteHelp.contains("--include-stale"))
        XCTAssertTrue(promoteHelp.contains("--include-non-symbol"))
        XCTAssertTrue(promoteHelp.contains("--dry-run"))

        var deleteUnusedHelp = ""
        try XCStringsCLI(outputHandler: { deleteUnusedHelp += $0 }).run(arguments: [
            "--format", "plain",
            "delete-unused",
            "--help"
        ])
        XCTAssertTrue(deleteUnusedHelp.contains("Command: delete-unused"))
        XCTAssertTrue(deleteUnusedHelp.contains("--extraction-state"))
        XCTAssertTrue(deleteUnusedHelp.contains("--dry-run"))

        var renameHelp = ""
        try XCStringsCLI(outputHandler: { renameHelp += $0 }).run(arguments: [
            "--format", "plain",
            "rename",
            "--help"
        ])
        XCTAssertTrue(renameHelp.contains("Command: rename"))
        XCTAssertTrue(renameHelp.contains("--dry-run"))

        var sortHelp = ""
        try XCStringsCLI(outputHandler: { sortHelp += $0 }).run(arguments: [
            "--format", "plain",
            "sort",
            "--help"
        ])
        XCTAssertTrue(sortHelp.contains("Command: sort"))
        XCTAssertTrue(sortHelp.contains("--dry-run"))
    }

    func testCLIDeleteUnusedRejectsNonexistentSourceRootOrBuildRoot() throws {
        let catalogText = """
        {
          "sourceLanguage" : "en",
          "strings" : {
            "KEEP_ME" : {
              "extractionState" : "manual",
              "localizations" : {
                "en" : {
                  "stringUnit" : {
                    "state" : "translated",
                    "value" : "Keep"
                  }
                }
              }
            }
          },
          "version" : "1.0"
        }
        """

        try withTemporaryWorkspace(
            catalog: catalogText,
            sourceFiles: [:],
            generatedFiles: [:]
        ) { catalogURL, sourceRoot, _ in
            let missingSource = sourceRoot.appendingPathComponent("does-not-exist").path
            let missingBuild = sourceRoot.appendingPathComponent("missing-derived-data").path

            XCTAssertThrowsError(
                try XCStringsCLI(outputHandler: { _ in }).run(arguments: [
                    "--file", catalogURL.path,
                    "delete-unused",
                    "--source-root", missingSource
                ])
            )
            XCTAssertEqual(try String(contentsOf: catalogURL, encoding: .utf8), catalogText)

            XCTAssertThrowsError(
                try XCStringsCLI(outputHandler: { _ in }).run(arguments: [
                    "--file", catalogURL.path,
                    "delete-unused",
                    "--source-root", sourceRoot.path,
                    "--build-root", missingBuild
                ])
            )
            XCTAssertEqual(try String(contentsOf: catalogURL, encoding: .utf8), catalogText)

            XCTAssertThrowsError(
                try XCStringsCLI(outputHandler: { _ in }).run(arguments: [
                    "--file", catalogURL.path,
                    "unused",
                    "--source-root", missingSource
                ])
            )
        }
    }

    func testCLISortRejectsDuplicateKeysWithoutCrashing() throws {
        try withTemporaryCatalog(
            """
            {
              "sourceLanguage" : "en",
              "strings" : {
                "Z" : {},
                "A" : {},
                "Z" : {}
              },
              "version" : "1.0"
            }
            """
        ) { catalogURL in
            XCTAssertThrowsError(
                try XCStringsCLI(outputHandler: { _ in }).run(arguments: [
                    "--file", catalogURL.path,
                    "sort",
                    "--dry-run"
                ])
            )
        }
    }

    func testCLIEditorDoesNotEscapeSlashesAndPreservesCRLFIndentation() throws {
        let crlfCatalog = [
            "{",
            "  \"sourceLanguage\" : \"en\",",
            "  \"strings\" : {",
            "    \"Z_Last\" : {",
            "      \"localizations\" : {",
            "        \"en\" : {",
            "          \"stringUnit\" : {",
            "            \"state\" : \"translated\",",
            "            \"value\" : \"Last\"",
            "          }",
            "        }",
            "      }",
            "    }",
            "  },",
            "  \"version\" : \"1.0\"",
            "}"
        ].joined(separator: "\r\n")

        try withTemporaryCatalog(crlfCatalog) { catalogURL in
            let cli = XCStringsCLI(outputHandler: { _ in })
            try cli.run(arguments: [
                "--file", catalogURL.path,
                "add",
                "Speed_km/h",
                "--translation", "en=km/h"
            ])
            try cli.run(arguments: [
                "--file", catalogURL.path,
                "set",
                "API/URL",
                "en",
                "https://example.com/a/b"
            ])
            try cli.run(arguments: [
                "--file", catalogURL.path,
                "promote-manual",
                "Z_Last"
            ])

            let updated = try String(contentsOf: catalogURL, encoding: .utf8)
            XCTAssertFalse(updated.contains("\\/"))
            XCTAssertTrue(updated.contains("    \"Speed_km/h\" : {"))
            XCTAssertTrue(updated.contains("    \"API/URL\" : {"))
            XCTAssertTrue(updated.contains("      \"extractionState\" : \"manual\""))
        }
    }

    func testCLINextStepsPreserveFileAndScopeFlags() throws {
        try withTemporaryWorkspace(
            catalog: """
            {
              "sourceLanguage" : "en",
              "strings" : {
                "Foo_Unused" : {
                  "extractionState" : "manual",
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Unused"
                      }
                    }
                  }
                }
              },
              "version" : "1.0"
            }
            """,
            sourceFiles: [:],
            generatedFiles: [:]
        ) { catalogURL, sourceRoot, buildRoot in
            let deleteDryRun = try runCLIJSON([
                "--file", catalogURL.path,
                "--format", "json",
                "delete-unused",
                "--prefix", "Foo_",
                "--source-root", sourceRoot.path,
                "--build-root", buildRoot.path,
                "--dry-run"
            ])
            let deleteSteps = try XCTUnwrap(deleteDryRun["next_steps"] as? [String])
            let firstDeleteStep = try XCTUnwrap(deleteSteps.first)
            XCTAssertTrue(firstDeleteStep.contains("--file "))
            XCTAssertTrue(firstDeleteStep.contains("--prefix Foo_"))
            XCTAssertTrue(firstDeleteStep.contains("--source-root "))
            XCTAssertTrue(firstDeleteStep.contains("--build-root "))

            let unusedPayload = try runCLIJSON([
                "--file", catalogURL.path,
                "--format", "json",
                "unused",
                "--prefix", "Foo_",
                "--extraction-state", "manual",
                "--source-root", sourceRoot.path,
                "--build-root", buildRoot.path
            ])
            let unusedSteps = try XCTUnwrap(unusedPayload["next_steps"] as? [String])
            XCTAssertTrue(unusedSteps.allSatisfy { $0.contains("--file ") && $0.contains("--source-root ") && $0.contains("--build-root ") })
        }
    }

    func testCLIArgumentParsingHandlesDoubleDashHelpAndOptionValues() throws {
        try withTemporaryCatalog(
            """
            {
              "sourceLanguage" : "en",
              "strings" : {
                "--prefix-key" : {
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Initial"
                      }
                    }
                  }
                },
                "help_key" : {
                  "localizations" : {
                    "en" : {
                      "stringUnit" : {
                        "state" : "translated",
                        "value" : "Help"
                      }
                    }
                  }
                }
              },
              "version" : "1.0"
            }
            """
        ) { catalogURL in
            try XCStringsCLI(outputHandler: { _ in }).run(arguments: [
                "--file", catalogURL.path,
                "set",
                "help_key",
                "en",
                "--",
                "--help"
            ])
            let reloaded = try XCStringsCatalog.load(from: catalogURL)
            XCTAssertEqual(try reloaded.value(for: "help_key", locale: "en"), "--help")

            let prefixHelpPayload = try runCLIJSON([
                "--file", catalogURL.path,
                "--format", "json",
                "--prefix", "help",
                "list"
            ])
            XCTAssertEqual(prefixHelpPayload["command"] as? String, "list")
            XCTAssertEqual(prefixHelpPayload["count"] as? Int, 1)

            let dashPrefixPayload = try runCLIJSON([
                "--file", catalogURL.path,
                "--format", "json",
                "list",
                "--prefix", "--"
            ])
            XCTAssertEqual(dashPrefixPayload["command"] as? String, "list")
            XCTAssertEqual(dashPrefixPayload["count"] as? Int, 1)

            var shortHelp = ""
            try XCStringsCLI(outputHandler: { shortHelp += $0 }).run(arguments: [
                "--format", "plain",
                "-h",
                "promote-manual"
            ])
            XCTAssertTrue(shortHelp.contains("Command: promote-manual"))

            var optionBeforeHelp = ""
            try XCStringsCLI(outputHandler: { optionBeforeHelp += $0 }).run(arguments: [
                "--format", "plain",
                "--source-root", "/tmp",
                "unused",
                "--help"
            ])
            XCTAssertTrue(optionBeforeHelp.contains("Command: unused"))

            XCTAssertThrowsError(
                try XCStringsCLI(outputHandler: { _ in }).run(arguments: [
                    "--file", catalogURL.path,
                    "locales",
                    "--bogus-flag"
                ])
            )
        }
    }

    private func runCLIJSON(_ arguments: [String]) throws -> [String: Any] {
        var output = ""
        let cli = XCStringsCLI(outputHandler: { output += $0 })
        try cli.run(arguments: arguments)
        let data = Data(output.utf8)
        let object = try JSONSerialization.jsonObject(with: data)
        return try XCTUnwrap(object as? [String: Any])
    }

    private func withTemporaryWorkspace(
        catalog: String,
        sourceFiles: [String: String],
        generatedFiles: [String: String],
        body: (URL, URL, URL) throws -> Void
    ) throws {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let sourceRoot = tempDirectory.appendingPathComponent("Repo", isDirectory: true)
        let buildRoot = tempDirectory.appendingPathComponent("DerivedData", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: buildRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let catalogURL = tempDirectory.appendingPathComponent("Localizable.xcstrings")
        try catalog.write(to: catalogURL, atomically: true, encoding: .utf8)

        for (name, contents) in sourceFiles {
            let fileURL = sourceRoot.appendingPathComponent(name)
            try contents.write(to: fileURL, atomically: true, encoding: .utf8)
        }

        for (name, contents) in generatedFiles {
            let fileURL = buildRoot.appendingPathComponent(name)
            try contents.write(to: fileURL, atomically: true, encoding: .utf8)
        }

        try body(catalogURL, sourceRoot, buildRoot)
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

import Foundation

struct KeyUsageReport: Equatable {
    let key: String
    let symbol: String
    let generatedSymbolDefinitions: [String]
    let symbolUsages: [String]
    let rawKeyUsages: [String]

    var isUnusedCandidate: Bool {
        symbolUsages.isEmpty && rawKeyUsages.isEmpty
    }
}

struct CatalogUsageScanner {
    private struct SourceFile {
        let path: String
        let contents: String
    }

    private let sourceFiles: [SourceFile]
    private let generatedSymbolFiles: [SourceFile]

    init(sourceRoot: URL, buildRoot: URL?) {
        self.sourceFiles = Self.loadFiles(
            under: sourceRoot,
            allowedExtensions: ["swift", "m", "mm", "h", "hpp"],
            fileNamePrefix: nil
        )

        if let buildRoot {
            self.generatedSymbolFiles = Self.loadFiles(
                under: buildRoot,
                allowedExtensions: ["swift"],
                fileNamePrefix: "GeneratedStringSymbols_"
            )
        } else {
            self.generatedSymbolFiles = []
        }
    }

    func report(for key: String) -> KeyUsageReport {
        let symbol = Self.keyToSymbol(key)
        let symbolRegex = try? NSRegularExpression(
            pattern: "(?:\\.|LocalizedStringResource\\.)\(NSRegularExpression.escapedPattern(for: symbol))\\b"
        )
        let generatedRegex = try? NSRegularExpression(
            pattern: "static\\s+var\\s+\(NSRegularExpression.escapedPattern(for: symbol))\\s*:\\s*LocalizedStringResource"
        )

        let generatedSymbolDefinitions: [String] = generatedSymbolFiles.compactMap { file -> String? in
            guard Self.matches(regex: generatedRegex, in: file.contents) else {
                return nil
            }
            return file.path
        }

        let symbolUsages: [String] = sourceFiles.compactMap { file -> String? in
            guard Self.matches(regex: symbolRegex, in: file.contents) else {
                return nil
            }
            return file.path
        }

        let rawKeyUsages: [String] = sourceFiles.compactMap { file -> String? in
            guard file.contents.contains(key) else {
                return nil
            }
            return file.path
        }

        return KeyUsageReport(
            key: key,
            symbol: symbol,
            generatedSymbolDefinitions: generatedSymbolDefinitions.sorted(),
            symbolUsages: symbolUsages.sorted(),
            rawKeyUsages: rawKeyUsages.sorted()
        )
    }

    func unusedKeys(_ keys: [String]) -> [String] {
        keys.filter { report(for: $0).isUnusedCandidate }
    }

    static func keyToSymbol(_ key: String) -> String {
        let parts = key
            .split(separator: "_")
            .map { String($0).lowercased() }

        guard let first = parts.first else {
            return ""
        }

        let tail = parts.dropFirst().map { part in
            guard let firstCharacter = part.first else { return "" }
            return firstCharacter.uppercased() + part.dropFirst()
        }

        return ([first] + tail).joined()
    }

    private static func loadFiles(
        under root: URL,
        allowedExtensions: Set<String>,
        fileNamePrefix: String?
    ) -> [SourceFile] {
        guard FileManager.default.fileExists(atPath: root.path) else {
            return []
        }

        let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )

        var files: [SourceFile] = []

        while let fileURL = enumerator?.nextObject() as? URL {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey]),
                  values.isRegularFile == true else {
                continue
            }

            let fileExtension = fileURL.pathExtension.lowercased()
            guard allowedExtensions.contains(fileExtension) else {
                continue
            }

            if let fileNamePrefix,
               !fileURL.lastPathComponent.hasPrefix(fileNamePrefix) {
                continue
            }

            guard let contents = try? String(contentsOf: fileURL, encoding: .utf8) else {
                continue
            }

            files.append(SourceFile(path: fileURL.path, contents: contents))
        }

        return files
    }

    private static func matches(regex: NSRegularExpression?, in contents: String) -> Bool {
        guard let regex else {
            return false
        }

        let range = NSRange(contents.startIndex..<contents.endIndex, in: contents)
        return regex.firstMatch(in: contents, options: [], range: range) != nil
    }
}

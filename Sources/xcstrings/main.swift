import Foundation
import XCStringsKit

let arguments = Array(CommandLine.arguments.dropFirst())

do {
    try XCStringsCLI().run(arguments: arguments)
} catch {
    let format = XCStringsCLI.outputFormat(from: arguments)
    let message = XCStringsCLI.renderError(error, format: format)
    FileHandle.standardError.write(Data(message.utf8))
    exit(1)
}

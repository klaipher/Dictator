import Foundation
import CoreServices
import UniformTypeIdentifiers

enum LocalAgentCompatibility {
    static var jsonWritingOptions: JSONSerialization.WritingOptions {
        var options: JSONSerialization.WritingOptions = [.sortedKeys]
        if #available(macOS 10.15, *) {
            options.insert(.withoutEscapingSlashes)
        }
        return options
    }

    static func mimeType(for name: String) -> String {
        let fileExtension = (name as NSString).pathExtension
        return UTType(filenameExtension: fileExtension)?.preferredMIMEType ?? "application/octet-stream"
    }
}

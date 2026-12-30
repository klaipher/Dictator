import Foundation
import XCTest

/// The JSON of a value. One that cannot be written fails the test at the line that asked for it.
func jsonData(_ object: Any, file: StaticString = #filePath, line: UInt = #line) -> Data {
    do {
        return try JSONSerialization.data(withJSONObject: object)
    } catch {
        XCTFail("not JSON: \(error)", file: file, line: line)
        return Data()
    }
}

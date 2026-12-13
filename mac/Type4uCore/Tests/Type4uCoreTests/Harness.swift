import Foundation

struct TestFailure: Error, CustomStringConvertible {
    let message: String
    let file: StaticString
    let line: UInt

    var description: String { "\(message) (\(file):\(line))" }
}

final class TestContext {
    private(set) var failures = 0
    private(set) var checks = 0

    func check(
        _ condition: Bool,
        _ message: @autoclosure () -> String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        checks += 1
        if !condition {
            failures += 1
            print("  ✗ \(message()) (\(file):\(line))")
        }
    }

    func run(_ name: String, _ body: () throws -> Void) {
        do {
            try body()
            print("  ✓ \(name)")
        } catch {
            failures += 1
            print("  ✗ \(name): \(error)")
        }
    }
}

func require<T>(
    _ value: T?,
    _ message: String = "required value was nil",
    file: StaticString = #filePath,
    line: UInt = #line
) throws -> T {
    guard let value else {
        throw TestFailure(message: message, file: file, line: line)
    }
    return value
}

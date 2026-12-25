import Foundation

public struct AssertionFailure: Error, CustomStringConvertible, Sendable {
    public let message: String
    public let file: String
    public let line: UInt

    public init(_ message: String, file: String = #filePath, line: UInt = #line) {
        self.message = message
        self.file = file
        self.line = line
    }

    public var description: String {
        "\(URL(fileURLWithPath: file).lastPathComponent):\(line): \(message)"
    }
}

public struct TestCase: Sendable {
    public let name: String
    public let body: @Sendable () throws -> Void

    public init(_ name: String, _ body: @escaping @Sendable () throws -> Void) {
        self.name = name
        self.body = body
    }
}

public struct TestSuite: Sendable {
    public let name: String
    public let cases: [TestCase]

    public init(_ name: String, cases: [TestCase]) {
        self.name = name
        self.cases = cases
    }
}

public func expect(
    _ condition: @autoclosure () -> Bool,
    _ message: @autoclosure () -> String = "Condition was false",
    file: String = #filePath,
    line: UInt = #line
) throws {
    if !condition() {
        throw AssertionFailure(message(), file: file, line: line)
    }
}

public func expectEqual<T: Equatable>(
    _ lhs: T,
    _ rhs: T,
    _ message: @autoclosure () -> String = "",
    file: String = #filePath,
    line: UInt = #line
) throws {
    if lhs != rhs {
        let extra = message()
        let detail = extra.isEmpty ? "" : " (\(extra))"
        throw AssertionFailure("Expected \(lhs) == \(rhs)\(detail)", file: file, line: line)
    }
}

public func expectNotEqual<T: Equatable>(
    _ lhs: T,
    _ rhs: T,
    _ message: @autoclosure () -> String = "",
    file: String = #filePath,
    line: UInt = #line
) throws {
    if lhs == rhs {
        let extra = message()
        let detail = extra.isEmpty ? "" : " (\(extra))"
        throw AssertionFailure("Expected \(lhs) != \(rhs)\(detail)", file: file, line: line)
    }
}

public func expectApproxEqual(
    _ lhs: Double,
    _ rhs: Double,
    accuracy: Double = 1e-6,
    _ message: @autoclosure () -> String = "",
    file: String = #filePath,
    line: UInt = #line
) throws {
    if abs(lhs - rhs) > accuracy {
        let extra = message()
        let detail = extra.isEmpty ? "" : " (\(extra))"
        throw AssertionFailure("Expected \(lhs) ≈ \(rhs) (±\(accuracy))\(detail)", file: file, line: line)
    }
}

public func expectNil<T>(
    _ value: T?,
    _ message: @autoclosure () -> String = "",
    file: String = #filePath,
    line: UInt = #line
) throws {
    if let value {
        let extra = message()
        let detail = extra.isEmpty ? "" : " (\(extra))"
        throw AssertionFailure("Expected nil, got \(value)\(detail)", file: file, line: line)
    }
}

public func expectNotNil<T>(
    _ value: T?,
    _ message: @autoclosure () -> String = "",
    file: String = #filePath,
    line: UInt = #line
) throws -> T {
    guard let value else {
        let extra = message()
        let detail = extra.isEmpty ? "" : " (\(extra))"
        throw AssertionFailure("Expected non-nil value\(detail)", file: file, line: line)
    }
    return value
}

public func expectThrows<E: Error>(
    _ errorType: E.Type = Error.self,
    _ message: @autoclosure () -> String = "Expected expression to throw",
    file: String = #filePath,
    line: UInt = #line,
    _ body: () throws -> Void
) throws {
    do {
        try body()
    } catch is E {
        return
    } catch {
        throw AssertionFailure("Expected error of type \(E.self), got \(error)", file: file, line: line)
    }
    throw AssertionFailure(message(), file: file, line: line)
}

public func fail(
    _ message: String,
    file: String = #filePath,
    line: UInt = #line
) throws -> Never {
    throw AssertionFailure(message, file: file, line: line)
}

public enum TestRunner {
    public static func run(suites: [TestSuite], filter: String? = nil) -> Int32 {
        var passed = 0
        var failed = 0
        var skipped = 0

        for suite in suites {
            for testCase in suite.cases {
                let fullName = "\(suite.name).\(testCase.name)"
                if let filter, !filter.isEmpty, !fullName.localizedCaseInsensitiveContains(filter) {
                    skipped += 1
                    continue
                }
                do {
                    try testCase.body()
                    passed += 1
                } catch {
                    failed += 1
                    fputs("FAIL \(fullName): \(error)\n", stderr)
                }
            }
        }

        let summary = "Test run finished: \(passed) passed, \(failed) failed" + (skipped > 0 ? ", \(skipped) filtered" : "")
        print(summary)
        return failed == 0 ? 0 : 1
    }
}

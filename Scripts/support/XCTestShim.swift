import Foundation

// Implémentation minimale d'XCTest, utilisée uniquement par
// Scripts/run-tests.sh pour exécuter la suite sans Xcode.
//
// XCTest.framework est livré avec Xcode, pas avec les Command Line Tools :
// sur une machine qui n'a que ces dernières, `swift test` ne peut pas éditer
// les liens. Ce substitut expose les mêmes signatures que les assertions
// employées par la suite, si bien que les fichiers de test sont **les mêmes**
// dans les deux environnements — aucune duplication, aucun risque de dérive.

final class TestFailure {
    let message: String
    let file: String
    let line: UInt
    init(message: String, file: StaticString, line: UInt) {
        self.message = message
        self.file = URL(fileURLWithPath: "\(file)").lastPathComponent
        self.line = line
    }
}

final class TestContext {
    static var failures: [TestFailure] = []
    static func record(_ message: String, _ file: StaticString, _ line: UInt) {
        failures.append(TestFailure(message: message, file: file, line: line))
    }
}

class XCTestCase {
    required init() {}
    func setUp() {}
    func tearDown() {}
    func setUpWithError() throws {}
    func tearDownWithError() throws {}
}

struct XCTUnwrapError: Error, CustomStringConvertible {
    let description = "XCTUnwrap : valeur nulle inattendue"
}

func XCTFail(_ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    TestContext.record(message.isEmpty ? "XCTFail" : message, file, line)
}

func XCTAssert(_ expression: @autoclosure () throws -> Bool,
               _ message: @autoclosure () -> String = "",
               file: StaticString = #filePath, line: UInt = #line) rethrows {
    if try !expression() { TestContext.record(message().isEmpty ? "XCTAssert a échoué" : message(), file, line) }
}

func XCTAssertTrue(_ expression: @autoclosure () throws -> Bool,
                   _ message: @autoclosure () -> String = "",
                   file: StaticString = #filePath, line: UInt = #line) rethrows {
    if try !expression() { TestContext.record(message().isEmpty ? "attendu vrai" : message(), file, line) }
}

func XCTAssertFalse(_ expression: @autoclosure () throws -> Bool,
                    _ message: @autoclosure () -> String = "",
                    file: StaticString = #filePath, line: UInt = #line) rethrows {
    if try expression() { TestContext.record(message().isEmpty ? "attendu faux" : message(), file, line) }
}

func XCTAssertEqual<T: Equatable>(_ lhs: @autoclosure () throws -> T,
                                  _ rhs: @autoclosure () throws -> T,
                                  _ message: @autoclosure () -> String = "",
                                  file: StaticString = #filePath, line: UInt = #line) rethrows {
    let left = try lhs(), right = try rhs()
    if left != right {
        TestContext.record("\(left) ≠ \(right)\(message().isEmpty ? "" : " — \(message())")", file, line)
    }
}

func XCTAssertNotEqual<T: Equatable>(_ lhs: @autoclosure () throws -> T,
                                     _ rhs: @autoclosure () throws -> T,
                                     _ message: @autoclosure () -> String = "",
                                     file: StaticString = #filePath, line: UInt = #line) rethrows {
    let left = try lhs(), right = try rhs()
    if left == right {
        TestContext.record("valeurs identiques (\(left))\(message().isEmpty ? "" : " — \(message())")", file, line)
    }
}

func XCTAssertEqual<T: FloatingPoint>(_ lhs: @autoclosure () throws -> T,
                                      _ rhs: @autoclosure () throws -> T,
                                      accuracy: T,
                                      _ message: @autoclosure () -> String = "",
                                      file: StaticString = #filePath, line: UInt = #line) rethrows {
    let left = try lhs(), right = try rhs()
    if !(abs(left - right) <= accuracy) {
        TestContext.record("\(left) ≠ \(right) ± \(accuracy)\(message().isEmpty ? "" : " — \(message())")", file, line)
    }
}

func XCTAssertEqual<T: BinaryInteger>(_ lhs: @autoclosure () throws -> T,
                                      _ rhs: @autoclosure () throws -> T,
                                      accuracy: T,
                                      _ message: @autoclosure () -> String = "",
                                      file: StaticString = #filePath, line: UInt = #line) rethrows {
    let left = try lhs(), right = try rhs()
    let delta = left > right ? left - right : right - left
    if delta > accuracy {
        TestContext.record("\(left) ≠ \(right) ± \(accuracy)\(message().isEmpty ? "" : " — \(message())")", file, line)
    }
}

func XCTAssertNil(_ expression: @autoclosure () throws -> Any?,
                  _ message: @autoclosure () -> String = "",
                  file: StaticString = #filePath, line: UInt = #line) rethrows {
    if let value = try expression() {
        TestContext.record("attendu nul, reçu \(value)\(message().isEmpty ? "" : " — \(message())")", file, line)
    }
}

func XCTAssertNotNil(_ expression: @autoclosure () throws -> Any?,
                     _ message: @autoclosure () -> String = "",
                     file: StaticString = #filePath, line: UInt = #line) rethrows {
    if try expression() == nil {
        TestContext.record("valeur nulle inattendue\(message().isEmpty ? "" : " — \(message())")", file, line)
    }
}

func XCTAssertLessThan<T: Comparable>(_ lhs: @autoclosure () throws -> T,
                                      _ rhs: @autoclosure () throws -> T,
                                      _ message: @autoclosure () -> String = "",
                                      file: StaticString = #filePath, line: UInt = #line) rethrows {
    let left = try lhs(), right = try rhs()
    if !(left < right) { TestContext.record("\(left) n'est pas < \(right)", file, line) }
}

func XCTAssertGreaterThan<T: Comparable>(_ lhs: @autoclosure () throws -> T,
                                         _ rhs: @autoclosure () throws -> T,
                                         _ message: @autoclosure () -> String = "",
                                         file: StaticString = #filePath, line: UInt = #line) rethrows {
    let left = try lhs(), right = try rhs()
    if !(left > right) { TestContext.record("\(left) n'est pas > \(right)", file, line) }
}

func XCTAssertThrowsError<T>(_ expression: @autoclosure () throws -> T,
                             _ message: @autoclosure () -> String = "",
                             file: StaticString = #filePath, line: UInt = #line,
                             _ errorHandler: (Error) -> Void = { _ in }) {
    do {
        _ = try expression()
        TestContext.record("une erreur était attendue\(message().isEmpty ? "" : " — \(message())")", file, line)
    } catch {
        errorHandler(error)
    }
}

func XCTAssertNoThrow<T>(_ expression: @autoclosure () throws -> T,
                         _ message: @autoclosure () -> String = "",
                         file: StaticString = #filePath, line: UInt = #line) {
    do { _ = try expression() }
    catch { TestContext.record("erreur inattendue : \(error)", file, line) }
}

func XCTUnwrap<T>(_ expression: @autoclosure () throws -> T?,
                  _ message: @autoclosure () -> String = "",
                  file: StaticString = #filePath, line: UInt = #line) throws -> T {
    guard let value = try expression() else {
        TestContext.record("XCTUnwrap : valeur nulle\(message().isEmpty ? "" : " — \(message())")", file, line)
        throw XCTUnwrapError()
    }
    return value
}

// MARK: - Exécution

struct TestCaseEntry {
    let name: String
    let run: () throws -> Void
}

@discardableResult
func runSuite(_ suiteName: String, _ tests: [TestCaseEntry]) -> (passed: Int, failed: Int) {
    var passed = 0, failed = 0
    print("\u{001B}[1m\(suiteName)\u{001B}[0m")
    for test in tests {
        TestContext.failures = []
        let start = Date()
        do {
            try test.run()
        } catch is XCTUnwrapError {
            // La défaillance est déjà consignée par XCTUnwrap.
        } catch {
            TestContext.record("erreur non rattrapée : \(error)", #filePath, #line)
        }
        let elapsed = Date().timeIntervalSince(start)

        if TestContext.failures.isEmpty {
            passed += 1
            print("  \u{001B}[32m✓\u{001B}[0m \(test.name) \u{001B}[2m(\(String(format: "%.0f", elapsed * 1000)) ms)\u{001B}[0m")
        } else {
            failed += 1
            print("  \u{001B}[31m✗\u{001B}[0m \(test.name)")
            for failure in TestContext.failures {
                print("      \(failure.file):\(failure.line) — \(failure.message)")
            }
        }
    }
    return (passed, failed)
}

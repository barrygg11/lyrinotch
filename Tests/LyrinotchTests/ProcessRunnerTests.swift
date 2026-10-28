import XCTest
@testable import LyrinotchCore

final class ProcessRunnerTests: XCTestCase {
    func testCapturesOutputAndExitStatus() async throws {
        let result = try await ProcessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/printf"),
            arguments: ["%s", "hello"],
            timeout: 2
        )

        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(result.stdout, "hello")
        XCTAssertEqual(result.stderr, "")
    }

    func testTimesOutAndTerminatesProcess() async {
        let started = Date()
        do {
            _ = try await ProcessRunner.run(
                executableURL: URL(fileURLWithPath: "/bin/sleep"),
                arguments: ["5"],
                timeout: 0.1
            )
            XCTFail("Expected timeout")
        } catch let error as ProcessRunnerError {
            guard case .timedOut = error else { return XCTFail("Unexpected error: \(error)") }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }

    func testAcceptsOutputAtByteLimit() async throws {
        let result = try await ProcessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/printf"),
            arguments: ["%s", "hello"], timeout: 2, maximumOutputBytes: 5
        )
        XCTAssertEqual(result.stdout, "hello")
    }

    func testRejectsOutputOverByteLimitInsteadOfReturningTruncatedData() async {
        do {
            _ = try await ProcessRunner.run(
                executableURL: URL(fileURLWithPath: "/usr/bin/printf"),
                arguments: ["%s", "hello!"], timeout: 2, maximumOutputBytes: 5
            )
            XCTFail("Expected output limit")
        } catch let error as ProcessRunnerError {
            XCTAssertEqual(error, .outputTooLarge(maximumBytes: 5))
        } catch { XCTFail("Unexpected error: \(error)") }
    }

    func testBudgetIncludesStandardError() async {
        // /usr/bin/printf emits a diagnostic for an incomplete format.
        do {
            _ = try await ProcessRunner.run(
                executableURL: URL(fileURLWithPath: "/usr/bin/printf"),
                arguments: ["%"], timeout: 2, maximumOutputBytes: 0
            )
            XCTFail("Expected stderr to count toward the output limit")
        } catch let error as ProcessRunnerError {
            XCTAssertEqual(error, .outputTooLarge(maximumBytes: 0))
        } catch { XCTFail("Unexpected error: \(error)") }
    }

    func testStopsContinuouslyProducingProcessAfterLimit() async {
        let started = Date()
        do {
            _ = try await ProcessRunner.run(
                executableURL: URL(fileURLWithPath: "/usr/bin/yes"),
                arguments: ["dummy"], timeout: 5, maximumOutputBytes: 1_024
            )
            XCTFail("Expected output limit")
        } catch let error as ProcessRunnerError {
            XCTAssertEqual(error, .outputTooLarge(maximumBytes: 1_024))
        } catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }
}

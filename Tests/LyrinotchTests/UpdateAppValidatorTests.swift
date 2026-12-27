import Foundation
import Security
import XCTest
@testable import Lyrinotch

final class UpdateAppValidatorTests: XCTestCase {
    private let identifier = "app.lyrinotch.Lyrinotch"
    private let team = "ABC1234567"

    func testDeveloperIDRequirementCompilesAndRejectsExpressionInjection() {
        XCTAssertNotNil(UpdateAppValidator.requirement(bundleIdentifier: identifier, teamIdentifier: team))
        for invalid in ["", "SHORT", "abc1234567", "ABC123456\" or true", "ＡBC1234567"] {
            XCTAssertNil(UpdateAppValidator.requirement(bundleIdentifier: identifier, teamIdentifier: invalid))
        }
        for invalid in ["", "app.test\" or true", "app.test\nidentifier x"] {
            XCTAssertNil(UpdateAppValidator.requirement(bundleIdentifier: invalid, teamIdentifier: team))
        }
    }

    func testValidAdHocSignatureDoesNotSatisfyDeveloperIDPolicy() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let code = root.appendingPathComponent("dummy")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: code)
        let signer = Process()
        signer.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        signer.arguments = ["--force", "--sign", "-", "--timestamp=none", "--identifier", identifier, code.path]
        signer.standardError = FileHandle.nullDevice
        try signer.run()
        signer.waitUntilExit()
        XCTAssertEqual(signer.terminationStatus, 0)

        var staticCode: SecStaticCode?
        XCTAssertEqual(SecStaticCodeCreateWithPath(code as CFURL, [], &staticCode), errSecSuccess)
        // Control: valid signature integrity alone must not imply trusted identity.
        XCTAssertEqual(SecStaticCodeCheckValidity(try XCTUnwrap(staticCode), [], nil), errSecSuccess)
        XCTAssertNotNil(UpdateAppValidator.signatureError(at: code, bundleIdentifier: identifier, teamIdentifier: team))
        XCTAssertNotNil(UpdateAppValidator.diskImageSignatureError(at: code, teamIdentifier: team))
    }

    func testDiskImageRequirementCompilesAndRejectsInvalidTeamIdentifiers() throws {
        XCTAssertNotNil(UpdateAppValidator.diskImageRequirement(teamIdentifier: team))
        for invalid in ["", "SHORT", "abc1234567", "ABC123456\" or true", "ＡBC1234567"] {
            XCTAssertNil(UpdateAppValidator.diskImageRequirement(teamIdentifier: invalid))
        }

        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let unsigned = root.appendingPathComponent("unsigned.dmg")
        try Data("not-a-signed-dmg".utf8).write(to: unsigned)
        XCTAssertNotNil(UpdateAppValidator.diskImageSignatureError(at: unsigned, teamIdentifier: team))
    }

    func testAcceptsDeveloperIDFixtureAndRejectsWrongIdentityAndTampering() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["LYRINOTCH_SIGNED_CODE_FIXTURE"],
              let expectedIdentifier = environment["LYRINOTCH_SIGNED_CODE_IDENTIFIER"],
              let expectedTeam = environment["LYRINOTCH_SIGNED_CODE_TEAM"]
        else { throw XCTSkip("Provide a disposable copy of Developer ID signed code; no signing key is required") }
        let fixture = URL(fileURLWithPath: path)
        XCTAssertNil(UpdateAppValidator.signatureError(
            at: fixture, bundleIdentifier: expectedIdentifier, teamIdentifier: expectedTeam
        ))
        XCTAssertNotNil(UpdateAppValidator.signatureError(
            at: fixture, bundleIdentifier: expectedIdentifier + ".other", teamIdentifier: expectedTeam
        ))
        XCTAssertNotNil(UpdateAppValidator.signatureError(
            at: fixture, bundleIdentifier: expectedIdentifier,
            teamIdentifier: expectedTeam == team ? "ZZZ1234567" : team
        ))

        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        var bytes = try Data(contentsOf: fixture)
        XCTAssertGreaterThan(bytes.count, 4_096)
        bytes[4_096] ^= 1
        let tampered = root.appendingPathComponent("tampered")
        try bytes.write(to: tampered)
        XCTAssertNotNil(UpdateAppValidator.signatureError(
            at: tampered, bundleIdentifier: expectedIdentifier, teamIdentifier: expectedTeam
        ))
    }

    func testBundleAndVersionRemainBoundToExpectedProduct() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Dummy.app")
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist: [String: String] = [
            "CFBundleIdentifier": identifier,
            "CFBundleShortVersionString": "1.2.3",
            "CFBundlePackageType": "APPL"
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        XCTAssertEqual(UpdateAppValidator.validationError(
            at: app, expectedVersion: "1.2.3", expectedTeamID: team,
            expectedBundleIdentifier: "app.other.Product"
        ), "bundle identifier mismatch")
        XCTAssertEqual(UpdateAppValidator.validationError(
            at: app, expectedVersion: "1.2.4", expectedTeamID: team,
            expectedBundleIdentifier: identifier
        ), "version mismatch")
        XCTAssertNotNil(UpdateAppValidator.validationError(
            at: app, expectedVersion: "v1.2.3", expectedTeamID: team,
            expectedBundleIdentifier: identifier
        ))
    }

    private func temporaryDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lyrinotch-signature-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
}

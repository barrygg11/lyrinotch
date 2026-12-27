import Foundation
import LyrinotchCore
import Security

/// One signing policy for the running app, staged copies and the installer helper.
enum UpdateAppValidator {
    static func requirement(
        bundleIdentifier: String,
        teamIdentifier: String
    ) -> SecRequirement? {
        // These values become requirement-language literals. Reject unexpected
        // configuration rather than interpolating an expression or accepting it.
        guard isValidTeamIdentifier(teamIdentifier),
              !bundleIdentifier.isEmpty,
              bundleIdentifier.utf8.allSatisfy({
                  (65...90).contains($0) || (97...122).contains($0)
                      || (48...57).contains($0) || $0 == 45 || $0 == 46
              })
        else { return nil }

        // Apple TN3127: OID checks are meaningful only under an Apple anchor.
        // Require Developer ID Application, not an arbitrary certificate whose
        // subject merely claims the expected Team ID.
        let expression = """
        anchor apple generic
        and identifier "\(bundleIdentifier)"
        and certificate 1[field.1.2.840.113635.100.6.2.6] exists
        and certificate leaf[field.1.2.840.113635.100.6.1.13] exists
        and certificate leaf[subject.OU] = "\(teamIdentifier)"
        """
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(expression as CFString, [], &requirement) == errSecSuccess
        else { return nil }
        return requirement
    }

    /// Requirement for Developer ID-signed release disk images verified before
    /// mounting with `hdiutil`.
    static func diskImageRequirement(teamIdentifier: String) -> SecRequirement? {
        guard isValidTeamIdentifier(teamIdentifier) else { return nil }
        let expression = """
        anchor apple generic
        and certificate 1[field.1.2.840.113635.100.6.2.6] exists
        and certificate leaf[field.1.2.840.113635.100.6.1.13] exists
        and certificate leaf[subject.OU] = "\(teamIdentifier)"
        """
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(expression as CFString, [], &requirement) == errSecSuccess
        else { return nil }
        return requirement
    }

    static func diskImageSignatureError(
        at url: URL,
        teamIdentifier: String
    ) -> String? {
        guard let requirement = diskImageRequirement(teamIdentifier: teamIdentifier) else {
            return "invalid update signing policy"
        }
        var code: SecStaticCode?
        let createStatus = SecStaticCodeCreateWithPath(url as CFURL, [], &code)
        guard createStatus == errSecSuccess, let code else {
            return "could not inspect disk image signature (\(createStatus))"
        }
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate)
        let status = SecStaticCodeCheckValidity(code, flags, requirement)
        return status == errSecSuccess ? nil : "Developer ID disk image signature validation failed (\(status))"
    }

    private static func isValidTeamIdentifier(_ teamIdentifier: String) -> Bool {
        teamIdentifier.utf8.count == 10
            && teamIdentifier.utf8.allSatisfy({ (65...90).contains($0) || (48...57).contains($0) })
    }

    static func signatureError(
        at url: URL,
        bundleIdentifier: String,
        teamIdentifier: String
    ) -> String? {
        guard let requirement = requirement(
            bundleIdentifier: bundleIdentifier,
            teamIdentifier: teamIdentifier
        ) else { return "invalid update signing policy" }
        var code: SecStaticCode?
        let createStatus = SecStaticCodeCreateWithPath(url as CFURL, [], &code)
        guard createStatus == errSecSuccess, let code else {
            return "could not inspect code signature (\(createStatus))"
        }
        let flags = SecCSFlags(rawValue:
            kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode
        )
        let status = SecStaticCodeCheckValidity(code, flags, requirement)
        return status == errSecSuccess ? nil : "Developer ID signature validation failed (\(status))"
    }

    static func validationError(
        at appURL: URL,
        expectedVersion: String,
        expectedTeamID: String,
        expectedBundleIdentifier: String = AppInfo.bundleIdentifier
    ) -> String? {
        guard let bundle = Bundle(url: appURL) else { return "invalid app bundle" }
        guard bundle.bundleIdentifier == expectedBundleIdentifier else {
            return "bundle identifier mismatch"
        }
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        guard !expectedVersion.isEmpty,
              ReleaseUpdatePolicy.normalizeVersion(version)
                == ReleaseUpdatePolicy.normalizeVersion(expectedVersion)
        else { return "version mismatch" }
        return signatureError(
            at: appURL,
            bundleIdentifier: expectedBundleIdentifier,
            teamIdentifier: expectedTeamID
        )
    }
}

import Foundation
import XCTest
@testable import LyrinotchCore

final class HotKeyPreferencesTests: XCTestCase {
    func testLegacyPreferencesEncodeFourDefaultBindings() throws {
        let decoded = try JSONDecoder().decode(AppPreferences.self, from: Data(#"{"hotKeyEnabled":false}"#.utf8))
        let encoded = try JSONEncoder().encode(decoded)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let bindings = try XCTUnwrap(json["hotKeyBindings"] as? [String: Any])
        let visibility = try XCTUnwrap(bindings["toggleVisibility"] as? [String: Any])
        XCTAssertEqual(visibility["keyCode"] as? Int, 37)
        XCTAssertEqual(visibility["modifiers"] as? Int, 9)
        XCTAssertEqual(visibility["displayName"] as? String, "L")
        XCTAssertEqual(bindings.count, 4)
        XCTAssertEqual(json["hotKeyEnabled"] as? Bool, false)
    }

    func testCustomBindingAndDisabledActionSurvivePreferencesRoundTrip() throws {
        let payload = Data(#"{"hotKeyBindings":{"toggleVisibility":{"keyCode":40,"modifiers":5,"displayName":"K"},"toggleExpand":null}}"#.utf8)
        let decoded = try JSONDecoder().decode(AppPreferences.self, from: payload)
        let encoded = try JSONEncoder().encode(decoded)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let bindings = try XCTUnwrap(json["hotKeyBindings"] as? [String: Any])
        let visibility = try XCTUnwrap(bindings["toggleVisibility"] as? [String: Any])
        XCTAssertEqual(visibility["keyCode"] as? Int, 40)
        XCTAssertEqual(visibility["modifiers"] as? Int, 5)
        XCTAssertEqual(visibility["displayName"] as? String, "K")
        XCTAssertTrue(bindings["toggleExpand"] is NSNull)
        XCTAssertNotNil(bindings["lyricDelayPlus"] as? [String: Any])
    }
}

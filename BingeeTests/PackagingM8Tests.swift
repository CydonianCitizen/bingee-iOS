import Foundation
import Testing

struct PackagingM8Tests {
    @Test func appOwnsRequiredReasons() throws {
        let url = Bundle.main.bundleURL.appendingPathComponent("PrivacyInfo.xcprivacy")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        let manifest = try #require(plist as? [String: Any])
        let entries = try #require(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        let expected = [
            "NSPrivacyAccessedAPICategoryUserDefaults": ["CA92.1"],
            "NSPrivacyAccessedAPICategoryFileTimestamp": ["3B52.1", "C617.1"]
        ]
        for (category, reasons) in expected {
            let matches = entries.filter { $0["NSPrivacyAccessedAPIType"] as? String == category }
            try #require(matches.count == 1)
            let declared = try #require(matches[0]["NSPrivacyAccessedAPITypeReasons"] as? [String])
            #expect(declared.sorted() == reasons)
        }
    }

    #if targetEnvironment(simulator)
    @Test func projectDoesNotOverrideLocalSigningTeam() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let project = try String(contentsOf: root.appendingPathComponent("Bingee.xcodeproj/project.pbxproj"), encoding: .utf8)
        #expect(!project.contains("DEVELOPMENT_TEAM"))
    }
    #endif
}

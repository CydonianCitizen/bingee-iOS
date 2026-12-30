import Foundation
import Testing
@testable import Bingee

struct PackagingM8Tests {
    @Test func appOwnsRequiredReasons() throws {
        let url = Bundle.main.bundleURL.appendingPathComponent("PrivacyInfo.xcprivacy")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        let manifest = try #require(plist as? [String: Any])
        #expect(manifest["NSPrivacyTracking"] as? Bool == false)
        #expect((manifest["NSPrivacyTrackingDomains"] as? [String]) == [])
        #expect((manifest["NSPrivacyCollectedDataTypes"] as? [[String: Any]])?.isEmpty == true)
        let entries = try #require(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        let expected = [
            "NSPrivacyAccessedAPICategoryUserDefaults": ["CA92.1"],
            "NSPrivacyAccessedAPICategoryFileTimestamp": ["C617.1"]
        ]
        #expect(entries.count == expected.count)
        for (category, reasons) in expected {
            let matches = entries.filter { $0["NSPrivacyAccessedAPIType"] as? String == category }
            try #require(matches.count == 1)
            let declared = try #require(matches[0]["NSPrivacyAccessedAPITypeReasons"] as? [String])
            #expect(declared.sorted() == reasons)
        }

        let widgetManifestURL = try #require(Bundle.main.builtInPlugInsURL)
            .appendingPathComponent("BingeeWidgets.appex/PrivacyInfo.xcprivacy")
        let widgetPlist = try PropertyListSerialization.propertyList(from: Data(contentsOf: widgetManifestURL), format: nil)
        let widgetManifest = try #require(widgetPlist as? [String: Any])
        #expect(widgetManifest["NSPrivacyTracking"] as? Bool == false)
        #expect((widgetManifest["NSPrivacyTrackingDomains"] as? [String]) == [])
        #expect((widgetManifest["NSPrivacyCollectedDataTypes"] as? [[String: Any]])?.isEmpty == true)
        #expect((widgetManifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])?.isEmpty == true)
    }

    @Test func appAndWidgetShareOneVersion() throws {
        let widgetURL = try #require(Bundle.main.builtInPlugInsURL).appendingPathComponent("BingeeWidgets.appex")
        let widget = try #require(Bundle(url: widgetURL))
        for key in ["CFBundleShortVersionString", "CFBundleVersion"] {
            let version = try #require(Bundle.main.object(forInfoDictionaryKey: key) as? String)
            #expect(widget.object(forInfoDictionaryKey: key) as? String == version)
        }
    }

    @MainActor
    @Test func appDeclaresExemptEncryptionAndPermittedRefreshIdentifier() throws {
        #expect(Bundle.main.object(forInfoDictionaryKey: "ITSAppUsesNonExemptEncryption") as? Bool == false)
        let permitted = try #require(Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String])
        #expect(permitted.contains(AppleCalendarBackgroundScheduler.identifier))
        #expect(AppleCalendarBackgroundScheduler.identifier(for: "com.example.custom.bingee") == "com.example.custom.bingee.calendar-refresh")
        #expect(AppleCalendarBackgroundScheduler.identifier(for: nil) == "com.cydoniancitizen.bingee.calendar-refresh")
    }

    #if targetEnvironment(simulator)
    @Test func projectDoesNotOverrideLocalSigningTeam() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let project = try String(contentsOf: root.appendingPathComponent("Bingee.xcodeproj/project.pbxproj"), encoding: .utf8)
        #expect(!project.contains("DEVELOPMENT_TEAM"))
        #expect(!project.contains("series-episodes.html"))
    }
    #endif
}

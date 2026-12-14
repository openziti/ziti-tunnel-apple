//
// Copyright NetFoundry Inc.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
// https://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
//

import XCTest
import NetworkExtension
@testable import Ziti_Desktop_Edge

final class StatusSummaryTests: XCTestCase {

    func testNoIdentities() {
        let text = StatusSummary.text(version: "Ziti Version: 2.60 (0), OS: 26.5", status: .disconnected, config: nil, managedConfig: nil, zids: [])
        XCTAssertEqual(text, """
            ======= Status ==========
            Ziti Version: 2.60 (0), OS: 26.5
            Tunnel: Disconnected
            Tunnel settings: None saved
            Identities: 0

            """)
    }

    func testIdentity() {
        let zid = makeIdentity(id: "id1", ztAPI: "https://ctrl.example.com:443", name: "laptop",
                               enrolled: true, enabled: true, enrollTo: "cert",
                               services: [["name": "svc1", "id": "s1"], ["name": "svc2", "id": "s2"]])
        zid.controllerVersion = "v1.6.0"
        zid.edgeStatus = ZitiIdentity.EdgeStatus(0, status: .Available)

        let config:ProviderConfigDict = ["mtu": "4000", "locked": true, "dns": "100.64.0.2"]
        let text = StatusSummary.text(version: "v", status: .connected, config: config, managedConfig: nil, zids: [zid])
        XCTAssertEqual(text, """
            ======= Status ==========
            v
            Tunnel: Connected
            Tunnel settings: Locked by an installed profile
              dns: 100.64.0.2
              locked: true
              mtu: 4000
            Identities: 1

            Identity: laptop [id1]
              Controllers: https://ctrl.example.com:443
              Controller version: v1.6.0
              Enrollment: Enrolled (Device Certificate)
              Enabled: true
              Edge: Available
              Services: 2

            """)
    }

    func testUnknownsAndMfa() {
        let pending = makeIdentity(id: "id2", name: "phone", mfaEnabled: true, mfaVerified: false, mfaPending: true)
        let verified = makeIdentity(id: "id3", name: "tablet", mfaEnabled: true, mfaVerified: true)

        let text = StatusSummary.text(version: "v", status: .connecting, config: [:], managedConfig: nil, zids: [pending, verified])
        XCTAssertTrue(text.contains("Tunnel: Connecting\nTunnel settings: Editable\nIdentities: 2\n"))
        XCTAssertTrue(text.contains("""
            Identity: phone [id2]
              Controllers: https://ctrl.example.com
              Controller version: --
              Enrollment: Pending
              Enabled: false
              Edge: --
              MFA: Not verified, pending
              Services: 0
            """))
        XCTAssertTrue(text.contains("  MFA: Verified\n"))
    }

    func testManagedConfig() {
        let managed = ManagedConfig([ManagedConfig.NETWORKS_KEY: [["controller": "https://ctrl.example.com"]],
                                     ManagedConfig.DISABLE_ADD_IDENTITY_KEY: true])
        let text = StatusSummary.text(version: "v", status: .connected, config: nil, managedConfig: managed, zids: [])
        XCTAssertTrue(text.contains("""
            Tunnel settings: None saved
            Managed configuration: 1 network, adding identities turned off
            Identities: 0
            """))
    }

    func testAllowedCAs() {
        let rootA = CABundlePolicy.certificates(CAFixtures.rootA)!.first!
        let rootB = CABundlePolicy.certificates(CAFixtures.rootB)!.first!
        let config:ProviderConfigDict = [ProviderConfig.LOCKED_KEY: true,
                                         ProviderConfig.ALLOWED_CAS_KEY: [CABundlePolicy.fingerprint(rootA)]]
        let allowed = makeIdentity(id: "a", ztAPI: "https://a.example.com", name: "a", enrolled: true, enabled: true)
        allowed.czid?.ca = CAFixtures.rootA
        let blocked = makeIdentity(id: "b", ztAPI: "https://b.example.com", name: "b", enrolled: true, enabled: true)
        blocked.czid?.ca = CAFixtures.rootB

        let text = StatusSummary.text(version: "v", status: .connected, config: config, managedConfig: nil, zids: [allowed, blocked])
        XCTAssertTrue(text.contains("  allowedCAs: \(CABundlePolicy.fingerprint(rootA))\n"))
        XCTAssertTrue(text.contains("Allowed CAs: 1\nIdentities: 2"))
        XCTAssertTrue(text.contains("  CA: Example A Root CA \(CABundlePolicy.displayFingerprint(rootA))\n\nIdentity: b"))
        XCTAssertTrue(text.contains("""
              CA: Example B Root CA \(CABundlePolicy.displayFingerprint(rootB))
              Blocked: CA \(CABundlePolicy.displayFingerprint(rootB)) isn't allowed
            """))

        var unlocked = config
        unlocked[ProviderConfig.LOCKED_KEY] = false
        let ignored = StatusSummary.text(version: "v", status: .connected, config: unlocked, managedConfig: nil, zids: [blocked])
        XCTAssertTrue(ignored.contains("Allowed CAs: ignored, the tunnel settings aren't locked"))
        XCTAssertFalse(ignored.contains("Blocked:"))
    }

    func testInvalidSettingsListedAsStored() {
        let config:ProviderConfigDict = ["mtu": "abc", "locked": "yes"]
        let text = StatusSummary.text(version: "v", status: .invalid, config: config, managedConfig: nil, zids: [])
        XCTAssertTrue(text.contains("""
            Tunnel settings: Locked by an installed profile
              locked: yes
              mtu: abc
            Identities: 0
            """))
    }

    // Saved settings come back from preferences as NSNumber, not Swift Bool or Int
    func testSavedNumbersListed() {
        let config:ProviderConfigDict = ["locked": kCFBooleanTrue as NSNumber, "lowPowerMode": kCFBooleanFalse as NSNumber, "mtu": NSNumber(value: 1)]
        let text = StatusSummary.text(version: "v", status: .connected, config: config, managedConfig: nil, zids: [])
        XCTAssertTrue(text.contains("""
            Tunnel settings: Locked by an installed profile
              locked: true
              lowPowerMode: false
              mtu: 1
            Identities: 0
            """))
    }

    func testStatusDescription() {
        XCTAssertEqual(StatusSummary.statusDescription(.invalid), "Invalid")
        XCTAssertEqual(StatusSummary.statusDescription(.reasserting), "Reasserting")
        XCTAssertEqual(StatusSummary.statusDescription(.disconnecting), "Disconnecting")
    }

    func testCanDump() {
        XCTAssertTrue(StatusSummary.canDump(.connecting))
        XCTAssertTrue(StatusSummary.canDump(.connected))
        XCTAssertTrue(StatusSummary.canDump(.reasserting))
        XCTAssertFalse(StatusSummary.canDump(.disconnecting))
        XCTAssertFalse(StatusSummary.canDump(.disconnected))
        XCTAssertFalse(StatusSummary.canDump(.invalid))
    }

    private func report(_ config:ProviderConfigDict?, lockedPending:Bool = false, pendingLocked:CABundlePolicy? = nil,
                        managedConfig:ManagedConfig? = nil, _ zids:[ZitiIdentity] = [],
                        status:NEVPNStatus = .connected) -> [String: Any] {
        return StatusSummary.report(version: "v", status: status, config: config, lockedPending: lockedPending,
                                    pendingLocked: pendingLocked, managedConfig: managedConfig, zids: zids)
    }

    /// A valid locked configuration with these settings added
    private func locked(_ settings:ProviderConfigDict = [:]) -> ProviderConfigDict {
        var config = ProviderConfig().createDictionary()
        config[ProviderConfig.LOCKED_KEY] = true
        settings.forEach { config[$0.key] = $0.value }
        return config
    }

    private var rootAPolicy:CABundlePolicy {
        return CABundlePolicy([CABundlePolicy.fingerprint(CABundlePolicy.certificates(CAFixtures.rootA)!.first!)])
    }

    func testReport_unmanaged() {
        let zid = makeIdentity(id: "p", ztAPI: "https://p.example.com", name: "personal", enrolled: true, enabled: true)
        let report = StatusSummary.report(version: "2.61 (1)", status: .disconnected, config: nil, lockedPending: false,
                                          pendingLocked: nil, managedConfig: nil, zids: [zid])
        XCTAssertEqual(report as NSDictionary, [
            "version": "2.61 (1)", "tunnelStatus": "Disconnected", "tunnelSettings": "none", "lockedPending": false,
            "interceptOnly": false, "identities": 1, "identitiesEnrolled": 1, "identitiesEnabled": 1] as NSDictionary)
    }

    // the organization's networks are listed by controller, without identity names; the user's own identities are counted
    func testReport_managed() {
        let config = locked([ProviderConfig.INTERCEPT_ONLY_KEY: true, ProviderConfig.ALLOWED_CAS_KEY: Array(rootAPolicy.fingerprints)])
        let managedConfig = ManagedConfig([ManagedConfig.NETWORKS_KEY: [["controller": "https://a.example.com"],
                                                                        ["controller": "https://c.example.com"],
                                                                        ["controller": "https://none-yet.example.com"]],
                                           ManagedConfig.DISABLE_ADD_IDENTITY_KEY: true])
        let allowed = makeIdentity(id: "a", ztAPI: "https://a.example.com", name: "work", enrolled: true, enabled: true)
        allowed.czid?.ca = CAFixtures.rootA
        let blocked = makeIdentity(id: "c", ztAPI: "https://c.example.com", name: "other work", enrolled: true, enabled: false)
        blocked.czid?.ca = CAFixtures.rootB
        let pending = makeIdentity(id: "c2", ztAPI: "https://c.example.com", name: "pending work")
        let personal = makeIdentity(id: "p", ztAPI: "https://p.example.com", name: "personal", enrolled: true, enabled: true)
        personal.czid?.ca = CAFixtures.rootB

        let report = self.report(config, managedConfig: managedConfig, [allowed, blocked, pending, personal])
        XCTAssertEqual(report as NSDictionary, [
            "version": "v", "tunnelStatus": "Connected", "tunnelSettings": "locked", "lockedPending": false,
            "interceptOnly": true, "allowedCACount": 1,
            "identities": 4, "identitiesEnrolled": 3, "identitiesEnabled": 2, "identitiesBlocked": 2,
            "managedNetworks": 3, "disableAddIdentity": true, "disableRemoveIdentity": false,
            "managedIdentities": [
                ["controller": "https://a.example.com", "enrolled": true, "enabled": true, "blocked": false],
                ["controller": "https://c.example.com", "enrolled": true, "enabled": false, "blocked": true],
                ["controller": "https://c.example.com", "enrolled": false, "enabled": false, "blocked": false]]
        ] as NSDictionary)
        XCTAssertNotNil(try? PropertyListSerialization.data(fromPropertyList: report, format: .xml, options: 0),
                        "plist types only, for the file and managed app feedback")
    }

    // matched by the network recorded for it, after its controllers changed
    func testReport_managedByRecordedNetwork() {
        let managedConfig = ManagedConfig([ManagedConfig.NETWORKS_KEY: [["controller": "https://a.example.com"]]])
        let zid = makeIdentity(id: "a", ztAPI: "https://a2.example.com", name: "work", enrolled: true, enabled: true)
        zid.managedController = "https://a.example.com"
        let listed = report(nil, managedConfig: managedConfig, [zid])["managedIdentities"] as? [[String: Any]]
        XCTAssertEqual(listed?.first?["controller"] as? String, "https://a.example.com")
    }

    func testReport_restrictionsOnly() {
        let report = self.report(nil, managedConfig: ManagedConfig([ManagedConfig.DISABLE_REMOVE_IDENTITY_KEY: true]))
        XCTAssertEqual(report["managedNetworks"] as? Int, 0)
        XCTAssertEqual(report["disableRemoveIdentity"] as? Bool, true)
        XCTAssertEqual((report["managedIdentities"] as? [Any])?.count, 0)
    }

    func testReport_editableSettings() {
        let report = self.report([:], status: .connecting)
        XCTAssertEqual(report["tunnelSettings"] as? String, "editable")
        XCTAssertEqual(report["tunnelStatus"] as? String, "Connecting")
        XCTAssertNil(report["allowedCACount"])
        XCTAssertNil(report["identitiesBlocked"])
        XCTAssertNil(report["allowedCAsIgnored"])
        XCTAssertNil(report["managedIdentities"])
    }

    // the app ignores allowedCAs in settings that aren't locked, and an admin should see that
    func testReport_allowedCAsIgnoredUnlessLocked() {
        let blocked = makeIdentity(id: "b", ztAPI: "https://b.example.com", name: "b", enrolled: true, enabled: true)
        blocked.czid?.ca = CAFixtures.rootB
        let report = self.report([ProviderConfig.ALLOWED_CAS_KEY: Array(rootAPolicy.fingerprints)], [blocked])
        XCTAssertEqual(report["allowedCAsIgnored"] as? Bool, true)
        XCTAssertNil(report["allowedCACount"])
        XCTAssertNil(report["identitiesBlocked"])
        XCTAssertNil(self.report(locked([ProviderConfig.ALLOWED_CAS_KEY: Array(rootAPolicy.fingerprints)]))["allowedCAsIgnored"])
    }

    // the app uses an invalid locked configuration only when there's no other, and the tunnel can't start on it
    func testReport_invalidLockedSettings() {
        XCTAssertEqual(report([ProviderConfig.LOCKED_KEY: true])["tunnelSettings"] as? String, "invalid")
        XCTAssertEqual(report(locked([ProviderConfig.MTU_KEY: "abc"]))["tunnelSettings"] as? String, "invalid")
        XCTAssertEqual(report(locked())["tunnelSettings"] as? String, "locked")
    }

    // a waiting locked configuration's policy applies already, as in the app; the settings are still the loaded ones
    func testReport_waitingLockedPolicy() {
        let blocked = makeIdentity(id: "b", ztAPI: "https://b.example.com", name: "b", enrolled: true, enabled: true)
        blocked.czid?.ca = CAFixtures.rootB
        let pending = makeIdentity(id: "p", ztAPI: "https://p.example.com", name: "p")
        pending.czid?.ca = CAFixtures.rootB
        let report = self.report([:], lockedPending: true, pendingLocked: rootAPolicy, [blocked, pending])
        XCTAssertEqual(report["tunnelSettings"] as? String, "editable")
        XCTAssertEqual(report["lockedPending"] as? Bool, true)
        XCTAssertEqual(report["allowedCACount"] as? Int, 1)
        XCTAssertEqual(report["identitiesBlocked"] as? Int, 1, "only enrolled identities are blocked")
    }

    func testReport_interceptOnlyValues() {
        XCTAssertEqual(report(locked([ProviderConfig.INTERCEPT_ONLY_KEY: "yes"]))["interceptOnly"] as? Bool, true)
        XCTAssertEqual(report(locked([ProviderConfig.INTERCEPT_ONLY_KEY: "garbage"]))["interceptOnly"] as? Bool, true,
                       "a value that isn't a boolean counts as true")
        XCTAssertEqual(report(locked([ProviderConfig.INTERCEPT_ONLY_KEY: false]))["interceptOnly"] as? Bool, false)
    }

    func testReport_statuses() {
        XCTAssertEqual(report(nil, status: .reasserting)["tunnelStatus"] as? String, "Reasserting")
        XCTAssertEqual(report(nil, status: .invalid)["tunnelStatus"] as? String, "Invalid")
    }

    func testChangedReport() {
        let now = Date(timeIntervalSince1970: 1000)
        let first = report(nil)
        let dated = StatusSummary.changedReport(first, last: nil, now: now)
        XCTAssertEqual(dated?["updated"] as? Date, now, "the first report is always written")
        XCTAssertEqual(dated?["tunnelSettings"] as? String, "none")
        XCTAssertNil(StatusSummary.changedReport(report(nil), last: first as NSDictionary, now: now),
                     "an unchanged report isn't written again, whatever the time")
        XCTAssertNotNil(StatusSummary.changedReport(report([:]), last: first as NSDictionary, now: now))
    }

    func testSave() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent(StatusSummary.REPORT_FILE)
        let dated = StatusSummary.changedReport(report(locked()), last: nil, now: Date(timeIntervalSince1970: 1000))!

        XCTAssertTrue(StatusSummary.save(dated, to: url))
        let read = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? NSDictionary
        XCTAssertEqual(read, dated as NSDictionary)
        XCTAssertFalse(StatusSummary.save(dated, to: dir.appendingPathComponent("missing/status.plist")))
    }

    func testTextUsesWaitingLockedPolicy() {
        let blocked = makeIdentity(id: "b", ztAPI: "https://b.example.com", name: "b", enrolled: true, enabled: true)
        blocked.czid?.ca = CAFixtures.rootB
        let text = StatusSummary.text(version: "v", status: .connected, config: [:], pendingLocked: rootAPolicy,
                                      managedConfig: nil, zids: [blocked])
        XCTAssertTrue(text.contains("Allowed CAs: 1, from the waiting locked settings\n"))
        XCTAssertTrue(text.contains("  Blocked: "))
    }
}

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
import CZiti
@testable import Ziti_Desktop_Edge

class TunnelMgrTests: XCTestCase {

    let bid = "org.openziti.test.ptp"

    func makeManager(_ providerBundleId:String?, _ name:String, locked:Bool = false, allowedCAs:[String]? = nil,
                     interceptOnly:Any? = nil) -> NETunnelProviderManager {
        let mgr = NETunnelProviderManager()
        if let providerBundleId = providerBundleId {
            let proto = NETunnelProviderProtocol()
            proto.providerBundleIdentifier = providerBundleId
            if locked || allowedCAs != nil || interceptOnly != nil {
                var conf = ProviderConfig().createDictionary()
                if locked { conf[ProviderConfig.LOCKED_KEY] = true }
                if let allowedCAs = allowedCAs { conf[ProviderConfig.ALLOWED_CAS_KEY] = allowedCAs }
                if let interceptOnly = interceptOnly { conf[ProviderConfig.INTERCEPT_ONLY_KEY] = interceptOnly }
                proto.providerConfiguration = conf
            }
            mgr.protocolConfiguration = proto
        }
        mgr.localizedDescription = name
        return mgr
    }

    func testPreferredManager_empty_returnsNil() {
        XCTAssertNil(TunnelMgr.preferredManager([], bid))
    }

    func testPreferredManager_singleMatch_returnsIt() {
        let mgr = makeManager(bid, "ours")
        XCTAssertTrue(TunnelMgr.preferredManager([mgr], bid) === mgr)
    }

    func testPreferredManager_skipsNonMatching() {
        let other = makeManager("org.example.other", "other")
        let ours = makeManager(bid, "ours")
        XCTAssertTrue(TunnelMgr.preferredManager([other, ours], bid) === ours)
    }

    func testPreferredManager_multipleMatches_returnsFirstMatch() {
        let first = makeManager(bid, "first")
        let second = makeManager(bid, "second")
        XCTAssertTrue(TunnelMgr.preferredManager([first, second], bid) === first)
    }

    func testPreferredManager_multipleMatches_prefersLocked() {
        let first = makeManager(bid, "first")
        let locked = makeManager(bid, "locked", locked: true)
        XCTAssertTrue(TunnelMgr.preferredManager([first, locked], bid) === locked)
    }

    func testPreferredManager_lockedNonMatching_ignored() {
        let other = makeManager("org.example.other", "other", locked: true)
        let ours = makeManager(bid, "ours")
        XCTAssertTrue(TunnelMgr.preferredManager([other, ours], bid) === ours)
    }

    func testIsLocked() {
        XCTAssertFalse(TunnelMgr.isLocked(nil))
        XCTAssertFalse(TunnelMgr.isLocked(makeManager(nil, "none")))
        XCTAssertFalse(TunnelMgr.isLocked(makeManager(bid, "ours")))
        XCTAssertTrue(TunnelMgr.isLocked(makeManager(bid, "ours", locked: true)))
    }

    func testSupersededManagers_lockedPreferred_returnsUnlockedMatches() {
        let ours = makeManager(bid, "ours")
        let locked = makeManager(bid, "locked", locked: true)
        let other = makeManager("org.example.other", "other")
        let superseded = TunnelMgr.supersededManagers([ours, locked, other], locked, bid)
        XCTAssertEqual(superseded.count, 1)
        XCTAssertTrue(superseded.first === ours)
    }

    func testSupersededManagers_unlockedPreferred_returnsNone() {
        // Without a locked config nothing is removed, so existing installs are untouched
        let first = makeManager(bid, "first")
        let second = makeManager(bid, "second")
        XCTAssertTrue(TunnelMgr.supersededManagers([first, second], first, bid).isEmpty)
    }

    func testSupersededManagers_keepsOtherLocked() {
        let locked = makeManager(bid, "locked", locked: true)
        let locked2 = makeManager(bid, "locked2", locked: true)
        XCTAssertTrue(TunnelMgr.supersededManagers([locked, locked2], locked, bid).isEmpty)
    }

    func testPreferredManager_activeUnlocked_beatsLocked() {
        // The running tunnel must stay controllable until it disconnects
        let ours = makeManager(bid, "ours")
        let locked = makeManager(bid, "locked", locked: true)
        let preferred = TunnelMgr.preferredManager([locked, ours], bid) { $0 === ours ? .connected : .disconnected }
        XCTAssertTrue(preferred === ours)
        XCTAssertTrue(TunnelMgr.lockedPending([locked, ours], ours, bid))
    }

    func testLockedPending_falseWhenLockedPreferredOrAbsent() {
        let ours = makeManager(bid, "ours")
        let locked = makeManager(bid, "locked", locked: true)
        XCTAssertFalse(TunnelMgr.lockedPending([locked, ours], locked, bid))
        XCTAssertFalse(TunnelMgr.lockedPending([ours], ours, bid))
    }

    func testLockedPendingPolicy_onlyWithAllowedCAs() {
        // A locked configuration that restricts networks takes over now, not when the user gets around to disconnecting
        let fp = String(repeating: "ab", count: 32)
        let ours = makeManager(bid, "ours")
        let restricting = makeManager(bid, "restricting", locked: true, allowedCAs: [fp])
        let locked = makeManager(bid, "locked", locked: true)
        XCTAssertEqual(TunnelMgr.lockedPendingPolicy([restricting, ours], ours, bid), CABundlePolicy([fp]))
        XCTAssertEqual(TunnelMgr.lockedPendingPolicy([ours, restricting, locked], ours, bid), CABundlePolicy([fp]))
        XCTAssertNil(TunnelMgr.lockedPendingPolicy([ours, locked, restricting], ours, bid),
                     "the switch loads the first locked one, which doesn't restrict")
        XCTAssertTrue(TunnelMgr.preferredManager([ours, locked, restricting], bid) { _ in .disconnected } === locked,
                      "what the switch loads once ours is down")
        XCTAssertNil(TunnelMgr.lockedPendingPolicy([locked, ours], ours, bid), "locked without allowedCAs waits for a disconnect")
        XCTAssertNil(TunnelMgr.lockedPendingPolicy([restricting, ours], restricting, bid), "already in use")
        XCTAssertNil(TunnelMgr.lockedPendingPolicy([ours], ours, bid))
    }

    func testLockedPendingPolicy_ignoresUnusableOrUnlocked() {
        let fp = String(repeating: "ab", count: 32)
        let ours = makeManager(bid, "ours")
        let unlocked = makeManager(bid, "unlocked", allowedCAs: [fp])
        let invalid = makeManager(bid, "invalid")
        (invalid.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration =
            [ProviderConfig.LOCKED_KEY: true, ProviderConfig.ALLOWED_CAS_KEY: [fp]]
        let other = makeManager("org.example.other", "other", locked: true, allowedCAs: [fp])
        XCTAssertNil(TunnelMgr.lockedPendingPolicy([unlocked, ours], ours, bid))
        XCTAssertNil(TunnelMgr.lockedPendingPolicy([invalid, ours], ours, bid))
        XCTAssertNil(TunnelMgr.lockedPendingPolicy([other, ours], ours, bid))
    }

    func testLockedPendingTakesOverNow_whenRestrictingNetworksOrHosting() {
        // An admin's "never host" can't wait for the user to disconnect either, so a running tunnel can't keep hosting
        let fp = String(repeating: "ab", count: 32)
        let ours = makeManager(bid, "ours")
        let restricting = makeManager(bid, "restricting", locked: true, allowedCAs: [fp])
        let interceptOnly = makeManager(bid, "interceptOnly", locked: true, interceptOnly: true)
        let notABool = makeManager(bid, "notABool", locked: true, interceptOnly: "bogus")
        let hosting = makeManager(bid, "hosting", locked: true, interceptOnly: false)
        let locked = makeManager(bid, "locked", locked: true)
        XCTAssertTrue(TunnelMgr.lockedPendingTakesOverNow([restricting, ours], ours, bid))
        XCTAssertTrue(TunnelMgr.lockedPendingTakesOverNow([interceptOnly, ours], ours, bid))
        XCTAssertTrue(TunnelMgr.lockedPendingTakesOverNow([ours, interceptOnly, locked], ours, bid))
        XCTAssertFalse(TunnelMgr.lockedPendingTakesOverNow([ours, locked, interceptOnly], ours, bid),
                       "the switch loads the first locked one, which hosts")
        XCTAssertTrue(TunnelMgr.lockedPendingTakesOverNow([notABool, ours], ours, bid), "not a boolean reads as on")
        XCTAssertFalse(TunnelMgr.lockedPendingTakesOverNow([hosting, ours], ours, bid), "waits for a disconnect")
        XCTAssertFalse(TunnelMgr.lockedPendingTakesOverNow([locked, ours], ours, bid), "waits for a disconnect")
        XCTAssertFalse(TunnelMgr.lockedPendingTakesOverNow([interceptOnly, ours], interceptOnly, bid), "already in use")
        XCTAssertFalse(TunnelMgr.lockedPendingTakesOverNow([ours], ours, bid))
    }

    // either setting is enough, and one off doesn't cancel the other
    func testLockedPendingTakesOverNow_bothSettings() {
        let fp = String(repeating: "ab", count: 32)
        let ours = makeManager(bid, "ours")
        let both = makeManager(bid, "both", locked: true, allowedCAs: [fp], interceptOnly: true)
        let restrictingHosting = makeManager(bid, "restrictingHosting", locked: true, allowedCAs: [fp], interceptOnly: false)
        let restrictingNotABool = makeManager(bid, "restrictingNotABool", locked: true, allowedCAs: [fp], interceptOnly: "bogus")
        XCTAssertTrue(TunnelMgr.lockedPendingTakesOverNow([both, ours], ours, bid))
        XCTAssertNotNil(TunnelMgr.lockedPendingPolicy([both, ours], ours, bid))
        XCTAssertTrue(TunnelMgr.lockedPendingTakesOverNow([restrictingHosting, ours], ours, bid))
        XCTAssertTrue(TunnelMgr.lockedPendingTakesOverNow([restrictingNotABool, ours], ours, bid))
    }

    // the labels follow the waiting locked configuration that takes over now, in both directions
    func testLockedPendingInterceptOnly() {
        let fp = String(repeating: "ab", count: 32)
        let ours = makeManager(bid, "ours", interceptOnly: true)
        let interceptOnly = makeManager(bid, "interceptOnly", locked: true, interceptOnly: true)
        let notABool = makeManager(bid, "notABool", locked: true, interceptOnly: "bogus")
        let restricting = makeManager(bid, "restricting", locked: true, allowedCAs: [fp])
        let locked = makeManager(bid, "locked", locked: true)
        XCTAssertEqual(TunnelMgr.lockedPendingInterceptOnly([interceptOnly, ours], ours, bid), true)
        XCTAssertEqual(TunnelMgr.lockedPendingInterceptOnly([notABool, ours], ours, bid), true, "not a boolean reads as on")
        XCTAssertEqual(TunnelMgr.lockedPendingInterceptOnly([restricting, ours], ours, bid), false,
                       "takes over now and hosts, whatever ours says")
        XCTAssertEqual(TunnelMgr.lockedPendingInterceptOnly([ours, restricting, interceptOnly], ours, bid), false,
                       "the switch loads the first locked one, which hosts")
        XCTAssertNil(TunnelMgr.lockedPendingInterceptOnly([locked, ours], ours, bid), "waits for a disconnect, ours applies until then")
        XCTAssertNil(TunnelMgr.lockedPendingInterceptOnly([interceptOnly, ours], interceptOnly, bid), "already in use")
        XCTAssertNil(TunnelMgr.lockedPendingInterceptOnly([ours], ours, bid))
    }

    func testLockedPendingInterceptOnly_ignoresUnusableOrOther() {
        let ours = makeManager(bid, "ours")
        let invalid = makeManager(bid, "invalid")
        (invalid.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration =
            [ProviderConfig.LOCKED_KEY: true, ProviderConfig.INTERCEPT_ONLY_KEY: true]
        let other = makeManager("org.example.other", "other", locked: true, interceptOnly: true)
        XCTAssertNil(TunnelMgr.lockedPendingInterceptOnly([invalid, ours], ours, bid))
        XCTAssertNil(TunnelMgr.lockedPendingInterceptOnly([other, ours], ours, bid))
    }

    func testInterceptOnlyInEffect() {
        XCTAssertFalse(TunnelMgr.interceptOnlyInEffect(false, pendingLocked: nil))
        XCTAssertTrue(TunnelMgr.interceptOnlyInEffect(true, pendingLocked: nil))
        XCTAssertTrue(TunnelMgr.interceptOnlyInEffect(false, pendingLocked: true), "the waiting one takes over now")
        XCTAssertFalse(TunnelMgr.interceptOnlyInEffect(true, pendingLocked: false), "the waiting one takes over now, and hosts")
    }

    // a restart (a settings or identity change, or a takeover) restarts a running tunnel, but never brings back one that is
    // going down. For a takeover only .disconnecting matters in practice: ours is still active there, so the locked one
    // waits. Once ours is down the locked one is preferred and nothing waits. testDisconnectAction covers what happens
    // once it's down
    func testRestartAction() {
        for restarting in [false, true] {
            XCTAssertEqual(TunnelMgr.restartAction(.connected, restarting: restarting), .restart)
            XCTAssertEqual(TunnelMgr.restartAction(.connecting, restarting: restarting), .restart)
            XCTAssertEqual(TunnelMgr.restartAction(.reasserting, restarting: restarting), .restart)
            XCTAssertEqual(TunnelMgr.restartAction(.disconnected, restarting: restarting), .none)
            XCTAssertEqual(TunnelMgr.restartAction(.invalid, restarting: restarting), .notRunning,
                           "never reports the disconnect a restart waits for")
        }
        XCTAssertEqual(TunnelMgr.restartAction(.disconnecting, restarting: false), .notRunning, "the user turned it off")
        XCTAssertEqual(TunnelMgr.restartAction(.disconnecting, restarting: true), .inProgress,
                       "the app's own restart starts it again")
    }

    // a start while a locked configuration waits runs on the locked one, even before ours is fully down
    func testLockedStart() {
        XCTAssertEqual(TunnelMgr.lockedStart(lockedPending: true, .disconnected), .switchNow)
        XCTAssertEqual(TunnelMgr.lockedStart(lockedPending: true, .disconnecting), .switchOnceDown,
                       "turned back on while going down")
        XCTAssertEqual(TunnelMgr.lockedStart(lockedPending: true, .connected), .none)
        XCTAssertEqual(TunnelMgr.lockedStart(lockedPending: true, .invalid), .none)
        XCTAssertEqual(TunnelMgr.lockedStart(lockedPending: false, .disconnected), .none)
        XCTAssertEqual(TunnelMgr.lockedStart(lockedPending: false, .disconnecting), .none)
    }

    func testLockedPendingTakesOverNow_ignoresUnusableOrUnlocked() {
        let ours = makeManager(bid, "ours")
        let unlocked = makeManager(bid, "unlocked", interceptOnly: true)
        let invalid = makeManager(bid, "invalid")
        (invalid.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration =
            [ProviderConfig.LOCKED_KEY: true, ProviderConfig.INTERCEPT_ONLY_KEY: true]
        let other = makeManager("org.example.other", "other", locked: true, interceptOnly: true)
        XCTAssertFalse(TunnelMgr.lockedPendingTakesOverNow([unlocked, ours], ours, bid))
        XCTAssertFalse(TunnelMgr.lockedPendingTakesOverNow([invalid, ours], ours, bid))
        XCTAssertFalse(TunnelMgr.lockedPendingTakesOverNow([other, ours], ours, bid))
    }

    func testSupersededManagers_keepsActive() {
        let ours = makeManager(bid, "ours")
        let locked = makeManager(bid, "locked", locked: true)
        let superseded = TunnelMgr.supersededManagers([ours, locked], locked, bid) { $0 === ours ? .connecting : .disconnected }
        XCTAssertTrue(superseded.isEmpty)
    }

    func testPreferredManager_invalidLocked_ignored() {
        // A broken profile must not displace a working config
        let ours = makeManager(bid, "ours")
        let invalid = makeManager(bid, "invalid")
        (invalid.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration = [ProviderConfig.LOCKED_KEY: true]
        XCTAssertTrue(TunnelMgr.preferredManager([invalid, ours], bid) === ours)
        XCTAssertTrue(TunnelMgr.preferredManager([ours, invalid], bid) === ours)
        XCTAssertTrue(TunnelMgr.preferredManager([invalid], bid) === invalid) // only option, reports its config error
        XCTAssertTrue(TunnelMgr.supersededManagers([ours, invalid], invalid, bid).isEmpty)
        XCTAssertFalse(TunnelMgr.lockedPending([ours, invalid], ours, bid))
    }

    func testSavePreferences_locked_refusesWithoutSaving() {
        var saveError:Error?
        TunnelMgr.shared.savePreferences(makeManager(bid, "locked", locked: true)) { saveError = $0 }
        XCTAssertNotNil(saveError) // reported synchronously, before any system call
    }

    func testLogSettings() {
        let configured:TunnelMgr.LogSettings = (.INFO, false)
        let session:TunnelMgr.LogSettings = (.TRACE, true)
        XCTAssertEqual(TunnelMgr.logSettings(configured, session: session, locked: true).level, .TRACE)
        XCTAssertTrue(TunnelMgr.logSettings(configured, session: session, locked: true).tlsuv)
        XCTAssertEqual(TunnelMgr.logSettings(configured, session: nil, locked: true).level, .INFO)
        // Unlocked changes are saved, so the configuration is current
        XCTAssertEqual(TunnelMgr.logSettings(configured, session: session, locked: false).level, .INFO)
        XCTAssertFalse(TunnelMgr.logSettings(configured, session: session, locked: false).tlsuv)
    }

    func testStartAction() {
        XCTAssertEqual(TunnelMgr.startAction(enabled: true, locked: false, status: .disconnected), .start)
        XCTAssertEqual(TunnelMgr.startAction(enabled: true, locked: true, status: .disconnected), .start)
        XCTAssertEqual(TunnelMgr.startAction(enabled: false, locked: false, status: .disconnected), .saveAndStart)
        XCTAssertEqual(TunnelMgr.startAction(enabled: false, locked: true, status: .disconnected), .lockedDisabled)
        // Removed configuration
        XCTAssertEqual(TunnelMgr.startAction(enabled: true, locked: false, status: .invalid), .saveAndStart)
        XCTAssertEqual(TunnelMgr.startAction(enabled: true, locked: true, status: .invalid), .createDefault)
    }

    func testPreferredManager_noMatch_fallsBackToFirst() {
        // Existing installs must keep using their saved configuration
        let first = makeManager("org.example.other", "first")
        let noProtocol = makeManager(nil, "second")
        XCTAssertTrue(TunnelMgr.preferredManager([first, noProtocol], bid) === first)
    }

    func testDisconnectAction() {
        typealias Action = TunnelMgr.DisconnectAction
        XCTAssertEqual(TunnelMgr.disconnectAction(restarting: true, lockedPending: true), Action.switchToLocked(start: true))
        XCTAssertEqual(TunnelMgr.disconnectAction(restarting: false, lockedPending: true), Action.switchToLocked(start: false))
        XCTAssertEqual(TunnelMgr.disconnectAction(restarting: true, lockedPending: false), Action.restart)
        XCTAssertEqual(TunnelMgr.disconnectAction(restarting: false, lockedPending: false), Action.none)
    }

    func testEnrollmentPolicy() {
        let policy = CABundlePolicy([String(repeating: "ab", count: 32)])
        XCTAssertEqual(TunnelMgr.enrollmentPolicy(loaded: false, nil), .unknown)
        XCTAssertEqual(TunnelMgr.enrollmentPolicy(loaded: false, policy), .unknown)
        XCTAssertEqual(TunnelMgr.enrollmentPolicy(loaded: true, nil), .unrestricted)
        XCTAssertEqual(TunnelMgr.enrollmentPolicy(loaded: true, policy), .restricted(policy))
    }

    // a waiting locked configuration's policy applies at once: the switch to it can fail and leave ours loaded
    func testEnrollmentPolicy_pendingLockedAppliesFirst() {
        let pending = CABundlePolicy([String(repeating: "ab", count: 32)])
        let loaded = CABundlePolicy([String(repeating: "cd", count: 32)])
        XCTAssertEqual(TunnelMgr.enrollmentPolicy(loaded: true, nil, pendingLocked: pending), .restricted(pending))
        XCTAssertEqual(TunnelMgr.enrollmentPolicy(loaded: true, loaded, pendingLocked: pending), .restricted(pending))
        XCTAssertEqual(TunnelMgr.enrollmentPolicy(loaded: true, loaded, pendingLocked: nil), .restricted(loaded))
        XCTAssertEqual(TunnelMgr.enrollmentPolicy(loaded: false, nil, pendingLocked: pending), .unknown)
    }

    // the identities already there follow the same policy as enrollment
    func testPolicyInEffect_pendingLockedAppliesFirst() {
        let pending = CABundlePolicy([String(repeating: "ab", count: 32)])
        let loaded = CABundlePolicy([String(repeating: "cd", count: 32)])
        XCTAssertEqual(TunnelMgr.policyInEffect(nil, pendingLocked: pending), pending)
        XCTAssertEqual(TunnelMgr.policyInEffect(loaded, pendingLocked: pending), pending)
        XCTAssertEqual(TunnelMgr.policyInEffect(loaded, pendingLocked: nil), loaded)
        XCTAssertNil(TunnelMgr.policyInEffect(nil, pendingLocked: nil))
    }

    // the switch to a waiting locked configuration can fail and leave ours loaded: the identities already there show as
    // blocked by its policy, as enrollment refuses them
    func testIsBlocked_followsThePendingLockedPolicy() {
        let fingerprint = { (pem:String) in CABundlePolicy.fingerprint(CABundlePolicy.certificates(pem)!.first!) }
        let allowsA = CABundlePolicy([fingerprint(CAFixtures.rootA)])
        let allowsB = CABundlePolicy([fingerprint(CAFixtures.rootB)])
        let zid = ZitiIdentity()
        zid.czid = CZiti.ZitiIdentity(id: "id", ztAPIs: ["https://ctrl"], ca: CAFixtures.rootB)
        zid.enrolled = true

        var cache:[String: Bool] = [:]
        XCTAssertFalse(TunnelMgr.isBlocked(zid, allowsB, pendingLocked: nil, cache: &cache))
        cache = [:]
        XCTAssertTrue(TunnelMgr.isBlocked(zid, allowsB, pendingLocked: allowsA, cache: &cache))
        cache = [:]
        XCTAssertTrue(TunnelMgr.isBlocked(zid, nil, pendingLocked: allowsA, cache: &cache))
        cache = [:]
        XCTAssertFalse(TunnelMgr.isBlocked(zid, allowsA, pendingLocked: allowsB, cache: &cache))
        XCTAssertEqual(cache, [CAFixtures.rootB: false], "cached by CA bundle")
        XCTAssertFalse(TunnelMgr.isBlocked(zid, nil, pendingLocked: nil, cache: &cache), "no policy blocks nothing")
    }

    func testConnectedDescription() {
        XCTAssertEqual(TunnelMgr.connectedDescription(interceptOnly: false), "Connected")
        XCTAssertEqual(TunnelMgr.connectedDescription(interceptOnly: true), "Connected (intercept only)")
    }

    // a restart shows as reasserting, as tunnelStatusDidChange reports it
    func testNotifyStatusListeners_tellsThemTheShownStatus() {
        let tmgr = TunnelMgr.shared
        let (callbacks, restarting) = (tmgr.tsChangedCallbacks, tmgr.tunnelRestarting)
        defer { (tmgr.tsChangedCallbacks, tmgr.tunnelRestarting) = (callbacks, restarting) }
        var told:[NEVPNStatus] = []
        tmgr.tsChangedCallbacks = [{ told.append($0) }]

        tmgr.tunnelRestarting = false
        tmgr.notifyStatusListeners()
        tmgr.tunnelRestarting = true
        tmgr.notifyStatusListeners()
        XCTAssertEqual(told, [tmgr.status, .reasserting])
    }
}

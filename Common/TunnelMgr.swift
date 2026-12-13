//
// Copyright 2019-2020 NetFoundry, Inc.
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

import Foundation
import NetworkExtension
import CZiti

class TunnelMgr: NSObject {
    var tpm:NETunnelProviderManager? {
        didSet {
            caBundlePolicy = ProviderConfig.caBundlePolicy((tpm?.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration)
            saveSharedPolicy()
        }
    }
    /// The policy of a waiting locked configuration that restricts networks. Enrollment follows it from the moment the
    /// load finds it, not once the tunnel restarts on it: the switch can fail and leave ours loaded
    private(set) var pendingLockedPolicy:CABundlePolicy? {
        didSet {
            blockedByBundle = [:]
            saveSharedPolicy()
        }
    }

    /// The mode of a waiting locked configuration that takes over now, nil when none does. The labels follow it once the
    /// load that finds it succeeds, as enrollment follows a waiting policy: the switch can fail and leave ours loaded. Not
    /// shared with the share extension, which shows no labels
    private var pendingLockedInterceptOnly:Bool?

    private func saveSharedPolicy() {
#if os(iOS)
        // the share extension enrolls one-time tokens itself
        if let url = SharedRestrictions.url {
            SharedRestrictions.save(caBundlePolicy: policyInEffect, to: url)
        }
#endif
    }
    /// The networks identities may belong to, from the loaded configuration (nil: no restriction)
    private(set) var caBundlePolicy:CABundlePolicy? {
        didSet { blockedByBundle = [:] }
    }
    private var blockedByBundle:[String: Bool] = [:]
    private var policyInEffect:CABundlePolicy? {
        return TunnelMgr.policyInEffect(caBundlePolicy, pendingLocked: pendingLockedPolicy)
    }

    /// The networks identities may belong to now: `pendingLocked`, a waiting locked configuration's policy, applies
    /// ahead of the loaded configuration's, for enrollment and for the identities already there alike
    static func policyInEffect(_ policy:CABundlePolicy?, pendingLocked:CABundlePolicy?) -> CABundlePolicy? {
        return pendingLocked ?? policy
    }

    /// The policy as enrollment sees it, which can't be known before a tunnel configuration has loaded
    var enrollmentPolicy:Enrollment.Policy {
#if targetEnvironment(simulator)
        // the simulator can't load tunnel configurations ("IPC failed"), so no profile can apply there
        let loaded = true
#else
        let loaded = tpm != nil
#endif
        return TunnelMgr.enrollmentPolicy(loaded: loaded, caBundlePolicy, pendingLocked: pendingLockedPolicy)
    }

    static func enrollmentPolicy(loaded:Bool, _ policy:CABundlePolicy?, pendingLocked:CABundlePolicy? = nil) -> Enrollment.Policy {
        guard loaded else { return .unknown }
        return policyInEffect(policy, pendingLocked: pendingLocked).map { .restricted($0) } ?? .unrestricted
    }

    /// Whether the policy in effect blocks an identity, cached by CA bundle since the identity screens ask on every refresh
    func isBlocked(_ zid:ZitiIdentity) -> Bool {
        return TunnelMgr.isBlocked(zid, caBundlePolicy, pendingLocked: pendingLockedPolicy, cache: &blockedByBundle)
    }

    /// `cache` holds the answers by CA bundle: empty it whenever either policy changes
    static func isBlocked(_ zid:ZitiIdentity, _ policy:CABundlePolicy?, pendingLocked:CABundlePolicy?,
                          cache:inout [String: Bool]) -> Bool {
        guard let policy = policyInEffect(policy, pendingLocked: pendingLocked), zid.isEnrolled else { return false }
        let bundle = zid.czid?.ca ?? ""
        if let blocked = cache[bundle] { return blocked }
        let blocked = policy.blocks(zid)
        cache[bundle] = blocked
        return blocked
    }
    var tunnelRestarting = false
    private var loading = false
    /// Whether a configuration load has finished (or failed) since launch, so what's loaded can be reported
    private(set) var loadedOnce = false
    private var loadedBid:String?
    /// Whether a locked configuration is waiting to take over from the loaded one
    private(set) var lockedPending = false
    /// A switch to the waiting locked configuration that found a load running, made once it finishes: true to also
    /// start the tunnel. The running load can't stand in for it, since it may have listed the configurations while
    /// ours was still active, and so kept ours
    private var deferredSwitch:Bool?
    /// Rechecks scheduled after a configuration change, so a burst of notifications shares one set
    private var configRechecksPending = false
    /// A profile's configuration can become readable after its change notification, with no second notification
    /// (seen on macOS 26.5), so changes are looked at again after these delays
    static let configRecheckDelays:[TimeInterval] = [2, 10]
    var tlsuvLoggingEnabled = false
    
    typealias LogSettings = (level:ZitiLog.LogLevel, tlsuv:Bool)
    /// Log settings changed in the app while locked. They only reach the running tunnel, so they apply until it restarts.
    private var sessionLogSettings:LogSettings?
    let ipcClient = IpcAppClient()
    
    var zids:[ZitiIdentity] = [] {
        didSet { StatusSummary.reportChanged() }
    }
    var zidStore = ZitiIdentityStore()
    
    typealias TunnelStateChangedCallback = ((NEVPNStatus)->Void)
    var tsChangedCallbacks:[TunnelStateChangedCallback] = []
    
    #if targetEnvironment(simulator)
    var _status:NEVPNStatus = .disconnected
    var status:NEVPNStatus {
        get { return _status }
        set {
            _status = newValue
            let zidStore = ZitiIdentityStore()
            let (zids, _)  = zidStore.loadAll()
            zids?.forEach { zid in
                if zid.isEnabled {
                    zid.edgeStatus = ZitiIdentity.EdgeStatus(Date().timeIntervalSince1970, status: .Available)
                }
                _ = zidStore.update(zid, [.EdgeStatus])
            }
            tunnelStatusDidChange(Notification(name: NSNotification.Name.NEVPNStatusDidChange))
        }
    }
    #else
    var status:NEVPNStatus {
        get {
            if let status = tpm?.connection.status { return status }
            return .invalid
        }
    }
    #endif
    
    static let shared = TunnelMgr()
    private override init() {}
    deinit { NotificationCenter.default.removeObserver(self) }
    
    static func isLocked(_ mgr:NETunnelProviderManager?) -> Bool {
        return ProviderConfig.isLocked((mgr?.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration)
    }
    
    typealias StatusOf = (NETunnelProviderManager) -> NEVPNStatus
    
    private static func targets(_ mgr:NETunnelProviderManager, _ bid:String) -> Bool {
        return (mgr.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == bid
    }
    
    /// A locked configuration that would actually work. An invalid one never displaces ours.
    private static func isUsableLocked(_ mgr:NETunnelProviderManager) -> Bool {
        guard isLocked(mgr), let conf = (mgr.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration else {
            return false
        }
        return ProviderConfig().validateDictionaty(conf) == nil
    }
    
    private static func isActive(_ status:NEVPNStatus) -> Bool {
        return status != .disconnected && status != .invalid
    }
    
    /// Prefer a configuration that targets our provider: an active one first (so the running tunnel stays
    /// controllable), then a valid locked one, then an unlocked one. Falls back to the first saved configuration
    /// (the previous behavior) so an existing install is never orphaned.
    static func preferredManager(_ managers:[NETunnelProviderManager], _ bid:String,
                                 _ statusOf:StatusOf = { $0.connection.status }) -> NETunnelProviderManager? {
        let matching = managers.filter { targets($0, bid) }
        matching.filter { isLocked($0) && !isUsableLocked($0) }.forEach {
            zLog.warn("Ignoring invalid locked tunnel configuration \"\($0.localizedDescription ?? "")\"")
        }
        if let match = matching.first(where: { isActive(statusOf($0)) }) ??
                       matching.first(where: { isUsableLocked($0) }) ??
                       matching.first(where: { !isLocked($0) }) ?? matching.first {
            if matching.count > 1 {
                zLog.warn("Found \(matching.count) tunnel configurations for \(bid), using \"\(match.localizedDescription ?? "")\"")
            }
            return match
        }

        if let first = managers.first {
            zLog.warn("No tunnel configuration targets \(bid), using \"\(first.localizedDescription ?? "")\"")
            return first
        }
        return nil
    }
    
    /// Our own configurations superseded by a locked one. Active ones are left alone (removing
    /// would drop the tunnel) and picked up on a later load.
    static func supersededManagers(_ managers:[NETunnelProviderManager], _ preferred:NETunnelProviderManager, _ bid:String,
                                   _ statusOf:StatusOf = { $0.connection.status }) -> [NETunnelProviderManager] {
        guard isUsableLocked(preferred) else { return [] }
        return managers.filter {
            $0 !== preferred && !isLocked($0) && targets($0, bid) && !isActive(statusOf($0))
        }
    }
    
    /// True when a locked configuration is waiting for the preferred (active, unlocked) one to disconnect
    static func lockedPending(_ managers:[NETunnelProviderManager], _ preferred:NETunnelProviderManager, _ bid:String) -> Bool {
        return !isLocked(preferred) && managers.contains { targets($0, bid) && isUsableLocked($0) }
    }

    /// The settings of the waiting locked configuration, nil when none waits. The one the switch loads
    /// (preferredManager's choice once ours is down), so the settings checked are the ones that apply
    private static func lockedPendingConfig(_ managers:[NETunnelProviderManager], _ preferred:NETunnelProviderManager, _ bid:String) -> ProviderConfigDict? {
        guard !isLocked(preferred), let next = managers.first(where: { targets($0, bid) && isUsableLocked($0) }) else {
            return nil
        }
        return (next.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration
    }

    /// The policy of the waiting locked configuration when it restricts networks (`allowedCAs`), nil when it doesn't or
    /// none waits
    static func lockedPendingPolicy(_ managers:[NETunnelProviderManager], _ preferred:NETunnelProviderManager, _ bid:String) -> CABundlePolicy? {
        return ProviderConfig.caBundlePolicy(lockedPendingConfig(managers, preferred, bid))
    }

    /// Whether the waiting locked configuration keeps the device from hosting (`interceptOnly`), when it takes over now.
    /// Nil when none waits or it waits for a disconnect, so ours stays in effect until then
    static func lockedPendingInterceptOnly(_ managers:[NETunnelProviderManager], _ preferred:NETunnelProviderManager, _ bid:String) -> Bool? {
        guard lockedPendingTakesOverNow(managers, preferred, bid) else { return nil }
        return ProviderConfig.interceptOnly(lockedPendingConfig(managers, preferred, bid))
    }

    /// True when a waiting locked configuration doesn't wait for a disconnect the user can put off, and the tunnel
    /// restarts on it now: it restricts networks (`allowedCAs`) or keeps the device from hosting (`interceptOnly`)
    static func lockedPendingTakesOverNow(_ managers:[NETunnelProviderManager], _ preferred:NETunnelProviderManager, _ bid:String) -> Bool {
        guard let conf = lockedPendingConfig(managers, preferred, bid) else { return false }
        return ProviderConfig.caBundlePolicy(conf) != nil || ProviderConfig.interceptOnly(conf)
    }

    /// What a restart (after a settings or identity change, or a locked configuration's takeover) does
    enum RestartAction : Equatable {
        /// the tunnel is running: stop it, and start it again once it's down
        case restart
        /// the app's own restart is taking the tunnel down, and its start picks up the change
        case inProgress
        /// the tunnel is going down (the user may have just turned it off), or has no usable configuration (`.invalid`
        /// never reports the disconnect a restart waits for): the change applies at the next start
        case notRunning
        /// the tunnel is down: the change applies at the next start
        case none
    }

    /// Only a running tunnel restarts, and a tunnel going down stays down (a takeover's disconnect loads the locked
    /// configuration). A running tunnel is stopped again even with a restart on its way, so a restart that never saw
    /// the disconnect can't block later ones
    static func restartAction(_ status:NEVPNStatus, restarting:Bool) -> RestartAction {
        switch status {
        case .connected, .connecting, .reasserting: return .restart
        case .disconnecting: return restarting ? .inProgress : .notRunning
        case .invalid: return .notRunning
        default: return .none
        }
    }

    /// How a start goes while a locked configuration waits: on it, never on the configuration it replaces
    enum LockedStart : Equatable {
        /// none waits, or the tunnel is up: start as usual
        case none
        /// the tunnel is down: switch, then start
        case switchNow
        /// the tunnel is going down: switch and start once it's down, as a restart does
        case switchOnceDown
    }

    static func lockedStart(lockedPending:Bool, _ status:NEVPNStatus) -> LockedStart {
        guard lockedPending else { return .none }
        switch status {
        case .disconnected: return .switchNow
        case .disconnecting: return .switchOnceDown
        default: return .none
        }
    }

    /// What to do once the tunnel is down
    enum DisconnectAction : Equatable {
        case none, restart
        /// Load the waiting locked configuration, and start the tunnel on it when `start`
        case switchToLocked(start:Bool)
    }

    /// A waiting locked configuration takes over on any restart, and when the user disconnects. Never a restart on
    /// ours while one waits, even if a load is running (the switch waits for it instead)
    static func disconnectAction(restarting:Bool, lockedPending:Bool) -> DisconnectAction {
        if lockedPending {
            return .switchToLocked(start: restarting)
        }
        return restarting ? .restart : .none
    }

    typealias LoadCompletionHandler = (NETunnelProviderManager?, Error?) -> Void
    
    /// Loads the preferred tunnel configuration, creating one on first run. Reloads pass `createIfMissing: false`
    /// so a deleted configuration or a denied permission prompt doesn't trigger another prompt. Skipped while a
    /// load (including a first-run save) is in progress, so overlapping calls can't create duplicate configurations.
    func loadFromPreferences(_ bid:String, createIfMissing:Bool = true, _ completionHandler: LoadCompletionHandler? = nil) {
        guard !loading else {
            zLog.info("Tunnel configuration load already in progress")
            return
        }
        loading = true
        loadedBid = bid
        
        var tpm = NETunnelProviderManager()
        var switchToLocked = false
        NETunnelProviderManager.loadAllFromPreferences { [weak self] savedManagers, error in
            if let error = error {
                zLog.error(error.localizedDescription)
                self?.loadFinished()
                completionHandler?(nil, error)
                return
            }
            
            // none without a configuration to wait on. The policy is set once per listing, so the share extension never
            // sees it cleared in between
            var pendingPolicy:CABundlePolicy?
            var pendingInterceptOnly:Bool?
            if let savedManagers = savedManagers, let preferred = TunnelMgr.preferredManager(savedManagers, bid) {
                tpm = preferred
                self?.lockedPending = TunnelMgr.lockedPending(savedManagers, preferred, bid)
                pendingPolicy = TunnelMgr.lockedPendingPolicy(savedManagers, preferred, bid)
                pendingInterceptOnly = TunnelMgr.lockedPendingInterceptOnly(savedManagers, preferred, bid)
                switchToLocked = TunnelMgr.lockedPendingTakesOverNow(savedManagers, preferred, bid)
                
                TunnelMgr.supersededManagers(savedManagers, preferred, bid).forEach { mgr in
                    let name = mgr.localizedDescription ?? ""
                    zLog.info("Removing tunnel configuration \"\(name)\", superseded by locked configuration")
                    mgr.removeFromPreferences { error in
                        if let error = error {
                            zLog.warn("Unable to remove tunnel configuration \"\(name)\": \(error.localizedDescription)")
                        }
                    }
                }
            } else if !createIfMissing {
                zLog.info("No tunnel configuration found, not creating one on reload")
                self?.pendingLockedPolicy = nil
                self?.pendingLockedInterceptOnly = nil
                self?.loadFinished()
                completionHandler?(nil, nil)
                return
            }
            self?.pendingLockedPolicy = pendingPolicy

            tpm.loadFromPreferences { error in
                if let error = error {
                    zLog.error(error.localizedDescription)
                    self?.loadFinished()
                    completionHandler?(nil, error)
                    return
                }
                
                // This won't happen unless first time run and no profile preference has been imported
                let creating = tpm.protocolConfiguration == nil
                if creating {
                    
                    let providerProtocol = NETunnelProviderProtocol()
                    providerProtocol.providerBundleIdentifier = bid
                    
                    let defaultProviderConf = ProviderConfig()
                    providerProtocol.providerConfiguration = defaultProviderConf.createDictionary()
                    providerProtocol.serverAddress = defaultProviderConf.ipAddress
                    providerProtocol.username = defaultProviderConf.username
                    
                    tpm.protocolConfiguration = providerProtocol
                    tpm.localizedDescription = defaultProviderConf.localizedDescription
                    tpm.isEnabled = true
                    
                    self?.savePreferences(tpm) { error in
                        guard error == nil else {
                            self?.loadFinished()
                            return
                        }
                        zLog.info("Re-loading preferences")
                        // ios hack per apple forums (else NEVPNErrorDomain Code=1)
                        tpm.loadFromPreferences { error in
                            zLog.error("Re-loaded preferences, error=\(error != nil)")
                            self?.loadFinished()
                        }
                    }
                }
                
                if let tmgr = self {
                    // Get notified when tunnel status changes
                    NotificationCenter.default.removeObserver(tmgr)
                    NotificationCenter.default.addObserver(tmgr, selector:
                        #selector(TunnelMgr.tunnelStatusDidChange(_:)), name:
                        NSNotification.Name.NEVPNStatusDidChange, object: nil)
                    NotificationCenter.default.addObserver(tmgr, selector:
                        #selector(TunnelMgr.tunnelConfigurationDidChange(_:)), name:
                        NSNotification.Name.NEVPNConfigurationChange, object: nil)
                
                    tmgr.tpm = tpm
                    tmgr.pendingLockedInterceptOnly = pendingInterceptOnly

                    tmgr.applyLogSettings()
                    
                    if !creating { tmgr.loadFinished() }
                    completionHandler?(tpm, nil)
                    tmgr.tsChangedCallbacks.forEach { cb in cb(tmgr.status) }

                    if switchToLocked {
                        zLog.info("Locked configuration restricts networks or hosting, taking over on a restart")
                        tmgr.restartTunnel()
                    }
                } else {
                    completionHandler?(nil, ZitiError("Tunnel preferencecs load fail due to retain scope"))
                }
            }
        }
    }
    
    /// Log settings for the app: the configuration's, unless a locked configuration's were changed for the running tunnel
    static func logSettings(_ configured:LogSettings, session:LogSettings?, locked:Bool) -> LogSettings {
        guard locked, let session = session else { return configured }
        return session
    }
    
    /// Sets the app's logger from the loaded configuration
    private func applyLogSettings() {
        guard let conf = (tpm?.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration else {
            zLog.info("No log level found.  Using default")
            return
        }
        let pc = ProviderConfig()
        if let error = pc.parseDictionary(conf) {
            zLog.error("Unable to parse provider config to determine logger settings: \(error.localizedDescription)")
            return
        }
        let configured = (ZitiLog.LogLevel(rawValue: Int32(pc.logLevel)) ?? ZitiLog.LogLevel.INFO, Bool(pc.logTlsuv))
        let (ll, tlsuv) = TunnelMgr.logSettings(configured, session: sessionLogSettings, locked: TunnelMgr.isLocked(tpm))
        zLog.info("Updating log level to \(ll.rawValue) (\(ll))")
        ZitiLog.setLogLevel(ll)
        
        tlsuvLoggingEnabled = tlsuv
        ZitiLog.setLogLevel(tlsuv ? ll : ZitiLog.LogLevel.ERROR, module: "tlsuv")
        Logger.updateRotateSettings(pc.logRotateDaily, pc.logRotateCount, pc.logRotateSizeMB)
    }
    
    /// A profile installed or removed while the app runs is picked up now, not when the app next comes to the front:
    /// until then the configuration it supersedes could still be connected from the system's VPN settings
    @objc func tunnelConfigurationDidChange(_ notification: Notification?) {
        guard let bid = loadedBid else { return }
        loadFromPreferences(bid, createIfMissing: false)

        guard !configRechecksPending else { return }
        configRechecksPending = true
        let delays = TunnelMgr.configRecheckDelays
        for (i, delay) in delays.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                if i == delays.count - 1 { self?.configRechecksPending = false }
                zLog.info("Rechecking tunnel configurations after a change")
                self?.loadFromPreferences(bid, createIfMissing: false)
            }
        }
    }

    @objc func tunnelStatusDidChange(_ notification: Notification?) {
        // A starting tunnel reads its log settings from the configuration, so the app goes back to them too
        if status == .connecting && sessionLogSettings != nil {
            sessionLogSettings = nil
            applyLogSettings()
        }
        
        if tunnelRestarting == true {
            if status == .disconnected {
                tunnelRestarting = false
                onDisconnected(restarting: true)
            }
            tsChangedCallbacks.forEach { cb in cb(.reasserting) }
        } else {
            if status == .disconnected {
                onDisconnected(restarting: false)
            }
            tsChangedCallbacks.forEach { cb in cb(status) }
        }
        StatusSummary.reportChanged()
    }

    private func onDisconnected(restarting:Bool) {
        switch TunnelMgr.disconnectAction(restarting: restarting, lockedPending: lockedPending) {
        case .none:
            break
        case .restart:
            do {
                try startTunnel()
            } catch {
                zLog.error("Failed (re-)starting tunnel \(error.localizedDescription)")
            }
        case .switchToLocked(let start):
            switchToLocked(start: start)
        }
    }

    /// Loads the waiting locked configuration now that ours is down, which makes it the preferred one
    private func switchToLocked(start:Bool) {
        guard let bid = loadedBid else { return }
        guard !loading else {
            zLog.info("Tunnel down, switching to locked configuration once the current load finishes")
            deferredSwitch = (deferredSwitch ?? false) || start
            return
        }
        zLog.info("Tunnel down, switching to locked configuration")
        // lockedPending stays set until the load replaces it: if the load fails, the next disconnect or restart tries again
        loadFromPreferences(bid, createIfMissing: false) { [weak self] mgr, error in
            guard start else { return }
            guard mgr != nil, error == nil else {
                // safer down than on the configuration it replaces; loadFromPreferences logged why
                zLog.error("Unable to load the locked configuration, leaving the tunnel down")
                return
            }
            do {
                try self?.startTunnel()
            } catch {
                zLog.error("Failed starting tunnel on locked configuration \(error.localizedDescription)")
            }
        }
    }

    private func loadFinished() {
        loading = false
        loadedOnce = true
        StatusSummary.reportChanged()
        if let start = deferredSwitch {
            deferredSwitch = nil
            // after the finished load's completion handlers, so it doesn't start a load in the middle of them
            DispatchQueue.main.async { self.switchToLocked(start: start) }
        }
    }

    /// Saves the tunnel configuration (the loaded one unless another is given). All app-side
    /// writes go through here so failures are reported consistently. Locked configurations are never saved.
    func savePreferences(_ mgr:NETunnelProviderManager? = nil, _ completionHandler:((Error?) -> Void)? = nil) {
        guard let mgr = mgr ?? tpm else {
            let error = ZitiError("Unable to save tunnel configuration: not loaded")
            zLog.error(error.localizedDescription)
            completionHandler?(error)
            return
        }
        guard !TunnelMgr.isLocked(mgr) else {
            let error = ZitiError("Unable to save tunnel configuration: locked")
            zLog.warn(error.localizedDescription)
            completionHandler?(error)
            return
        }
        mgr.saveToPreferences { error in
            if let error = error as NSError? {
                zLog.error("Unable to save tunnel configuration: \(error.localizedDescription) (\(error.domain) \(error.code))")
            } else {
                zLog.info("Saved tunnel configuration")
            }
            completionHandler?(error)
        }
    }
    
    func prefReloadHack(_ tpm: NETunnelProviderManager) {
        savePreferences(tpm) { error in
            guard error == nil else { return }
            zLog.info("Re-loading preferences")
            // ios hack per apple forums (else NEVPNErrorDomain Code=1 on starting tunnel)
            tpm.loadFromPreferences { [weak tpm] error in
                zLog.error("Re-loaded preferences, error=\(error != nil). Attempting to start")
                do {
                    zLog.info("Attempting to start tunnel after load from preferences")
                    try (tpm?.connection as? NETunnelProviderSession)?.startTunnel()
                } catch {
                    zLog.error("Failed starting tunnel after re-enabling. \(error.localizedDescription)")
                }
            }
        }
    }
    
    enum StartAction { case start, saveAndStart, lockedDisabled, createDefault }
    
    /// What starting the tunnel takes, given the loaded configuration's state
    static func startAction(enabled:Bool, locked:Bool, status:NEVPNStatus) -> StartAction {
        // A removed configuration (e.g., deleted in system settings) reports .invalid. Saving re-creates it,
        // except a locked one, which is replaced by our default configuration.
        if status == .invalid { return locked ? .createDefault : .saveAndStart }
        if enabled { return .start }
        // Re-enabling requires a save, which a locked configuration doesn't allow
        return locked ? .lockedDisabled : .saveAndStart
    }
    
    func startTunnel() throws {
        // a locked configuration still waiting while the tunnel is down (its switch didn't load) or going down: start on
        // it rather than on the configuration it replaces
        switch TunnelMgr.lockedStart(lockedPending: lockedPending, status) {
        case .switchNow:
            switchToLocked(start: true)
            return
        case .switchOnceDown:
            zLog.info("Tunnel going down, starting on the locked configuration once it's down")
            tunnelRestarting = true
            return
        case .none:
            break
        }
        guard let tpm = self.tpm else {
            zLog.error("Unable to access TPM")
            return
        }
        
        switch TunnelMgr.startAction(enabled: tpm.isEnabled, locked: TunnelMgr.isLocked(tpm), status: status) {
        case .start:
            guard let tps = (tpm.connection as? NETunnelProviderSession) else {
                zLog.error("Unable to access connection as NETunnelProviderSession")
                return
            }
            zLog.info("starting tunnel")
            try tps.startTunnel()
            zLog.info("start tunnel called with no error")
            
            if #available(iOS 16, *), #available(macOS 13, *) {
                tps.fetchLastDisconnectError { err in
                    guard let err = err else {
                        zLog.info("No lastDisconnect error found")
                        return
                    }
                    zLog.error("lastDisconnectError: \(err.localizedDescription)")
                    
                    guard !TunnelMgr.isLocked(tpm) else {
                        zLog.info("Tunnel configuration is locked, skipping reload prefs hack")
                        return
                    }
                    zLog.info("Attempting reload prefs hack")
                    self.prefReloadHack(tpm)
                }
            }
        case .saveAndStart:
            zLog.warn(status == .invalid ? "startTunnel - tunnel configuration was removed. Re-creating and starting tunnel" :
                                           "startTunnel - tunnel not enabled.  Re-enabling and starting tunnel")
            tpm.isEnabled = true
            self.prefReloadHack(tpm)
        case .lockedDisabled:
            zLog.warn("startTunnel - tunnel not enabled and configuration is locked")
            throw ZitiError("Ziti is not enabled in system VPN settings. Select it there to connect.")
        case .createDefault:
            zLog.warn("startTunnel - locked tunnel configuration was removed. Creating default configuration")
            if let bid = loadedBid { loadFromPreferences(bid) }
        }
    }
    
    /// The user turning the tunnel off. It stays off: a restart or start that was waiting for the tunnel to go down
    /// (e.g., the user turned it on again while it was going down) is dropped, and a waiting switch to a locked
    /// configuration still loads it, without starting
    func stopTunnel() {
        if tunnelRestarting {
            zLog.info("Tunnel turned off, not starting it again once it's down")
            tunnelRestarting = false
            notifyStatusListeners()
        }
        if deferredSwitch == true {
            deferredSwitch = false
        }
        stopSession()
    }

    private func stopSession() {
        (tpm?.connection as? NETunnelProviderSession)?.stopTunnel()
    }
    
    func restartTunnel() {
        #if targetEnvironment(simulator)
        zLog.info("Simulator ignoring tunnel restart check")
        #else
        switch TunnelMgr.restartAction(status, restarting: tunnelRestarting) {
        case .restart:
            zLog.info("Restarting tunnel")
            tunnelRestarting = true
            stopSession()
        case .inProgress:
            zLog.info("Tunnel restart already under way")
        case .notRunning:
            zLog.info("Tunnel not running, not restarting it, the change applies at the next start")
        case .none:
            break
        }
        #endif
    }
    
    func loadZids() -> ZitiError? {
        let (loadedZids, err) = zidStore.loadAll()
        if err != nil || loadedZids == nil {
            zLog.warn(err?.errorDescription ?? "Error loading identities from store")
        }
        self.zids = loadedZids ?? []
        return err
    }
    
    func allEnabledZidsFullyAvailable() -> Bool {
        for z in zids {
            if z.isEnabled && (z.edgeStatus?.status ?? .Unavailable != .Available) {
                return false
            }
        }
        return true
    }
    
    func updateLogLevel(_ level:ZitiLog.LogLevel) {
        zLog.info("Updating log level to \(level)")
        ZitiLog.setLogLevel(level)
        var tlsuvLevel = ZitiLog.LogLevel.ERROR
        if self.tlsuvLoggingEnabled { tlsuvLevel = level }
        ZitiLog.setLogLevel(tlsuvLevel, module: "tlsuv")
        guard let tpm = tpm else {
            zLog.error("Invalid tunnel provider. Tunnel logging level not updated")
            return
        }
        
        if TunnelMgr.isLocked(tpm) {
            zLog.info("Tunnel configuration is locked. Log level applies until the tunnel restarts")
            sessionLogSettings = (level, tlsuvLoggingEnabled)
            sendLogLevel(level, tlsuvLevel)
        } else if var conf = (tpm.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration {
            // update logLevel
            conf[ProviderConfig.LOG_LEVEL_KEY] = String(level.rawValue)
            conf[ProviderConfig.LOG_TLSUV_KEY] = self.tlsuvLoggingEnabled
            (tpm.protocolConfiguration as! NETunnelProviderProtocol).providerConfiguration = conf
            
            zLog.info("Updated providerConfiguration: \(conf)")
            
            savePreferences(tpm) { error in
                if error == nil {
                    self.sendLogLevel(level, tlsuvLevel)
                }
            }
        } else {
            zLog.info("No log level found.  Using default")
        }
    }
    
    private func sendLogLevel(_ level:ZitiLog.LogLevel, _ tlsuvLevel:ZitiLog.LogLevel) {
        // sendProviderMessage
        zLog.info("Sending logLevel \(level) to provider")
        let msg = IpcSetLogLevelMessage(level.rawValue)
        ipcClient.sendToAppex(msg) { _, zErr in
            guard zErr == nil else {
                zLog.error("Unable to send provider message to update global logLevel to \(level): \(zErr!.localizedDescription)")
                return
            }
        }
        let tlsuvMsg = IpcSetLogLevelMessage(tlsuvLevel.rawValue, module: "tlsuv")
        ipcClient.sendToAppex(tlsuvMsg) { _, zErr in
            guard zErr == nil else {
                zLog.error("Unable to send provider message to update tlsuv logLevel to \(level): \(zErr!.localizedDescription)")
                return
            }
        }
    }
    
    /// Whether the labels show the tunnel hosting nothing: the mode of a waiting locked configuration that takes over now,
    /// else the loaded configuration's (the tunnel watches it, so it takes the mode at start and on a change). The
    /// labels lead the switch for as long as the restart takes, and stay with the locked mode if the switch fails, since
    /// the tunnel then stays down
    var interceptOnly:Bool {
        let loaded = ProviderConfig.interceptOnly((tpm?.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration)
        return TunnelMgr.interceptOnlyInEffect(loaded, pendingLocked: pendingLockedInterceptOnly)
    }

    static func interceptOnlyInEffect(_ interceptOnly:Bool, pendingLocked:Bool?) -> Bool {
        return pendingLocked ?? interceptOnly
    }

    static func connectedDescription(interceptOnly:Bool) -> String {
        return interceptOnly ? "Connected (intercept only)" : "Connected"
    }

    /// The status as the app shows it: reasserting through a restart, rather than down and up again
    var shownStatus:NEVPNStatus {
        return tunnelRestarting ? .reasserting : status
    }

    /// Tells the status listeners again after a saved change they show (the status text says the intercept-only mode)
    func notifyStatusListeners() {
        let status = shownStatus
        tsChangedCallbacks.forEach { cb in cb(status) }
        StatusSummary.reportChanged()
    }

    func reassert() {
        guard self.status == .connected else {
            return
        }
        
        zLog.info("Notifying appex to reassert tunnel configuration")
        let msg = IpcReassertMessage()
        self.ipcClient.sendToAppex(msg) { _, zErr in
            guard zErr == nil else {
                zLog.error("Unable to send provider message to reassert tunnel configuration: \(zErr!.localizedDescription)")
                return
            }
        }
    }
    
    func sendEnabledMessage(_ zid:ZitiIdentity, _ completionHandler: @escaping (Int64) -> Void) {
        guard self.status == .connected else {
            completionHandler(0)
            return
        }
        
        let enabled = zid.isEnabled
        zLog.info("Sending message to set enabled to \(enabled) for identity \(zid.name):\(zid.id), controller: \(zid.czid?.ztAPI ?? "--")")
        let msg = IpcSetEnabledMessage(zid.id, enabled)
        self.ipcClient.sendToAppex(msg) { respMsg, zErr in
            guard zErr == nil else {
                zLog.error("Unable to send provider message to set enabled to \(enabled) for identity \(zid.name):\(zid.id), \(zErr!.localizedDescription)")
                return
            }
            guard let setEnabledRespMsg = respMsg as? IpcSetEnabledResponseMessage else {
                let msgType = respMsg != nil ? "\(respMsg!.meta.msgType)" : "unknown"
                zLog.error("Unexpected response message type \(msgType)")
                return
            }
            guard let code = setEnabledRespMsg.code else {
                zLog.error("Invalid code for IPC Set Enabled Response for \(zid.name):\(zid.id), controller: \(zid.czid?.ztAPI ?? "--")")
                return
            }
            completionHandler(code)
        }
    }
}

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

import Foundation
import NetworkExtension

/// App-side state for support (version, tunnel, settings source, identities), shown ahead of the tunnel's snapshot
class StatusSummary {
    static func statusDescription(_ status:NEVPNStatus) -> String {
        switch status {
        case .invalid: return "Invalid"
        case .disconnected: return "Disconnected"
        case .connecting: return "Connecting"
        case .connected: return "Connected"
        case .reasserting: return "Reasserting"
        case .disconnecting: return "Disconnecting"
        @unknown default: return "Unknown (\(status.rawValue))"
        }
    }

    // Saved settings come back as NSNumber, so booleans would otherwise show as 1 or 0
    private static func valueDescription(_ value:Any) -> String {
        if let num = value as? NSNumber, ProviderConfig.isBoolean(num) {
            return num.boolValue ? "true" : "false"
        }
        if let list = value as? [Any] {
            return list.map { valueDescription($0) }.joined(separator: ", ")
        }
        return "\(value)"
    }

    /// `config` is the saved tunnel configuration, listed as stored (invalid values included). `pendingLocked` is the
    /// policy of a locked configuration waiting to take over, which applies already
    static func text(version:String, status:NEVPNStatus, config:ProviderConfigDict?, pendingLocked:CABundlePolicy? = nil,
                     managedConfig:ManagedConfig?, zids:[ZitiIdentity]) -> String {
        var lines = [
            "======= Status ==========",
            version,
            "Tunnel: \(statusDescription(status))"]
        if let config = config {
            lines.append("Tunnel settings: \(ProviderConfig.isLocked(config) ? "Locked by an installed profile" : "Editable")")
            lines += config.keys.sorted().map { "  \($0): \(valueDescription(config[$0]!))" }
        } else {
            lines.append("Tunnel settings: None saved")
        }
        let policy = TunnelMgr.policyInEffect(ProviderConfig.caBundlePolicy(config), pendingLocked: pendingLocked)
        if let policy = policy {
            let source = pendingLocked != nil ? ", from the waiting locked settings" : ""
            lines.append("Allowed CAs: \(policy.fingerprints.count)\(source)")
        } else if config?[ProviderConfig.ALLOWED_CAS_KEY] != nil {
            lines.append("Allowed CAs: ignored, the tunnel settings aren't locked")
        }
        if let managedConfig = managedConfig {
            lines.append("Managed configuration: \(managedConfig.description)")
        }
        lines.append("Identities: \(zids.count)")
        for zid in zids {
            lines.append("")
            lines.append("Identity: \(zid.name) [\(zid.id)]")
            lines.append("  Controllers: \((zid.czid?.ztAPIs ?? []).joined(separator: ", "))")
            lines.append("  Controller version: \(zid.controllerVersion ?? "--")")
            lines.append("  Enrollment: \(zid.enrollmentStatusDisplay)")
            lines.append("  Enabled: \(zid.isEnabled)")
            lines.append("  Edge: \(zid.edgeStatus?.status.rawValue ?? "--")")
            if zid.isMfaEnabled {
                lines.append("  MFA: \(zid.isMfaVerified ? "Verified" : "Not verified")\(zid.isMfaPending ? ", pending" : "")")
            }
            lines.append("  Services: \(zid.services.count)")
            // so admins can copy the fingerprints for allowed CAs from a device that works
            for cert in CABundlePolicy.certificates(zid.czid?.ca) ?? [] {
                let name = SecCertificateCopySubjectSummary(cert) as String? ?? "?"
                lines.append("  CA: \(name) \(CABundlePolicy.displayFingerprint(cert))")
            }
            if let policy = policy, zid.isEnrolled, case .blocked(let reason) = policy.check(zid.czid?.ca) {
                lines.append("  Blocked: \(reason)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Where device management reads the report: iOS managed app feedback, which an MDM requests from the app
    static let FEEDBACK_KEY = "com.apple.feedback.managed"
    /// macOS: a file in the app group container, read by an inventory script (e.g., a Jamf extension attribute)
    static let REPORT_FILE = "status.plist"

    /// The report's keys. Inventory scripts and MDM smart groups match on them, so they don't change
    enum ReportKey {
        static let VERSION = "version"
        static let TUNNEL_STATUS = "tunnelStatus"
        static let TUNNEL_SETTINGS = "tunnelSettings"
        static let LOCKED_PENDING = "lockedPending"
        static let INTERCEPT_ONLY = "interceptOnly"
        static let ALLOWED_CAS_IGNORED = "allowedCAsIgnored"
        static let ALLOWED_CA_COUNT = "allowedCACount"
        static let IDENTITIES = "identities"
        static let IDENTITIES_ENROLLED = "identitiesEnrolled"
        static let IDENTITIES_ENABLED = "identitiesEnabled"
        static let IDENTITIES_BLOCKED = "identitiesBlocked"
        static let MANAGED_NETWORKS = "managedNetworks"
        static let MANAGED_IDENTITIES = "managedIdentities"
        static let CONTROLLER = "controller"
        static let ENROLLED = "enrolled"
        static let ENABLED = "enabled"
        static let BLOCKED = "blocked"
        static let UPDATED = "updated"
    }

    /// The status for device management inventory. `config` is the loaded tunnel configuration, and `pendingLocked` the
    /// policy of a locked one waiting to take over, which applies already (as in the app). No identity names: the
    /// organization's networks are listed by controller, and identities the user added themselves are only counted
    static func report(version:String, status:NEVPNStatus, config:ProviderConfigDict?, lockedPending:Bool,
                       pendingLocked:CABundlePolicy?, managedConfig:ManagedConfig?, zids:[ZitiIdentity]) -> [String: Any] {
        var settings = "none"
        if let config = config {
            // the app only uses an invalid locked configuration when there's no other
            settings = !ProviderConfig.isLocked(config) ? "editable" :
                (ProviderConfig().validateDictionaty(config) == nil ? "locked" : "invalid")
        }
        var report:[String: Any] = [
            ReportKey.VERSION: version,
            ReportKey.TUNNEL_STATUS: statusDescription(status),
            ReportKey.TUNNEL_SETTINGS: settings,
            ReportKey.LOCKED_PENDING: lockedPending,
            ReportKey.INTERCEPT_ONLY: ProviderConfig.interceptOnly(config),
            ReportKey.IDENTITIES: zids.count,
            ReportKey.IDENTITIES_ENROLLED: zids.filter { $0.isEnrolled }.count,
            ReportKey.IDENTITIES_ENABLED: zids.filter { $0.isEnabled }.count]
        if config?[ProviderConfig.ALLOWED_CAS_KEY] != nil && !ProviderConfig.isLocked(config) {
            report[ReportKey.ALLOWED_CAS_IGNORED] = true
        }
        let loadedPolicy = ProviderConfig.caBundlePolicy(config)
        var cache:[String: Bool] = [:]
        let blocked = zids.map { TunnelMgr.isBlocked($0, loadedPolicy, pendingLocked: pendingLocked, cache: &cache) }
        if let policy = TunnelMgr.policyInEffect(loadedPolicy, pendingLocked: pendingLocked) {
            report[ReportKey.ALLOWED_CA_COUNT] = policy.fingerprints.count
            report[ReportKey.IDENTITIES_BLOCKED] = blocked.filter { $0 }.count
        }
        if let managedConfig = managedConfig {
            report[ReportKey.MANAGED_NETWORKS] = managedConfig.networks.count
            report[ManagedConfig.DISABLE_ADD_IDENTITY_KEY] = managedConfig.disableAddIdentity
            report[ManagedConfig.DISABLE_REMOVE_IDENTITY_KEY] = managedConfig.disableRemoveIdentity
            report[ReportKey.MANAGED_IDENTITIES] = zip(zids, blocked).compactMap { zid, isBlocked -> [String: Any]? in
                guard let network = managedConfig.network(for: zid) else { return nil }
                return [ReportKey.CONTROLLER: network.controller.absoluteString, ReportKey.ENROLLED: zid.isEnrolled,
                        ReportKey.ENABLED: zid.isEnabled, ReportKey.BLOCKED: isBlocked]
            }
        }
        return report
    }

    /// `report` with when it was made, or nil when it's the same as `last`, the last one written
    static func changedReport(_ report:[String: Any], last:NSDictionary?, now:Date) -> [String: Any]? {
        guard last != report as NSDictionary else { return nil }
        var dated = report
        dated[ReportKey.UPDATED] = now
        return dated
    }

    // main queue only
    private static var lastReport:NSDictionary?
    private static var reportPending = false

    /// Updates the report once the current changes are done, if anything in it changed since it was last written (so
    /// the first time, it's written), with when in `updated`. Waits for the tunnel configuration's first load, so it
    /// doesn't report none in the meantime
    static func reportChanged() {
        DispatchQueue.main.async {
            guard !reportPending else { return }
            reportPending = true
            DispatchQueue.main.async {
                reportPending = false
                let tunnelMgr = TunnelMgr.shared
                guard tunnelMgr.loadedOnce else { return }
                let config = (tunnelMgr.tpm?.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration
                let current = report(version: Version.str, status: tunnelMgr.shownStatus, config: config,
                                     lockedPending: tunnelMgr.lockedPending, pendingLocked: tunnelMgr.pendingLockedPolicy,
                                     managedConfig: ManagedConfig.current(), zids: tunnelMgr.zids)
                // kept only once written, so a failed write is tried again on the next change
                guard let dated = changedReport(current, last: lastReport, now: Date()), writeReport(dated) else { return }
                lastReport = current as NSDictionary
            }
        }
    }

#if os(macOS)
    /// The unit tests' host isn't signed for the app group, so writing there asks the user for access to the app's data
    private static let isTestHost:Bool = {
        let env = ProcessInfo.processInfo.environment
        return NSClassFromString("XCTestCase") != nil ||
            ["XCTestConfigurationFilePath", "XCTestBundlePath", "XCTestSessionIdentifier"].contains { env[$0] != nil }
    }()

    /// Writes the report as an XML property list, replacing the file at once so a reader never sees part of it
    static func save(_ report:[String: Any], to url:URL) -> Bool {
        do {
            let data = try PropertyListSerialization.data(fromPropertyList: report, format: .xml, options: 0)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            zLog.error("Unable to write \(url.lastPathComponent): \(error.localizedDescription)")
            return false
        }
    }
#endif

    private static func writeReport(_ report:[String: Any]) -> Bool {
#if os(iOS)
        UserDefaults.standard.set(report, forKey: FEEDBACK_KEY)
        return true
#else
        guard !isTestHost else { return false }
        guard let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroup.APP_GROUP_ID)?
            .appendingPathComponent(REPORT_FILE) else {
            zLog.error("Unable to write \(REPORT_FILE): no app group container")
            return false
        }
        return save(report, to: url)
#endif
    }

    /// Whether the tunnel provider is running and can return its snapshot, e.g., while still connecting
    static func canDump(_ status:NEVPNStatus) -> Bool {
        return status == .connecting || status == .connected || status == .reasserting
    }

    /// Calls back on the main queue with the summary, followed by the tunnel's snapshot when it's running
    static func snapshot(_ completion:@escaping (String) -> Void) {
        let tunnelMgr = TunnelMgr.shared
        let config = (tunnelMgr.tpm?.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration
        let summary = text(version: Version.verboseStr, status: tunnelMgr.status, config: config,
                           pendingLocked: tunnelMgr.pendingLockedPolicy, managedConfig: ManagedConfig.current(),
                           zids: tunnelMgr.zids)
        guard canDump(tunnelMgr.status) else {
            DispatchQueue.main.async { completion(summary + "\nNo connection data available\n") }
            return
        }
        tunnelMgr.ipcClient.sendToAppex(IpcDumpRequestMessage()) { respMsg, zErr in
            var dump = "No connection data available\n"
            if let zErr = zErr {
                zLog.error("Unable to send provider message for snapshot (dump): \(zErr.localizedDescription)")
            } else if let str = (respMsg as? IpcDumpResponseMessage)?.dump {
                zLog.info(str)
                if !str.isEmpty { dump = str }
            } else {
                zLog.error("Unable to parse snapshot (dump) string from response message")
            }
            DispatchQueue.main.async { completion(summary + "\n" + dump) }
        }
    }
}

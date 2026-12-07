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

enum ProviderConfigError : Error {
    case invalidIpAddress
    case invalidSubnetMask
    case invalidMtu
    case invalidDnsAddresses
    case invalidFallbackDns
    case invalidLogRotateCount
    case invalidLogRotateSizeMB
    case invalidProxyHost
    case invalidProxyPort

    var description: String {
        switch self {
        case .invalidIpAddress: return "Invalid IP Address (expect valid IPv4 address)"
        case .invalidSubnetMask: return "Invalid Subnet Mask (axpect valid IPv4 subnet mask)"
        case .invalidMtu: return "Invalid MTU"
        case .invalidDnsAddresses: return "Invalid DNS Addresses (expect comma-delimited list of IPv4 addresses)"
        case .invalidFallbackDns: return "Invalid Fallback DNS (expect valid IPv4 address)"
        case .invalidLogRotateCount: return "Invalid log rotation count"
        case .invalidLogRotateSizeMB: return "Invalid log rotation size (MB)"
        case .invalidProxyHost: return "Proxy Host is required for Manual Proxy mode"
        case .invalidProxyPort: return "Invalid Proxy Port (expect integer 1-65535)"
        }
    }
}

typealias ProviderConfigDict = [String : Any]

class ProviderConfig : NSObject {
    
    static var IP_KEY = "ip"
    static var SUBNET_KEY = "subnet"
    static var MTU_KEY = "mtu"
    static var DNS_KEY = "dns"
    static var FALLBACK_DNS_ENABLED_KEY = "fallbackDnsEnabled"
    static var FALLBACK_DNS_KEY = "fallbackDns"
    static var INTERCEPT_MATCHED_DNS_KEY = "interceptMatchedDns"
    static var INTERCEPT_ONLY_KEY = "interceptOnly"
    static var LOG_LEVEL_KEY = "logLevel"
    static var LOG_TLSUV_KEY = "logTlsuv"
    static var LOW_POWER_MODE_KEY = "lowPowerMode"
    static var LOG_ROTATE_DAILY_KEY = "logRotateDaily"
    static var LOG_ROTATE_COUNT_KEY = "logRotateCount"
    static var LOG_ROTATE_SIZEMB_KEY = "logRotateSizeMB"
    static var PROXY_MODE_KEY = "proxyMode"
    static var PROXY_HOST_KEY = "proxyHost"
    static var PROXY_PORT_KEY = "proxyPort"
    static var LOCKED_KEY = "locked"
    static var ALLOWED_CAS_KEY = "allowedCAs"
    
    // some defaults in case .mobileconfig not used
    var ipAddress:String = "100.64.0.1"
    var subnetMask:String = "255.192.0.0"
#if os(macOS)
    var mtu:Int = 4000
#else
    var mtu:Int = 4000
#endif
    var dnsAddresses:[String] = ["100.64.0.2"]
    var fallbackDnsEnabled = false
    var fallbackDns:String = "1.1.1.1"
    var username = "Ziti"
#if os(macOS)
    var localizedDescription = "Ziti Desktop Edge"
#else
    var localizedDescription = "Ziti Mobile Edge"
#endif
    var logLevel:Int = Int(ZitiLog.LogLevel.INFO.rawValue)
    var logTlsuv:Bool = false
    var interceptMatchedDns:Bool = true
    /// Intercept services, but host none, whatever the identities may bind. Switched without restarting the tunnel
    var interceptOnly:Bool = false
    
    // If never stored, set default value to false
#if os(macOS)
    var lowPowerMode:Bool = false
#else
    var lowPowerMode:Bool = false
#endif
    
#if os(macOS)
    var logRotateDaily:Bool = true
    var logRotateCount:Int = 5
    var logRotateSizeMB:Int = 50
#else
    var logRotateDaily:Bool = true
    var logRotateCount:Int = 2
    var logRotateSizeMB:Int = 5
#endif

    var proxyMode:String = "none"  // "none", "manual", "system"
    var proxyHost:String = ""
    var proxyPort:String = ""
    
    func createDictionary() -> ProviderConfigDict {
        return [ProviderConfig.IP_KEY: self.ipAddress,
                ProviderConfig.SUBNET_KEY: self.subnetMask,
                ProviderConfig.MTU_KEY: String(self.mtu),
                ProviderConfig.LOG_LEVEL_KEY: String(self.logLevel),
                ProviderConfig.LOG_TLSUV_KEY: Bool(self.logTlsuv),
                ProviderConfig.DNS_KEY: self.dnsAddresses.joined(separator: ","),
                ProviderConfig.FALLBACK_DNS_ENABLED_KEY: self.fallbackDnsEnabled,
                ProviderConfig.FALLBACK_DNS_KEY: self.fallbackDns,
                ProviderConfig.LOW_POWER_MODE_KEY: self.lowPowerMode,
                ProviderConfig.INTERCEPT_MATCHED_DNS_KEY: self.interceptMatchedDns,
                ProviderConfig.INTERCEPT_ONLY_KEY: self.interceptOnly,
                ProviderConfig.LOG_ROTATE_DAILY_KEY: self.logRotateDaily,
                ProviderConfig.LOG_ROTATE_COUNT_KEY: String(self.logRotateCount),
                ProviderConfig.LOG_ROTATE_SIZEMB_KEY: String(self.logRotateSizeMB),
                ProviderConfig.PROXY_MODE_KEY: self.proxyMode,
                ProviderConfig.PROXY_HOST_KEY: self.proxyHost,
                ProviderConfig.PROXY_PORT_KEY: self.proxyPort]
    }
    
    private func isValidIpAddress(_ obj:Any?) -> Bool {
        guard let str = obj as? String else { return false }
        return IPUtils.isValidIpV4Address(str)
    }
    
    // This app stores numeric values as strings, but configs written elsewhere (e.g., plists
    // or configuration profiles) may use native number and boolean types. Accept either.
    
    static func isBoolean(_ num:NSNumber) -> Bool {
        return CFGetTypeID(num) == CFBooleanGetTypeID()
    }
    
    static func stringValue(_ obj:Any?) -> String? {
        if let str = obj as? String { return str }
        if let num = obj as? NSNumber, !isBoolean(num) { return num.stringValue }
        return nil
    }
    
    static func intValue(_ obj:Any?) -> Int? {
        guard let str = stringValue(obj) else { return nil }
        return Int(str)
    }
    
    // Same conventions as CFPreferencesGetAppBooleanValue: nonzero numbers are true,
    // and "true"/"yes" or "false"/"no" strings are accepted in any case.
    static func boolValue(_ obj:Any?) -> Bool? {
        if let num = obj as? NSNumber { return num.boolValue }
        guard let str = obj as? String else { return nil }
        switch str.lowercased() {
        case "true", "yes", "1": return true
        case "false", "no", "0": return false
        default: return nil
        }
    }
    
    /// Whether the configuration hosts nothing. Off unless set, and on when set to something that isn't a boolean, so
    /// a mistake in a profile doesn't let the device host
    static func interceptOnly(_ conf:ProviderConfigDict?) -> Bool {
        guard let value = conf?[INTERCEPT_ONLY_KEY] else { return false }
        return boolValue(value) ?? true
    }

    /// The intercept-only mode a running tunnel's configuration sets. Without a provider configuration to read,
    /// `fallback`, and nil without one: the tunnel keeps its mode then, rather than read the gap as off and host
    static func interceptOnly(of proto:NEVPNProtocol?, fallback:Bool? = nil) -> Bool? {
        guard let conf = (proto as? NETunnelProviderProtocol)?.providerConfiguration else { return fallback }
        return interceptOnly(conf)
    }

    // A locked config (e.g., one installed by a configuration profile) is never modified by the app
    static func isLocked(_ conf:ProviderConfigDict?) -> Bool {
        return boolValue(conf?[LOCKED_KEY]) ?? false
    }

    // The networks identities may belong to (`allowedCAs`: a list, or one comma-separated string like `dns`). nil means
    // no restriction. Only a locked config counts, since an unlocked one can be edited or replaced by the app's own.
    // A value without valid fingerprints allows nothing, so a mistake doesn't lift the restriction.
    static func caBundlePolicy(_ conf:ProviderConfigDict?) -> CABundlePolicy? {
        guard isLocked(conf), let value = conf?[ALLOWED_CAS_KEY] else { return nil }
        if let list = value as? [Any] {
            return CABundlePolicy(list.map { stringValue($0) ?? "" })
        }
        return CABundlePolicy(stringValue(value)?.components(separatedBy: ",") ?? [])
    }

    // Settings a screen shows on top of the saved ones, so settings it doesn't show are kept. If the saved
    // settings don't validate, only the shown ones are used, since the screen can't fix the others.
    static func merge(_ shown:ProviderConfigDict, onto saved:ProviderConfigDict?) -> ProviderConfigDict {
        let merged = (saved ?? [:]).merging(shown) { _, new in new }
        if let error = ProviderConfig().validateDictionaty(merged), ProviderConfig().validateDictionaty(shown) == nil {
            zLog.warn("Resetting saved settings that aren't shown: \(error.localizedDescription)")
            return shown
        }
        return merged
    }

    func validateDictionaty(_ conf:ProviderConfigDict) -> ProviderConfigError? {
        if !isValidIpAddress(conf[ProviderConfig.IP_KEY]) {
            return ProviderConfigError.invalidIpAddress
        }
        if !isValidIpAddress(conf[ProviderConfig.SUBNET_KEY]) {
            return ProviderConfigError.invalidSubnetMask
        }
        if let dns = conf[ProviderConfig.DNS_KEY] as? String {
            let dnsArray = dns.components(separatedBy: ",")
            if dnsArray.count == 0 || dnsArray.contains(where: { !isValidIpAddress($0) }) {
                return ProviderConfigError.invalidDnsAddresses
            }
        } else {
            return ProviderConfigError.invalidDnsAddresses
        }
        
        let fallbackEnabled = ProviderConfig.boolValue(conf[ProviderConfig.FALLBACK_DNS_ENABLED_KEY]) ?? false
        if fallbackEnabled && !isValidIpAddress(conf[ProviderConfig.FALLBACK_DNS_KEY]) {
            return ProviderConfigError.invalidFallbackDns
        }
        guard ProviderConfig.intValue(conf[ProviderConfig.MTU_KEY]) != nil else {
            return ProviderConfigError.invalidMtu
        }
        
        if let lrCount = ProviderConfig.stringValue(conf[ProviderConfig.LOG_ROTATE_COUNT_KEY]) {
            guard let _ = Int(lrCount) else {
                return ProviderConfigError.invalidLogRotateCount
            }
        }
        
        if let lrSize = ProviderConfig.stringValue(conf[ProviderConfig.LOG_ROTATE_SIZEMB_KEY]) {
            guard let _ = Int(lrSize) else {
                return ProviderConfigError.invalidLogRotateSizeMB
            }
        }

        if let mode = conf[ProviderConfig.PROXY_MODE_KEY] as? String, mode == "manual" {
            let host = (conf[ProviderConfig.PROXY_HOST_KEY] as? String ?? "").trimmingCharacters(in: .whitespaces)
            if host.isEmpty {
                return ProviderConfigError.invalidProxyHost
            }
            let portStr = (ProviderConfig.stringValue(conf[ProviderConfig.PROXY_PORT_KEY]) ?? "").trimmingCharacters(in: .whitespaces)
            guard !portStr.isEmpty, let portInt = Int(portStr), portInt > 0, portInt <= 65535 else {
                return ProviderConfigError.invalidProxyPort
            }
        }
        return nil
    }
    
    func parseDictionary(_ conf:ProviderConfigDict) -> ProviderConfigError? {
        if let error = validateDictionaty(conf) { return error }
        if let ipAddress = conf[ProviderConfig.IP_KEY] as? String {
            self.ipAddress = ipAddress.trimmingCharacters(in: .whitespaces)
        }
        if let subnetMask = conf[ProviderConfig.SUBNET_KEY] as? String {
            self.subnetMask = subnetMask.trimmingCharacters(in: .whitespaces)
        }
        if let mtuInt = ProviderConfig.intValue(conf[ProviderConfig.MTU_KEY]) {
            self.mtu = mtuInt
        }
        if let dnsAddresses = conf[ProviderConfig.DNS_KEY] as? String {
            self.dnsAddresses = dnsAddresses.trimmingCharacters(in: .whitespaces).components(separatedBy: ",")
        }
        if let fallbackDns = conf[ProviderConfig.FALLBACK_DNS_KEY] as? String {
            self.fallbackDns = fallbackDns.trimmingCharacters(in: .whitespaces)
        }
        self.fallbackDnsEnabled = ProviderConfig.boolValue(conf[ProviderConfig.FALLBACK_DNS_ENABLED_KEY]) ?? false
        self.interceptMatchedDns = ProviderConfig.boolValue(conf[ProviderConfig.INTERCEPT_MATCHED_DNS_KEY]) ?? true
        self.interceptOnly = ProviderConfig.interceptOnly(conf)
        
        // only update lowPowerMode if present in the stored config, otherwise leave it as the default value
        // (which differs per operating system)
        if let lowPowerMode = ProviderConfig.boolValue(conf[ProviderConfig.LOW_POWER_MODE_KEY]) {
            self.lowPowerMode = lowPowerMode
        }
        self.logLevel = ProviderConfig.intValue(conf[ProviderConfig.LOG_LEVEL_KEY]) ?? 3
        self.logTlsuv = ProviderConfig.boolValue(conf[ProviderConfig.LOG_TLSUV_KEY]) ?? false
        
        if let logRotateDaily = ProviderConfig.boolValue(conf[ProviderConfig.LOG_ROTATE_DAILY_KEY]) {
            self.logRotateDaily = logRotateDaily
        }
        if let lrCountInt = ProviderConfig.intValue(conf[ProviderConfig.LOG_ROTATE_COUNT_KEY]) {
            self.logRotateCount = lrCountInt
        }
        if let lrSizeInt = ProviderConfig.intValue(conf[ProviderConfig.LOG_ROTATE_SIZEMB_KEY]) {
            self.logRotateSizeMB = lrSizeInt
        }
        if let proxyMode = conf[ProviderConfig.PROXY_MODE_KEY] as? String {
            self.proxyMode = proxyMode
        }
        if let proxyHost = conf[ProviderConfig.PROXY_HOST_KEY] as? String {
            self.proxyHost = proxyHost.trimmingCharacters(in: .whitespaces)
        }
        if let proxyPort = ProviderConfig.stringValue(conf[ProviderConfig.PROXY_PORT_KEY]) {
            self.proxyPort = proxyPort.trimmingCharacters(in: .whitespaces)
        }
        return nil
    }
    
    override var debugDescription: String {
        return "ProviderConfig \(self)\n" +
            "ipAddress: \(self.ipAddress)\n" +
            "subnetMask: \(self.subnetMask)\n" +
            "mtu: \(self.mtu)\n" +
            "dns: \(self.dnsAddresses.joined(separator:","))\n" +
            "fallbackDnsEnabled: \(self.fallbackDnsEnabled)\n" +
            "fallbackDns: \(self.fallbackDns)\n" +
            "interceptMatchedDns: \(self.interceptMatchedDns)\n" +
            "interceptOnly: \(self.interceptOnly)\n" +
            "lowPowerMode: \(self.lowPowerMode)\n" +
            "logLevel: \(self.logLevel)\n" +
            "logTlsuv: \(self.logTlsuv)\n" +
            "logRotateDaily: \(self.logRotateDaily)\n" +
            "logRotateCount: \(self.logRotateCount)\n" +
            "logRotateSizeMB: \(self.logRotateSizeMB)\n" +
            "proxyMode: \(self.proxyMode)\n" +
            "proxyHost: \(self.proxyHost)\n" +
            "proxyPort: \(self.proxyPort)"
    }
}

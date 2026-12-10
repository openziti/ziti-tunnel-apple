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
import CZiti

class Version {
    static var appVersion:String {
        return Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown version"
    }
    
    static var appBuild:String? {
        if let appBuild = Bundle.main.infoDictionary?["CFBundleVersion"] as? String {
            return "(\(appBuild))"
        }
        return nil
    }
    
    static var osVersion:String {
        return ProcessInfo.processInfo.operatingSystemVersionString
    }
    
    static var str:String {
        var appVersion = Version.appVersion
        if let appBuild  = Version.appBuild {
            appVersion += " \(appBuild)"
        }
        return appVersion
    }
    
    static var appName:String {
        return Bundle.main.infoDictionary?[kCFBundleNameKey as String] as? String ?? "Ziti"
    }
    
    /// http(s) URL from an Info.plist key, or nil (logged) if it's missing or a placeholder like "http://..."
    static func infoUrl(_ key:String) -> URL? {
        guard let str = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              let url = URL(string: str),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, host.contains("."), host.contains(where: { $0.isLetter || $0.isNumber }) else {
            zLog.error("Invalid \(key)")
            return nil
        }
        return url
    }
    
    typealias Item = (name:String, version:String)
    
    /// Versions of the OpenZiti libraries the app is built with
    static var zitiItems:[Item] {
        let v = Ziti.versions
        var cSdk = trimV(v.cSdk.version)
        let rev = shortRevision(v.cSdk.revision)
        if !cSdk.isEmpty && !rev.isEmpty {
            cSdk += " (\(rev))"
        }
        return [
            ("ziti-sdk-swift", trimV(v.swiftSdk)),
            ("ziti-sdk-c", cSdk),
            ("ziti-tunnel-sdk-c", trimV(v.tunnelSdk)),
            ("tlsuv", trimV(v.tlsuv))
        ].map { ($0.0, $0.1.isEmpty ? "Unknown" : $0.1) }
    }
    
    /// TLS library and FIPS mode used by the OpenZiti libraries
    static var cryptoItems:[Item] {
        let v = Ziti.versions
        return [
            ("TLS Library", v.tlsLibrary.isEmpty ? "Unknown" : v.tlsLibrary),
            ("FIPS Mode", v.fips.description)
        ]
    }
    
    /// Everything shown in the About dialogs, grouped for display
    static var sections:[(title:String, items:[Item])] {
        return [
            ("Versions", [(appName, Version.str)] + zitiItems),
            ("Crypto", cryptoItems)
        ]
    }
    
    /// All About dialog items, one "name: version" per line, for the clipboard and logs
    static var detailsText:String {
        return sections.flatMap { $0.items }.map { "\($0.name): \($0.version)" }.joined(separator: "\n")
    }
    
    /// "v1.2.3" -> "1.2.3"
    private static func trimV(_ s:String) -> String {
        if s.hasPrefix("v"), let next = s.dropFirst().first, next.isNumber {
            return String(s.dropFirst())
        }
        return s
    }
    
    /// git-describe style "gabc1234" -> "abc1234"
    private static func shortRevision(_ rev:String) -> String {
        var r = Substring(rev)
        if r.count > 1, r.hasPrefix("g"), r.dropFirst().allSatisfy({ $0.isHexDigit }) {
            r = r.dropFirst()
        }
        return String(r.prefix(10))
    }
    
    static var verboseStr:String {
        return "\(Bundle.main.bundleIdentifier ?? "Ziti") Version: \(Version.str), OS: \(osVersion)"
    }
}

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

import UIKit
import SafariServices

class AboutViewController: UITableViewController {
    
    static var privacyUrl:String {
        guard let str = Bundle.main.object(forInfoDictionaryKey: "PRIVACY_POLICY_URL") else {
            zLog.error("Invalid PRIVACY_POLICY_URL")
            return ""
        }
        return "\(str)"
    }
    
    static var termsUrl:String {
        guard let str = Bundle.main.object(forInfoDictionaryKey: "TERMS_URL") else {
            zLog.error("Invalid TERMS_URL")
            return ""
        }
        return "\(str)"
    }

    private enum Section: Int, CaseIterable {
        case versions, links
    }
    
    private enum Link: Int, CaseIterable {
        case privacy, terms, notices
        
        var title:String {
            switch self {
            case .privacy: return "Privacy Policy"
            case .terms: return "Terms of Service"
            case .notices: return "Third Party Licenses"
            }
        }
    }
    
    private let versions = Version.components
    private static let VERSION_CELL = "VERSION_CELL"

    override func viewDidLoad() {
        super.viewDidLoad()
    }

    // MARK: - Table view data source

    override func numberOfSections(in tableView: UITableView) -> Int {
        return Section.allCases.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section) {
        case .versions: return versions.count
        case .links: return Link.allCases.count
        case nil: return 0
        }
    }
    
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        return Section(rawValue: section) == .versions ? "Versions" : nil
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if Section(rawValue: indexPath.section) == .versions {
            let cell = tableView.dequeueReusableCell(withIdentifier: AboutViewController.VERSION_CELL) ??
                UITableViewCell(style: .value1, reuseIdentifier: AboutViewController.VERSION_CELL)
            let v = versions[indexPath.row]
            cell.textLabel?.text = v.name
            cell.detailTextLabel?.text = v.version
            cell.selectionStyle = .none
            return cell
        }
        
        let cell = tableView.dequeueReusableCell(withIdentifier: "ABOUT_CELL", for: indexPath)
        cell.textLabel?.text = Link(rawValue: indexPath.row)?.title
        return cell
    }
    
    override func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        return Section(rawValue: indexPath.section) == .links
    }
    
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard Section(rawValue: indexPath.section) == .links else { return }
        switch Link(rawValue: indexPath.row) {
        case .privacy: showUrl(AboutViewController.privacyUrl)
        case .terms: showUrl(AboutViewController.termsUrl)
        case .notices:
            if let vc = UIStoryboard.init(name: "Main", bundle: Bundle.main).instantiateViewController(withIdentifier: "NOTICES_VC") as? NoticesViewController {
                navigationController?.pushViewController(vc, animated: true)
            }
        case nil: break
        }
    }
    
    private func showUrl(_ str:String) {
        guard let url = URL(string: str), url.scheme?.hasPrefix("http") ?? false else { return }
        present(SFSafariViewController(url: url), animated: true)
    }
    
    // MARK: - Copy versions
    
    override func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        guard Section(rawValue: indexPath.section) == .versions else { return nil }
        let versions = self.versions
        let v = versions[indexPath.row]
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            let copy = UIAction(title: "Copy", image: UIImage(systemName: "doc.on.doc")) { _ in
                UIPasteboard.general.string = "\(v.name) \(v.version)"
            }
            let copyAll = UIAction(title: "Copy All Versions", image: UIImage(systemName: "doc.on.doc.fill")) { _ in
                UIPasteboard.general.string = versions.map { "\($0.name) \($0.version)" }.joined(separator: "\n")
            }
            return UIMenu(children: [copy, copyAll])
        }
    }
}

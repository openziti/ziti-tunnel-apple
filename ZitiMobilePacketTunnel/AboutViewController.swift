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
    
    // info sections (versions, crypto) first, then the links
    private let infoSections = Version.sections
    private var linksSection:Int { return infoSections.count }
    private static let INFO_CELL = "INFO_CELL"

    override func viewDidLoad() {
        super.viewDidLoad()
    }
    
    private func infoItem(_ indexPath:IndexPath) -> Version.Item? {
        guard indexPath.section < infoSections.count else { return nil }
        return infoSections[indexPath.section].items[indexPath.row]
    }

    // MARK: - Table view data source

    override func numberOfSections(in tableView: UITableView) -> Int {
        return infoSections.count + 1
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return section < infoSections.count ? infoSections[section].items.count : Link.allCases.count
    }
    
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        return section < infoSections.count ? infoSections[section].title : nil
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if let item = infoItem(indexPath) {
            let cell = tableView.dequeueReusableCell(withIdentifier: AboutViewController.INFO_CELL) ??
                UITableViewCell(style: .default, reuseIdentifier: AboutViewController.INFO_CELL)
            // value cell stacks name and value vertically when they don't fit side by side
            var content = UIListContentConfiguration.valueCell()
            content.text = item.name
            content.secondaryText = item.version
            cell.contentConfiguration = content
            cell.selectionStyle = .none
            return cell
        }
        
        let cell = tableView.dequeueReusableCell(withIdentifier: "ABOUT_CELL", for: indexPath)
        cell.textLabel?.text = Link(rawValue: indexPath.row)?.title
        return cell
    }
    
    override func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        return indexPath.section == linksSection
    }
    
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard indexPath.section == linksSection else { return }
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
        guard let item = infoItem(indexPath) else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            let copy = UIAction(title: "Copy", image: UIImage(systemName: "doc.on.doc")) { _ in
                UIPasteboard.general.string = "\(item.name): \(item.version)"
            }
            let copyAll = UIAction(title: "Copy All", image: UIImage(systemName: "doc.on.doc.fill")) { _ in
                UIPasteboard.general.string = Version.detailsText
            }
            return UIMenu(children: [copy, copyAll])
        }
    }
}

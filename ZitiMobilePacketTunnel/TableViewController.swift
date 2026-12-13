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

import UIKit
import NetworkExtension
import SafariServices
import MessageUI
import UniformTypeIdentifiers

class StatusCell: UITableViewCell {
    @IBOutlet weak var connectStatus: UILabel!
    @IBOutlet weak var connectSwitch: UISwitch!
    weak var tvc:TableViewController?

    func tunnelStatusDidChange(_ status: NEVPNStatus) {
        switch status {
        case .connecting:
            connectStatus.text = "Connecting..."
            break
        case .connected:
            connectStatus.text = TunnelMgr.connectedDescription(interceptOnly: tvc?.tunnelMgr.interceptOnly ?? false)
            connectSwitch.isOn = true
            break
        case .disconnecting:
            connectStatus.text = "Disconnecting..."
            break
        case .disconnected:
            connectStatus.text = "Not Connected"
            connectSwitch.isOn = false
            break
        case .invalid:
            connectStatus.text = "Invalid"
            connectSwitch.isOn = false
            break
        case .reasserting:
            connectStatus.text = "Reasserting..."
            break
        @unknown default:
            connectStatus.text = "Unknown"
            connectSwitch.isOn = false
        }
    }
    
    @IBAction func connectSwitchChanged(_ sender: Any) {
        #if targetEnvironment(simulator)
        tvc?.tunnelMgr.status = connectSwitch.isOn ? .connected : .disconnected
        #else
        if connectSwitch.isOn {
            do {
                try tvc?.tunnelMgr.startTunnel()
            } catch {
                let alert = UIAlertController(
                    title:"Ziti Connect Error",
                    message: error.localizedDescription,
                    preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "Default action"), style: .default))
                tvc?.present(alert, animated: true, completion: nil)
                connectSwitch.isOn = false
            }
        } else {
            tvc?.tunnelMgr.stopTunnel()
        }
        #endif
    }
}

class TableViewController: UITableViewController, UIDocumentPickerDelegate, MFMailComposeViewControllerDelegate, ScannerDelegate {
    
    static var providerBundleIdentifier:String {
        guard let bid = Bundle.main.object(forInfoDictionaryKey: "IOS_EXT_IDENTIFIER") else {
            fputs("Invalid IOS_EXT_IDENTIFIER", stderr)
            return ""
        }
        return "\(bid)"
    }
    var tunnelMgr = TunnelMgr.shared
    var zids:[ZitiIdentity] {
        get { return tunnelMgr.zids }
        set { tunnelMgr.zids = newValue }
    }
    var zidStore:ZitiIdentityStore { return tunnelMgr.zidStore }
    weak var ivc:IdentityViewController?
    private weak var statusCell:StatusCell?
    var enrollingIds:[ZitiIdentity] = []
    private(set) var managedConfig:ManagedConfig?
    private var restrictionsShared = false
    let sc = ScannerViewController()
    private var hasShownWelcome = false
    private var gatheringFeedback = false

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !hasShownWelcome && zids.isEmpty {
            hasShownWelcome = true
            showGettingStarted()
        }
    }

    func showGettingStarted() {
        let gsvc = GettingStartedViewController()
        let nav = UINavigationController(rootViewController: gsvc)
        present(nav, animated: true)
    }

    private func tunnelStatusDidChange(_ status:NEVPNStatus) {
        statusCell?.tunnelStatusDidChange(status)
        tableView.reloadData()
        ivc?.tableView.reloadData()
        // its service type says when it isn't hosted, which a configuration change can switch
        ivc?.serviceVc?.tableView.reloadData()
    }

    func loadTunnelConfig(createIfMissing:Bool = true) {
        tunnelMgr.loadFromPreferences(TableViewController.providerBundleIdentifier, createIfMissing: createIfMissing) { tpm, error in
            DispatchQueue.main.async {
                self.tableView.reloadData()
            }
        }
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.isEditing = true
        tableView.allowsSelectionDuringEditing = true
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "GETTING_STARTED_CELL")
        
        sc.delegate = self

        // once: each change reloads the tables, which ask for the status cell again
        tunnelMgr.tsChangedCallbacks.append { [weak self] in self?.tunnelStatusDidChange($0) }

        // watch for new URLs
        NotificationCenter.default.addObserver(self, selector: #selector(self.onNewUrlNotification(_:)), name: NSNotification.Name(rawValue: "NewURL"), object: nil)

        // init the manager
        loadTunnelConfig()
        
        // pick up tunnel configs added or removed while we were in the background (e.g., by a profile)
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: OperationQueue.main) { [weak self] _ in
            self?.loadTunnelConfig(createIfMissing: false)
            self?.applyManagedConfig()
        }
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: OperationQueue.main) { [weak self] _ in
            self?.applyManagedConfig()
        }
        
        // Load previous identities
        let (loadedZids, err) = zidStore.loadAll()
        if err != nil || loadedZids == nil {
            zLog.warn(err?.errorDescription ?? "Error loading identities from store") // TODO: async alert dialog? just log it for now..
        }
        self.zids = loadedZids ?? []
        
        tableView.reloadData()
        applyManagedConfig()
        
        // listen for newOrChanged
        NotificationCenter.default.addObserver(forName: .onNewOrChangedId, object: nil, queue: OperationQueue.main) { [self] notification in
            guard let zid = notification.userInfo?["zid"] as? ZitiIdentity else {
                zLog.error("Unable to retrieve identity from event notification")
                return
            }
            
            DispatchQueue.main.async { [self] in
                let count = self.zids.count
                self.zids.updateIdentity(zid)
                
                // if user currently viewing this identity, make sure it's current
                if let currId = ivc?.zid?.id, currId == zid.id {
                    ivc?.zid = zid
                }
                
                if count != self.zids.count { // inserted at 0
                    DispatchQueue.main.async {
                        self.tableView.reloadData()
                        self.tableView.selectRow(at: IndexPath(row: 0, section: 1), animated: false, scrollPosition: .none)
                        self.performSegue(withIdentifier: "IDENTITY_SEGUE", sender: self)
                    }
                    self.tunnelMgr.restartTunnel()
                }
                
                self.tableView.reloadData()
                self.ivc?.tableView.reloadData()
                
//                if zid.needsRestart() {
//                    self.tunnelMgr.restartTunnel()
//                }
            }
        }
        
        // listen for removedId
        NotificationCenter.default.addObserver(forName: .onRemovedId, object: nil, queue: OperationQueue.main) { [self] notification in
            guard let id = notification.userInfo?["id"] as? String else {
                zLog.error("Unable to retrieve identity from event notification")
                return
            }
            
            DispatchQueue.main.async {
                // only a removal the app didn't make: its own removes and enrollment renames are already in the list
                guard self.zids.removeReported(id) != nil else { return }
                zLog.info("\(id) REMOVED")
                self.tableView.reloadData()
                self.ivc?.tableView.reloadData()
                self.tunnelMgr.restartTunnel()
            }
        }
        
        // Listen for appexNotifications
        NotificationCenter.default.addObserver(forName: .onAppexNotification, object: nil, queue: OperationQueue.main) { notification in
            guard let msg = notification.userInfo?["ipcMessage"] as? IpcMessage else {
                zLog.error("Unable to retrieve IPC message from event notification")
                return
            }
            
            // Process any specified action
            if msg.meta.msgType == .AppexNotificationAction, let msg = msg as? IpcAppexNotificationActionMessage {
                // Always select the zid (if specified)
                DispatchQueue.main.async {
                    let indx = self.zids.getZidIndx(msg.meta.zid)
                    if indx != -1 {
                        self.tableView.reloadData()
                        self.tableView.selectRow(at: IndexPath(row: indx, section: 1), animated: false, scrollPosition: .none)
                        self.performSegue(withIdentifier: "IDENTITY_SEGUE", sender: self)
                    }
                }
                
                // Process the action
                if let action = msg.action {
                    if action == UserNotifications.Action.MfaAuth.rawValue {
                        // put this on dispatch queue so it happens after the seque above (else ivc will be stale).
                        DispatchQueue.main.async {
                            self.ivc?.doMfaAuth()
                        }
                    } else if action == UserNotifications.Action.Restart.rawValue {
                        self.tunnelMgr.restartTunnel()
                    } else if action == UserNotifications.Action.MfaEnroll.rawValue {
                        // put this on dispatch queue so it happens after the segue above (else ivc will be stale).
                        DispatchQueue.main.async {
                            self.ivc?.doMfaEnroll()
                        }
                    }
                }
            }
        }
    }
    
    // MARK: - Table view data source
    
    override func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        if indexPath.section == 1 && indexPath.row == zids.count {
            return true
        }
        return false
    }
    
    override func tableView(_ tableView: UITableView, editingStyleForRowAt indexPath: IndexPath) -> UITableViewCell.EditingStyle {
        if indexPath.section == 1 && indexPath.row == zids.count {
            return .insert
        }
        return .none
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        return 3
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        var nRows = 1
        if section == 1 {
            nRows = zids.count + (managedConfig?.disableAddIdentity ?? false ? 0 : 1)
        } else if section == 2 {
            nRows = 5
        }
        return nRows
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        var cell:UITableViewCell?

        // Configure the cell...
        if indexPath.section == 0 {
            cell = tableView.dequeueReusableCell(withIdentifier: "STATUS_CELL", for: indexPath)
            if let statusCell = cell as? StatusCell {
                statusCell.tvc = self
                if self.statusCell !== statusCell {
                    // a new cell shows the current status rather than the storyboard's until the next change
                    self.statusCell = statusCell
                    statusCell.tunnelStatusDidChange(tunnelMgr.status)
                }
            }
        } else if indexPath.section == 1 {
            if indexPath.row == zids.count {
                cell = tableView.dequeueReusableCell(withIdentifier: "ADD_IDENTITY_CELL", for: indexPath)
                //let btn = UIButton(type: .contactAdd)
                //btn.isUserInteractionEnabled = false
                //cell?.accessoryView = btn // Lookes better with green insert button...
            } else {
                cell = tableView.dequeueReusableCell(withIdentifier: "IDENTITY_CELL", for: indexPath)
                let zid = zids[indexPath.row]
                cell?.tag = indexPath.row
                cell?.textLabel?.text = zid.name
                cell?.detailTextLabel?.text = zid.id
                
                let tunnelStatus = tunnelMgr.status
                var imageName:String = "StatusNone"
                
                if zid.isEnrolled == true, zid.isEnabled == true, let edgeStatus = zid.edgeStatus {
                    switch edgeStatus.status {
                    case .Available: imageName = (tunnelStatus == .connected) ?
                        "StatusAvailable" : "StatusPartiallyAvailable"
                    case .PartiallyAvailable: imageName = "StatusPartiallyAvailable"
                    case .Unavailable: imageName = "StatusUnavailable"
                    default: imageName = "StatusNone"
                    }
                }
                cell?.imageView?.image = UIImage(named: imageName)
            }
        } else {
            // get started, feedback, help, advanced, about
            if indexPath.row == 0 {
                cell = tableView.dequeueReusableCell(withIdentifier: "GETTING_STARTED_CELL", for: indexPath)
                cell?.textLabel?.text = "Get Started"
                cell?.accessoryType = .disclosureIndicator
            } else if indexPath.row == 1 {
                cell = tableView.dequeueReusableCell(withIdentifier: "FEEDBACK_CELL", for: indexPath)
            } else if indexPath.row == 2 {
                cell = tableView.dequeueReusableCell(withIdentifier: "HELP_CELL", for: indexPath)
            } else if indexPath.row == 3 {
                cell = tableView.dequeueReusableCell(withIdentifier: "ADVANCED_CELL", for: indexPath)
            } else {
                cell = tableView.dequeueReusableCell(withIdentifier: "ABOUT_CELL", for: indexPath)
            }
        }
        return cell! // Don't let this happen!
    }
    
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        if section == 0 {
            return "" // Ziti Connections"
        } else if section == 1 {
            return "Identities"
        }
        return nil
    }
    
    func deviceName() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let modelCode = withUnsafePointer(to: &systemInfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) {
                ptr in String.init(validatingUTF8: ptr)
                
            }
        }
        if modelCode != nil {
            return String(cString: modelCode!, encoding: .utf8) ?? ""
        } else {
            return ""
        }
    }
    
    func addViaJWTFile() {
        let supportedTypes: [UTType] = [UTType.data]
        let dp = UIDocumentPickerViewController(forOpeningContentTypes: supportedTypes, asCopy: true)
        
        dp.modalPresentationStyle = .formSheet
        dp.allowsMultipleSelection = false
        dp.delegate = self
        self.present(dp, animated: true, completion: nil)
    }
    
    func addViaQRCode() {
        present(sc, animated: true)
    }
    
    func addViaURL() {
        let sb = UIStoryboard.init(name: "Main", bundle: Bundle.main)
        if let vc = sb.instantiateViewController(withIdentifier: "ENROLL_URL_VC") as? EnrollURLViewController {
            vc.completionHandler = { [weak self] urlStr in
                if let urlStr = urlStr {
                    if let ctrlUrl = URL(string: urlStr) {
                        zLog.info("enroll url: \(EnrollmentLink.redacted(ctrlUrl))")
                        self!.onNewUrl(ctrlUrl)
                    } else {
                        // oh no!
                    }
                }
                vc.dismiss(animated: true)
            }
            self.present(vc, animated: true)
        }
    }
    
    func found(code: String?) {
        sc.dismiss(animated: true) {
            guard let code = code else { return }
            
            let secs = Int(NSDate().timeIntervalSince1970)
            let tempURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("QRScan\(secs).jwt")
            guard let data = code.data(using: .utf8) else {
                let alert = UIAlertController(
                    title:"Scan Error",
                    message: "Unable to decode scanned data",
                    preferredStyle: .alert)
                alert.addAction(UIAlertAction(
                    title: NSLocalizedString("Ok", comment: "Ok"),
                    style: .default,
                    handler: nil))
                DispatchQueue.main.async {
                    self.present(alert, animated: true, completion: nil)
                }
                return
            }
            
            do {
                try data.write(to: tempURL, options: .atomic)
                self.onNewUrl(tempURL)
            } catch {
                let alert = UIAlertController(
                    title:"Scan Error",
                    message: "Unable to store scanned data: \(error.localizedDescription)",
                    preferredStyle: .alert)
                alert.addAction(UIAlertAction(
                    title: NSLocalizedString("Ok", comment: "Ok"),
                    style: .default,
                    handler: nil))
                DispatchQueue.main.async {
                    self.present(alert, animated: true, completion: nil)
                }
            }
        }
    }
    
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        if indexPath.section == 1 && indexPath.row == zids.count {
            let alert = UIAlertController(
                title:"Select Enrollment Method",
                message: "Which enrollment method would you like to use?",
                preferredStyle: .alert)
            alert.addAction(UIAlertAction(
                title: NSLocalizedString("JWT File", comment: "JWT"),
                style: .default,
                handler: { _ in
                    self.addViaJWTFile()
            }))
            alert.addAction(UIAlertAction(
                title: NSLocalizedString("QR Code", comment: "QR"),
                style: .default,
                handler: { _ in
                    self.addViaQRCode()
            }))
            alert.addAction(UIAlertAction(
                title: NSLocalizedString("URL", comment: "URL"),
                style: .default,
                handler: { _ in
                    self.addViaURL()
            }))
            alert.addAction(UIAlertAction(
                title: NSLocalizedString("Cancel", comment: "Cancel"),
                style: .default,
                handler: { _ in
            }))
            DispatchQueue.main.async {
                self.present(alert, animated: true, completion: nil)
            }
        } else if indexPath.section == 2 && indexPath.row == 0 {
            tableView.deselectRow(at: indexPath, animated: true)
            showGettingStarted()
        } else if indexPath.section == 2 && indexPath.row == 1 {
            tableView.deselectRow(at: indexPath, animated: true)
            // quick 'n dirty support email composer.  TODO: Look into Instabug
            let supportEmail = Bundle.main.infoDictionary?["ZitiSupportEmail"] as? String ?? ""
            let supportSubj = Bundle.main.infoDictionary?["ZitiSupportSubject"] as? String ?? ""
            if MFMailComposeViewController.canSendMail() {
                // The snapshot can take several seconds, so show progress and ignore taps until it's ready
                guard !gatheringFeedback else { return }
                gatheringFeedback = true
                let spinner = UIActivityIndicatorView(style: .medium)
                spinner.startAnimating()
                tableView.cellForRow(at: indexPath)?.accessoryView = spinner
                StatusSummary.snapshot { snapshot in
                    self.gatheringFeedback = false
                    self.tableView.cellForRow(at: indexPath)?.accessoryView = nil
                    let mail = MFMailComposeViewController()
                    mail.mailComposeDelegate = self
                    mail.setSubject(supportSubj)
                    mail.setToRecipients([supportEmail])
                    mail.setMessageBody("\n\n\nVersion: \(Version.str)\nOS \(Version.osVersion)\nDevice: \(self.deviceName())", isHTML: false)
                    mail.addAttachmentData(Data(snapshot.utf8), mimeType: "text/plain", fileName: "snapshot.txt")
                    Logger.shared?.feedbackLogs().forEach { url in
                        if let data = try? Data(contentsOf: url) {
                            mail.addAttachmentData(data, mimeType: "text/plain", fileName: url.lastPathComponent)
                        }
                    }
                    self.present(mail, animated: true)
                }
            } else {
                zLog.warn("Mail view controller not available")
                let alert = UIAlertController(
                    title:"Mail view not available",
                    message: "Please email \(supportEmail) for assistance",
                    preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "Default action"), style: .default))
                self.present(alert, animated: true, completion: nil)
            }
        } else if indexPath.section == 2 && indexPath.row == 2 {
            let zitiHelpUrl = Bundle.main.infoDictionary?["ZitiHelpURL"] as? String ?? ""
            if let url = URL(string: zitiHelpUrl) {
                let vc = SFSafariViewController(url: url)
                present(vc, animated: true)
            }
        }
    }
    
    func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
        controller.dismiss(animated: true)
    }
    
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        zLog.debug("picker cancelled")
    }
    
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        onNewUrl(urls[0])
    }
    
    @objc func onNewUrlNotification(_ notification: NSNotification) {
        if let dict = notification.userInfo as NSDictionary?, let url = dict["url"] as? URL {
            onNewUrl(url, tempDir: dict["tempDir"] as? URL)
        }
    }

    /// Adds identities for the organization's networks, waiting for the user to enroll them, and applies its restrictions.
    /// Also called before each decision the restrictions affect, so none rests on a stale copy
    func applyManagedConfig() {
        let config = ManagedConfig.current()
        guard config != managedConfig || !restrictionsShared else { return }
        // also saved at launch, since the configuration can change while the app isn't running
        if let url = SharedRestrictions.url {
            SharedRestrictions.save(addIdentityDisabled: config?.disableAddIdentity ?? false, to: url)
            SharedRestrictions.save(managedControllers: config?.networks.map { $0.controller } ?? [], to: url)
        }
        restrictionsShared = true
        guard config != managedConfig else { return }
        managedConfig = config
        config?.problems.forEach { zLog.warn($0) }
        zLog.info("Managed configuration: \(config?.description ?? "none")")
        StatusSummary.reportChanged()
        
        if let config = config {
            _ = zids.insertManaged(config, zidStore)
        }
        tableView.reloadData()
        ivc?.tableView.reloadData()
    }
    
    /// `tempDir` holds a temporary copy of the file, removed once it's been read
    func onNewUrl(_ url:URL, tempDir:URL? = nil) {
        applyManagedConfig()
        if managedConfig?.disableAddIdentity ?? false {
            zLog.info("Not adding identity: turned off by managed configuration")
            if let tempDir = tempDir {
                try? FileManager.default.removeItem(at: tempDir)
            }
            let alert = UIAlertController(
                title:"Unable to add identity",
                message: SharedRestrictions.addDisabledMessage,
                preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "Default action"), style: .default))
            linkPresenter.present(alert, animated: true, completion: nil)
            return
        }
        if url.scheme?.lowercased() == EnrollmentLink.scheme {
            guard let link = EnrollmentLink(url) else {
                zLog.warn("Ignoring unsupported link: \(EnrollmentLink.redacted(url))")
                let alert = UIAlertController(
                    title:"Unable to add identity",
                    message: "Unsupported enrollment link",
                    preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "Default action"), style: .default))
                linkPresenter.present(alert, animated: true, completion: nil)
                return
            }
            onEnrollmentLink(link)
            return
        }
        let config = managedConfig
        DispatchQueue(label: "JwtLoader").async {
            defer {
                if let tempDir = tempDir {
                    try? FileManager.default.removeItem(at: tempDir)
                }
            }
            do {
                // a managed network goes to the identity the configuration added for it
                let managed = try config.flatMap { config in
                    try url.isFileURL ? self.zids.managedIdentity(forJWT: url, config, self.zidStore)
                                      : self.zids.managedIdentity(at: url, config, self.zidStore)
                }
                if managed == nil {
                    if url.isFileURL {
                        try self.zids.insertFromJWT(url, self.zidStore, at: 0)
                    } else {
                        try self.zids.insertFromURL(url, self.zidStore, at: 0)
                    }
                }
                DispatchQueue.main.async {
                    self.tableView.reloadData()
                    let row = managed.flatMap { zid in self.zids.firstIndex { $0 === zid } } ?? 0
                    self.tableView.selectRow(at: IndexPath(row: row, section: 1), animated: false, scrollPosition: .none)
                    self.performSegue(withIdentifier: "IDENTITY_SEGUE", sender: self)
                }
            } catch {
                DispatchQueue.main.async {
                    let alert = UIAlertController(
                        title:"Unable to add identity",
                        message: error.localizedDescription,
                        preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "Default action"), style: .default))
                    self.present(alert, animated: true, completion: nil)
                    zLog.error("Unable to add identity: \(error.localizedDescription)")
                }
            }
        }
    }
    
    func onEnrollmentLink(_ link:EnrollmentLink) {
        // the link closes whatever screen is showing, which could be part of that enrollment
        if let zid = enrollingIds.first {
            let alert = UIAlertController(
                title:"Unable to add identity",
                message: "\(zid.name) is still enrolling. Open the link again when it finishes.",
                preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "Default action"), style: .default))
            linkPresenter.present(alert, animated: true)
            return
        }
        // a managed network goes to the identity the configuration added for it
        let managed:ZitiIdentity?
        do {
            managed = try managedConfig.flatMap { try zids.managedIdentity(at: link.controller, $0, zidStore) }
        } catch {
            let alert = UIAlertController(
                title:"Unable to add identity",
                message: error.localizedDescription,
                preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "Default action"), style: .default))
            linkPresenter.present(alert, animated: true)
            return
        }
        // it may have just been added back, before the user confirms
        if managed != nil {
            tableView.reloadData()
        }
        if let zid = managed, zid.isEnrolled {
            // already set up, so showing it is all the link can do
            navigationController?.dismiss(animated: false)
            navigationController?.popToRootViewController(animated: false)
            showLinkedIdentity(zid)
            return
        }
        let alert = UIAlertController(
            title: "Enroll Identity",
            message: "Enroll with the network at \(link.controllerName)?",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Enroll", style: .default) { _ in
            // start from the identity list, whatever was showing when the link arrived
            self.navigationController?.dismiss(animated: false)
            self.navigationController?.popToRootViewController(animated: false)
            if let zid = managed {
                self.showLinkedIdentity(zid)
                // the configuration's settings, as from the Enroll button, not the link's
                self.enrollWhenShowing(nil)
                return
            }
            do {
                try self.zids.insertFromLink(link, self.zidStore, at: 0)
            } catch {
                let alert = UIAlertController(
                    title:"Unable to add identity",
                    message: error.localizedDescription,
                    preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "Default action"), style: .default))
                self.present(alert, animated: true, completion: nil)
                zLog.error("Unable to add identity: \(error.localizedDescription)")
                return
            }
            self.showLinkedIdentity(self.zids[0])
            self.enrollWhenShowing(link.hint)
        })
        linkPresenter.present(alert, animated: true)
    }

    /// Opens an identity from the list
    private func showLinkedIdentity(_ zid:ZitiIdentity) {
        tableView.reloadData()
        let row = zids.firstIndex { $0 === zid } ?? 0
        tableView.selectRow(at: IndexPath(row: row, section: 1), animated: false, scrollPosition: .none)
        performSegue(withIdentifier: "IDENTITY_SEGUE", sender: self)
    }

    /// Enrolls once the identity screen is showing, so it can present the enrollment sheets. A nil hint uses the
    /// managed configuration's
    private func enrollWhenShowing(_ hint:Enrollment.Hint?) {
        let ivc = self.ivc
        if let tc = navigationController?.transitionCoordinator {
            tc.animate(alongsideTransition: nil) { _ in ivc?.onEnroll(hint) }
        } else {
            ivc?.onEnroll(hint)
        }
    }
    
    /// Links can arrive while another screen or dialog is showing
    private var linkPresenter:UIViewController {
        var vc:UIViewController = navigationController ?? self
        while let presented = vc.presentedViewController, !presented.isBeingDismissed {
            vc = presented
        }
        return vc
    }

    override func prepare(for segue: UIStoryboardSegue, sender: Any?) {
        if let avc = segue.destination as? AdvancedViewController {
            avc.tvc = self
        } else if let ivc = segue.destination as? IdentityViewController {
            self.ivc = ivc
            ivc.tvc = self
            if let ip = tableView.indexPathForSelectedRow {
                let cell = tableView.cellForRow(at: ip)
                ivc.zid = zids[cell?.tag ?? 0]
            }
        }
    }
    
    @IBAction func unwindFromIdentity(_ sender:UIStoryboardSegue) {
        ivc = nil
    }
}

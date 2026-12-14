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

import Cocoa
import NetworkExtension
import CZiti
import UniformTypeIdentifiers
import CoreImage
import CoreImage.CIFilterBuiltins

class ViewController: NSViewController, NSTextFieldDelegate {
    @IBOutlet weak var connectButton: NSButton!
    @IBOutlet weak var connectStatus: NSTextField!
    @IBOutlet weak var tableView: NSTableView!
    @IBOutlet weak var box: NSBox!
    @IBOutlet weak var buttonsView: NSView!
    @IBOutlet weak var idEnabledBtn: NSButton!
    @IBOutlet weak var idLabel: NSTextField!
    @IBOutlet weak var idNameLabel: NSTextField!
    @IBOutlet weak var idNetworkLabel: NSTextField!
    @IBOutlet weak var idControllerStatusLabel: NSTextFieldCell!
    @IBOutlet weak var idEnrollStatusLabel: NSTextField!
    @IBOutlet weak var idExpiresAtLabel: NSTextField!
    @IBOutlet weak var idEnrollBtn: NSButton!
    @IBOutlet weak var idSpinner: NSProgressIndicator!
    @IBOutlet weak var mfaControls: NSStackView!
    @IBOutlet weak var mfaLockImageView: NSImageView!
    @IBOutlet weak var mfaSwitch: NSSwitch!
    @IBOutlet weak var mfaAuthNowBtn: NSButton!
    @IBOutlet weak var mfaCodesBtn: NSButton!
    @IBOutlet weak var mfaNewCodesBtn: NSButton!
    @IBOutlet weak var extAuthNowBtn: NSButton!
    @IBOutlet weak var addIdentityBtn: NSButton!
    @IBOutlet weak var removeIdentityBtn: NSButton!
    
    static var providerBundleIdentifier:String {
        guard let bid = Bundle.main.object(forInfoDictionaryKey: "MAC_EXT_IDENTIFIER") else {
            fputs("Invalid MAC_EXT_IDENTIFIER", stderr)
            return ""
        }
        return "\(bid)"
    }
    
    weak var servicesViewController:ServicesViewController? = nil
    var tunnelMgr = TunnelMgr.shared
    var zids:[ZitiIdentity] {
        get { return tunnelMgr.zids }
        set { tunnelMgr.zids = newValue }
    }
    var zidStore:ZitiIdentityStore { return tunnelMgr.zidStore }
    var enrollingIds:[ZitiIdentity] = []
    var enableStatePendingIds:[ZitiIdentity] = []
    private var hasShownWelcome = false
    private(set) var managedConfig:ManagedConfig?
    
    let notificationsPanel = NotificationsPanel()
    
    func tunnelStatusDidChange(_ status:NEVPNStatus) {
        connectButton.isEnabled = true
        switch status {
        case .connecting:
            connectStatus.stringValue = "Connecting..."
            connectButton.title = "Turn Ziti Off"
            break
        case .connected:
            connectStatus.stringValue = TunnelMgr.connectedDescription(interceptOnly: tunnelMgr.interceptOnly)
            connectButton.title = "Turn Ziti Off"
            break
        case .disconnecting:
            connectStatus.stringValue = "Disconnecting..."
            break
        case .disconnected:
            connectStatus.stringValue = "Not Connected"
            connectButton.title = "Turn Ziti On"
            break
        case .invalid:
            connectStatus.stringValue = "Invalid"
            connectButton.title = "Turn Ziti On"
            break
        case .reasserting:
            connectStatus.stringValue = "Reasserting..."
            connectButton.isEnabled = false
            break
        @unknown default:
            zLog.warn("Unknown tunnel status")
            break
        }
        
        if let indx = self.representedObject as? Int, self.zids.count > 0 {
            // set mfaPending if disconnecting or re-connecting.  purely cosmetic for UI as appex will reset correctly when it starts
            for zid in zids {
                if zid.isMfaEnabled && status == .disconnecting || status == .disconnected {
                    zid.mfaPending = true
                }
            }
            self.updateServiceUI(zId: self.zids[indx])
        } else {
            self.tableView.reloadData()
        }
    }
    
    override func viewDidAppear() {
        super.viewDidAppear()
        
        buttonsView.wantsLayer = true
        if let layer = buttonsView.layer {
            layer.borderWidth = 1.0

            if UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" {
                layer.borderColor = CGColor(gray: 0.25, alpha: 1.0)
            } else {
                layer.borderColor = CGColor(gray: 0.75, alpha: 1.0)
            }
        }

        if !hasShownWelcome && zids.isEmpty {
            hasShownWelcome = true
            presentAsSheet(GettingStartedViewController())
        }
    }
    
    private func dateToString(_ date:Date) -> String {
        guard date != Date(timeIntervalSince1970: 0) else { return "unknown" }
        return DateFormatter.localizedString(
            from: date,
            dateStyle: .long, timeStyle: .long)
    }
    
    func updateServiceUI(zId:ZitiIdentity?=nil) {
        updateIdentityButtons()
                        
        if let zId = zId {
            let cs = zId.edgeStatus ?? ZitiIdentity.EdgeStatus(0, status:.None)
            var csStr = ""
            if zId.isEnrolled == false {
                csStr = "None"
            } else if cs.status == .PartiallyAvailable {
                csStr = "Partially Available"
            } else {
                csStr = cs.status.rawValue
            }
            csStr += " (as of \(DateFormatter().timeSince(cs.lastContactAt)))"
            
            box.alphaValue = 1.0
            
            if tunnelMgr.status != .connected { enableStatePendingIds = [] }
            let blocked = tunnelMgr.isBlocked(zId)
            if enableStatePendingIds.contains(where: { $0.id == zId.id }) {
                idEnabledBtn.isEnabled = false
            } else {
                idEnabledBtn.isEnabled = zId.isEnrolled && !blocked
            }
            idEnabledBtn.toolTip = blocked ? CABundlePolicy.notAllowedMessage : nil
            idEnabledBtn.state = zId.isEnabled ? .on : .off
            mfaSwitch.isEnabled = zId.isEnabled && (tunnelMgr.status == .connected || tunnelMgr.status == .connecting)
            mfaSwitch.state = zId.isMfaEnabled ? .on : .off
            mfaAuthNowBtn.isHidden = !(zId.isEnabled && zId.isMfaEnabled && (tunnelMgr.status == .connecting || tunnelMgr.status == .connected))
            mfaCodesBtn.isHidden = mfaAuthNowBtn.isHidden || zId.isMfaPending
            mfaNewCodesBtn.isHidden = mfaAuthNowBtn.isHidden || zId.isMfaPending
            extAuthNowBtn.isHidden = !(zId.isEnabled && zId.isExtAuthEnabled && (tunnelMgr.status == .connecting || tunnelMgr.status == .connected))
            extAuthNowBtn.image?.accessibilityDescription = "Extended Authentication: N/A"
            
            if !extAuthNowBtn.isHidden {
                let badgeColor: NSColor = !zId.isExtAuthPending ? .systemGreen : .systemOrange
                let desc = zId.isExtAuthPending ? "Authentication Required" : "Authenticated"
                if #available(macOS 12.0, *) {
                    let config = NSImage.SymbolConfiguration(paletteColors: [.labelColor, badgeColor])
                    let img = NSImage(systemSymbolName: "person.badge.key", accessibilityDescription: desc)
                    extAuthNowBtn.image = img?.withSymbolConfiguration(config)
                } else {
                    extAuthNowBtn.contentTintColor = badgeColor
                    extAuthNowBtn.image = NSImage(systemSymbolName: "person.badge.key", accessibilityDescription: desc)
                }
            }
            
            mfaLockImageView.image = NSImage(systemSymbolName: "lock.slash", accessibilityDescription: "MFA: N/A")
            mfaLockImageView.contentTintColor = nil
            let mfaPostureChecksFailing = zId.failingPostureChecks().filter({ $0 == "MFA"}).first != nil
            if !mfaAuthNowBtn.isHidden {
                if zId.isMfaPending {
                    // lock.open is confusing.  Just go with colors...
                    mfaLockImageView.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "MFA: Pending")
                    mfaLockImageView.contentTintColor = .systemRed
                } else {
                    if !mfaPostureChecksFailing {
                        //mfaLockImageView.contentTintColor = .init(red: 0.16, green: 0.78, blue: 0.50, alpha: 1.0)
                        mfaLockImageView.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "MFA: Session Authenticated")
                        mfaLockImageView.contentTintColor = .systemGreen
                    } else {
                        mfaLockImageView.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "MFA: Session Authenticated, Posture Checks Failing")
                        mfaLockImageView.contentTintColor = .systemYellow
                        if let img = mfaLockImageView.image {
                            img.accessibilityDescription = img.accessibilityDescription ?? "" + ", MFA Posture Checks Failing"
                        }
                    }
                }
            } else if mfaPostureChecksFailing {
                mfaLockImageView.contentTintColor = .systemYellow
                mfaLockImageView.image?.accessibilityDescription = "MFA Posture Checks Failing"
            }
            mfaLockImageView.toolTip = mfaLockImageView.image?.accessibilityDescription
            
            idLabel.stringValue = zId.id
            idNameLabel.stringValue = zId.name
            idNetworkLabel.stringValue = zId.networkDisplay
            idControllerStatusLabel.stringValue = zId.controllerVersion ?? "" //csStr
            let enrollStatusStr = blocked ? CABundlePolicy.blockedStatus : zId.enrollmentStatusDisplay
            idEnrollStatusLabel.stringValue = enrollStatusStr
            if let expDate = zId.expDate {
                idExpiresAtLabel.stringValue = "(expiration: \(dateToString(expDate))"
                idExpiresAtLabel.isHidden = zId.enrollmentStatus == .Enrolled
            } else {
                idExpiresAtLabel.isHidden = true
            }
            idEnrollBtn.isHidden = zId.enrollmentStatus == .Pending ? false : true
            
            if enrollingIds.contains(zId) {
                idSpinner.startAnimation(nil)
                idSpinner.isHidden = false
                idEnrollStatusLabel.stringValue = "Enrolling"
                idEnrollBtn.isEnabled = false
            } else {
                idSpinner.stopAnimation(nil)
                idSpinner.isHidden = true
                idEnrollStatusLabel.stringValue = enrollStatusStr
                idEnrollBtn.isEnabled = zId.enrollmentStatus == .Pending
            }
        } else {
            box.alphaValue = 0.25
            idEnabledBtn.isEnabled = false
            idEnabledBtn.state = .off
            mfaSwitch.isEnabled = false
            mfaSwitch.state = .off
            mfaAuthNowBtn.isEnabled = false
            mfaCodesBtn.isEnabled = false
            mfaNewCodesBtn.isEnabled = false
            extAuthNowBtn.isEnabled = false
            idLabel.stringValue = "-"
            idNameLabel.stringValue = "-"
            idNetworkLabel.stringValue = "-"
            idControllerStatusLabel.stringValue = "-"
            idEnrollStatusLabel.stringValue = "-"
            idExpiresAtLabel.isHidden = true
            idEnrollBtn.isHidden = true
            idSpinner.isHidden = true
        }
        
        self.tableView.reloadData()
        if let indx = representedObject as? Int {
            tableView.selectRowIndexes([indx], byExtendingSelection: false)
        }
        
        if let svc = servicesViewController {
            svc.zid = zId
            svc.tunnelMgr = tunnelMgr
        }
    }
   
    func loadTunnelConfig(createIfMissing:Bool = true) {
        tunnelMgr.loadFromPreferences(ViewController.providerBundleIdentifier, createIfMissing: createIfMissing) {_,_ in 
            DispatchQueue.main.async {
                if let indx = self.representedObject as? Int, self.zids.count > 0 {
                    self.updateServiceUI(zId: self.zids[indx])
                }
            }
        }
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        view.addSubview(notificationsPanel)
        
        tableView.delegate = self
        tableView.dataSource = self

        box.boxType = .custom
        box.fillColor = .underPageBackgroundColor
        box.isTransparent = false
        
        // init the manager
        tunnelMgr.tsChangedCallbacks.append(self.tunnelStatusDidChange)
        loadTunnelConfig()
        
        // pick up tunnel configs added or removed while we were in the background (e.g., by a profile)
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: OperationQueue.main) { [weak self] _ in
            self?.loadTunnelConfig(createIfMissing: false)
            self?.applyManagedConfig()
        }
        
        // Load previous identities
        let (loadedZids, err) = zidStore.loadAll()
        if err != nil || loadedZids == nil {
            zLog.warn(err?.errorDescription ?? "Error loading identities from store") // TODO: async alert dialog? just log it for now..
        }
        self.zids = loadedZids ?? []
        
        tableView.reloadData()
        representedObject = 0
        tableView.selectRowIndexes([0], byExtendingSelection: false)
        
        applyManagedConfig()
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: OperationQueue.main) { [weak self] _ in
            self?.applyManagedConfig()
        }
        
        // listen for newOrChanged
        NotificationCenter.default.addObserver(forName: .onNewOrChangedId, object: nil, queue: OperationQueue.main) { [self] notification in
            guard let zid = notification.userInfo?["zid"] as? ZitiIdentity else {
                zLog.error("Unable to retrieve identity from event notification")
                return
            }
            
            DispatchQueue.main.async {
                self.zids.updateIdentity(zid)
                self.enableStatePendingIds.removeAll { $0.id == zid.id }
                if let indx = self.representedObject as? Int {
                    self.updateServiceUI(zId: self.zids[indx])
                }
            }
        }
        
        // listen for removedId
        NotificationCenter.default.addObserver(forName: .onRemovedId, object: nil, queue: OperationQueue.main) { [self] notification in
            guard let id = notification.userInfo?["id"] as? String else {
                zLog.error("Unable to retrieve identityf rom event notification")
                return
            }
            
            DispatchQueue.main.async {
                // only a removal the app didn't make: its own removes and enrollment renames are already in the list
                let selected = self.selectedIdentity
                let selectedIndx = self.representedObject as? Int ?? 0
                guard self.zids.removeReported(id) != nil else { return }
                zLog.info("\(id) REMOVED")
                self.selectAfterRemoval(selected: selected, at: selectedIndx)
                self.tunnelMgr.restartTunnel()
            }
        }
        
        // listen for Ziti IPC events
        NotificationCenter.default.addObserver(forName: .onAppexNotification, object: nil, queue: OperationQueue.main) { notification in
            guard let msg = notification.userInfo?["ipcMessage"] as? IpcMessage else {
                zLog.error("Unable to retrieve IPC message from event notification")
                return
            }
            
            // Process any notifications
            if msg.meta.msgType == .AppexNotification, let msg = msg as? IpcAppexNotificationMessage {
                self.notificationsPanel.add(msg)
            }
            
            // Process any notification action
            if msg.meta.msgType == .AppexNotificationAction, let msg = msg as? IpcAppexNotificationActionMessage {
                DispatchQueue.main.async {
                    // Select the zid (if specified)
                    if let zidStr = msg.meta.zid {
                        var indx = -1
                        for i in 0..<self.zids.count {
                            if self.zids[i].id == zidStr {
                                indx = i
                                break
                            }
                        }
                        if indx != -1 {
                            self.representedObject = indx
                            self.tableView.selectRowIndexes([indx], byExtendingSelection: false)
                        }
                    }
                    
                    // Bring the app to the foreground
                    if let appD = NSApp.delegate as? AppDelegate {
                        appD.menuBar?.showPanel(nil)
                    }
                    
                    // Process the action
                    if let action = msg.action {
                        if action == UserNotifications.Action.MfaAuth.rawValue {
                            if let zidStr = msg.meta.zid, let zid = self.zids.first(where: { $0.id == zidStr }) {
                                self.doMfaAuth(zid)
                            }
                        } else if action == UserNotifications.Action.Restart.rawValue {
                            self.tunnelMgr.restartTunnel()
                        } else if action == UserNotifications.Action.ExtAuth.rawValue {
                            if let zidStr = msg.meta.zid, let zid = self.zids.first(where: { $0.id == zidStr }) {
                                self.doExtAuth(zid)
                            }
                        } else if action == UserNotifications.Action.MfaEnroll.rawValue {
                            if let zidStr = msg.meta.zid, let zid = self.zids.first(where: { $0.id == zidStr }) {
                                self.doMfaEnroll(zid)
                            }
                        }
                    }
                }
            }
        }
    }

    override var representedObject: Any? {
        didSet {
            if let indx = representedObject as? Int {
                zids.count == 0 ? updateServiceUI() : updateServiceUI(zId: zids[indx])
            } else if zids.count == 0 {
                updateServiceUI()
            }
        }
    }
    
    override func prepare(for segue: NSStoryboardSegue, sender: Any?) {
        if let tcvc = segue.destinationController as? TunnelConfigViewController {
            tcvc.preferredContentSize = CGSize(width: 575, height: 467)
            tcvc.vc = self
        } else if let svc = segue.destinationController as? ServicesViewController {
            servicesViewController = svc
            if let indx = representedObject as? Int, zids.count > 0 {
                svc.zid = zids[indx]
                svc.tunnelMgr = tunnelMgr
            }
        }
    }
    
    func tableViewSelectionDidChange(_ notification: Notification) {
        if let indx = representedObject as? Int, tableView.selectedRow >= 0 {
            if indx != tableView.selectedRow {
                representedObject = tableView.selectedRow
            }
        }
    }
    
    func dialogAlert(_ msg:String, _ text:String? = nil) {
        let alert = NSAlert()
        alert.messageText = msg
        alert.informativeText =  text ?? ""
        alert.alertStyle = NSAlert.Style.critical
        alert.runModal()
    }
    
    func dialogOKCancel(question: String, text: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = text
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
    
    // simple dialog for showing recovery codes
    func showRecoveryCodes(_ zid:ZitiIdentity, _ codes:[String]?) {
        guard let codesStr = codes?.joined(separator: ", ") else {
            self.dialogAlert("Recovery Codes", "no recovery codes available")
            return
        }
        
        let alert = NSAlert()
        alert.messageText = "Recovery Codes"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Dismiss")
        
        let scrollView = NSScrollView(frame: NSRect(x:0, y:0, width: 200, height: 100))
        scrollView.hasVerticalScroller = true
        
        let clipView = NSClipView(frame: scrollView.bounds)
        clipView.autoresizingMask = [.width, .height]
        
        let textView = EditableNSTextView(frame: clipView.bounds)
        textView.autoresizingMask = [.width, .height]
        textView.isEditable = false
        textView.string = codesStr
        
        clipView.documentView = textView
        scrollView.contentView = clipView
        
        alert.accessoryView = scrollView
        
        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            if textView.string.isEmpty {
                return
            }
            let savePanel = NSSavePanel()
            savePanel.title = "Save MFA Recovery Codes"
            savePanel.nameFieldStringValue = "RecoveryCodes-\(zid.name).txt"
            savePanel.prompt = "Save"
            savePanel.allowedContentTypes = [UTType.text]
            
            savePanel.begin { (result: NSApplication.ModalResponse) -> Void in
                if result == NSApplication.ModalResponse.OK {
                    if let panelURL = savePanel.url {
                        do {
                            try codesStr.write(to: panelURL, atomically: true, encoding: .utf8)
                        } catch {
                            self.dialogAlert("Unable to store file", error.localizedDescription)
                        }
                    }
                }
            }
            
        default: return
        }
    }
    
    // brute force a QR code to setup MFA for now...
    func setupMfaDialog(_ provisioningUrl:String) -> String? {
        let alert = NSAlert()
        alert.messageText = "Setup MFA"
        //alert.informativeText = "Scan QR code and enter valid MFA"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        
        let stack = NSStackView(frame: NSRect(x: 0, y: 0, width: 200, height: 229))
        stack.orientation = .vertical
        stack.spacing = 10
        stack.alignment = .centerX
        stack.distribution = .fill
        //stack.translatesAutoresizingMaskIntoConstraints = false
                
        // QR Code
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(provisioningUrl.utf8)
        
        let qrSize = CGFloat(175)
        var qrImg = NSImage(systemSymbolName: "xmark.circle", accessibilityDescription: "unavailable") ?? NSImage()
        if let outputImage = filter.outputImage {
            let scaledImg = outputImage.transformed(
                by: CGAffineTransform(scaleX: qrSize / outputImage.extent.size.width, y: qrSize / outputImage.extent.size.height))
            
            if let cgimg = context.createCGImage(scaledImg, from: scaledImg.extent) {
                qrImg = NSImage(cgImage: cgimg, size: NSSize(width: qrSize, height: qrSize))
            }
        }
        let imgView = NSImageView(image: qrImg)
        imgView.frame = NSRect(x: 0, y: 0, width: qrSize, height: qrSize)
        imgView.layer?.magnificationFilter = .nearest
        stack.addArrangedSubview(imgView)
        
        // Secret
        if let url = URL(string: provisioningUrl) {
            var secret:String = provisioningUrl
            if let components = URLComponents(url: url, resolvingAgainstBaseURL: true), let queryItems = components.queryItems {
                for i in queryItems {
                    if i.name == "secret" {
                        secret = i.value ?? provisioningUrl
                        break
                    }
                }
            }
            
            let urlTextView = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 20))
            let attributedString = NSMutableAttributedString(string: secret)
            attributedString.setAttributes([.link: url], range: NSMakeRange(0, secret.count))
            urlTextView.textStorage?.setAttributedString(attributedString)
            urlTextView.alignment = .center
            urlTextView.isEditable = false
            urlTextView.drawsBackground = false
            urlTextView.linkTextAttributes = [
                .foregroundColor: NSColor.blue,
                .underlineStyle: NSUnderlineStyle.single.rawValue
            ]
            stack.addArrangedSubview(urlTextView)
        }
        
        // Enter Code
        let codeTextView = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        stack.addArrangedSubview(codeTextView)
        
        alert.accessoryView = stack
        alert.window.initialFirstResponder = codeTextView
        
        let response = alert.runModal()
        if (response == .alertFirstButtonReturn) {
            return codeTextView.stringValue
        }
        return nil // Cancel
    }
    
    func dialogForString(question: String, text: String, width: Int = 200, height: Int = 24) -> String? {
        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = text
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        
        let txtView = EditableNSTextField(frame: NSRect(x: 0, y: 0, width: width, height: height))
        alert.accessoryView = txtView
        alert.window.initialFirstResponder = txtView
        
        let response = alert.runModal()

        if (response == .alertFirstButtonReturn) {
            return txtView.stringValue
        }
        return nil // Cancel
    }
    
    func dialogForListSelect(question: String, text: String, options: [String], selected: String? = nil) -> String? {
        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = text
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        
        let listView = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 200, height: 60))
        listView.addItems(withTitles: options)
        if let selected = selected { listView.selectItem(withTitle: selected) }
        alert.accessoryView = listView
        alert.window.initialFirstResponder = listView
        
        let response = alert.runModal()

        if (response == .alertFirstButtonReturn) {
            return listView.titleOfSelectedItem
        }
        return nil // Cancel
    }
    
    @IBAction func onConnectButton(_ sender: NSButton) {
        if (sender.title == "Turn Ziti On") {
            do {
                try tunnelMgr.startTunnel()
            } catch {
                dialogAlert("Error starting tunnel", error.localizedDescription)
            }
        } else {
            tunnelMgr.stopTunnel()
        }
    }
    
    @IBAction func onEnableServiceBtn(_ sender: NSButton) {
        if let indx = representedObject as? Int, zids.count > 0 {
            let zId = zids[indx]
            zId.enabled = sender.state == .on
            zids[indx] = zidStore.update(zId, [.Enabled])
            enableStatePendingIds.append(zId)
            idEnabledBtn.isEnabled = false
            tunnelMgr.sendEnabledMessage(zId) { code in
                DispatchQueue.main.async {
                    zLog.info("Completion response received for Set Enabled \(zId.isEnabled) for \(zId.name):\(zId.id), with code \(code)")
                    self.enableStatePendingIds.removeAll { $0.id == zId.id }
                    if let indx = self.representedObject as? Int, self.zids.count > 0 {
                        self.updateServiceUI(zId: self.zids[indx])
                    }
                }
            }
        }
    }
    
    @IBAction func addIdentityJwt(_ sender: Any) {
        guard let window = view.window, addingAllowed() else { return }
        
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if let jwtType = UTType(filenameExtension:"jwt") {
            panel.allowedContentTypes = [jwtType]
        }
        panel.title = "Select Enrollment JWT file"
        
        panel.beginSheetModal(for: window) { (result) in
            //DispatchQueue(label: "JwtLoader").async {
            // the configuration may have changed while the panel was open
            if result == NSApplication.ModalResponse.OK, self.addingAllowed() {
                do {
                    if let config = self.managedConfig,
                       let zid = try self.zids.managedIdentity(forJWT: panel.urls[0], config, self.zidStore) {
                        DispatchQueue.main.async { self.selectManaged(zid) }
                        return
                    }
                    try self.zids.insertFromJWT(panel.urls[0], self.zidStore, at: 0)
                    DispatchQueue.main.async {
                        self.tableView.reloadData()
                        self.representedObject = 0
                        self.tableView.selectRowIndexes([0], byExtendingSelection: false)
                    }
                } catch {
                    DispatchQueue.main.async {
                        panel.orderOut(nil)
                        self.dialogAlert("Unable to add identity", error.localizedDescription)
                    }
                }
            }
            //}
        }
    }
    
    @IBAction func addIdentityUrl(_ sender: Any) {
        guard view.window != nil, addingAllowed() else { return }
        
        let urlStr = dialogForString(question: "Controller URL", text: "Enter the controller URL", width: 400)
        if urlStr == nil { return }
        guard let ctrlUrl = URL(string: urlStr!) else {
            self.dialogAlert("\(urlStr!) is not a valid URL")
            return
        }
        
        do {
            if let config = managedConfig, let zid = try zids.managedIdentity(at: ctrlUrl, config, zidStore) {
                selectManaged(zid)
                return
            }
            try self.zids.insertFromURL(ctrlUrl, self.zidStore, at: 0)
            DispatchQueue.main.async {
                self.tableView.reloadData()
                self.representedObject = 0
                self.tableView.selectRowIndexes([0], byExtendingSelection: false)
            }
        } catch {
            self.dialogAlert("Unable to add identity", error.localizedDescription)
        }
    }
    
    /// Adds identities for the organization's networks, waiting for the user to enroll them, and applies its restrictions.
    /// Also called before each decision the restrictions affect, so none rests on a stale copy
    func applyManagedConfig() {
        let config = ManagedConfig.current()
        guard config != managedConfig else { return }
        managedConfig = config
        config?.problems.forEach { zLog.warn($0) }
        zLog.info("Managed configuration: \(config?.description ?? "none")")
        StatusSummary.reportChanged()
        
        let selected = selectedIdentity
        if let config = config, zids.insertManaged(config, zidStore) > 0 {
            tableView.reloadData()
            // the new identities go first, so keep the selection on the identity the user was looking at
            let indx = selected.flatMap { s in zids.firstIndex { $0 === s } } ?? 0
            representedObject = indx
            tableView.selectRowIndexes([indx], byExtendingSelection: false)
        } else {
            updateIdentityButtons()
        }
    }
    
    /// Shows the identity the configuration added for a network the user tried to add again
    private func selectManaged(_ zid:ZitiIdentity) {
        // it may have just been added back
        tableView.reloadData()
        let indx = zids.firstIndex { $0 === zid } ?? 0
        representedObject = indx
        tableView.selectRowIndexes([indx], byExtendingSelection: false)
    }

    private var selectedIdentity:ZitiIdentity? {
        guard let indx = representedObject as? Int, indx < zids.count else { return nil }
        return zids[indx]
    }
    
    /// From the selected identity, not the one an update was about (e.g., an enrollment that finished after the user moved on)
    private func updateIdentityButtons() {
        let canAdd = !(managedConfig?.disableAddIdentity ?? false)
        addIdentityBtn.isEnabled = canAdd
        addIdentityBtn.toolTip = canAdd ? nil : SharedRestrictions.addDisabledMessage
        
        let canRemove = selectedIdentity.map { managedConfig?.canRemove($0) ?? true } ?? true
        removeIdentityBtn.isEnabled = canRemove
        removeIdentityBtn.toolTip = canRemove ? nil : ManagedConfig.removeDisabledMessage
    }
    
    private func addingAllowed() -> Bool {
        applyManagedConfig()
        guard managedConfig?.disableAddIdentity ?? false else { return true }
        zLog.info("Not adding identity: turned off by managed configuration")
        dialogAlert("Unable to add identity", SharedRestrictions.addDisabledMessage)
        return false
    }
    
    func onEnrollmentLink(_ link:EnrollmentLink) {
        guard addingAllowed() else { return }
        // one enrollment at a time, so its dialogs aren't mixed up with the link's
        if let zid = enrollingIds.first {
            dialogAlert("Unable to add identity", "\(zid.name) is still enrolling. Open the link again when it finishes.")
            return
        }
        let managed:ZitiIdentity?
        do {
            managed = try managedConfig.flatMap { try zids.managedIdentity(at: link.controller, $0, zidStore) }
        } catch {
            dialogAlert("Unable to add identity", error.localizedDescription)
            return
        }
        if let zid = managed {
            selectManaged(zid)
            // already set up, so showing it is all the link can do
            if zid.isEnrolled { return }
        }
        let alert = NSAlert()
        alert.messageText = "Enroll Identity"
        alert.informativeText = "Enroll with the network at \(link.controllerName)?"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Enroll")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        
        if let zid = managed {
            // the configuration's settings, as from the Enroll button, not the link's
            enroll(managedConfig?.hint(for: zid) ?? link.hint)
            return
        }
        do {
            try self.zids.insertFromLink(link, self.zidStore, at: 0)
        } catch {
            self.dialogAlert("Unable to add identity", error.localizedDescription)
            return
        }
        self.tableView.reloadData()
        self.representedObject = 0
        self.tableView.selectRowIndexes([0], byExtendingSelection: false)
        enroll(link.hint)
    }
    
    @IBAction func addIdentityButton(_ sender: NSButton) {
        guard view.window != nil else { return }
        
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "With JWT ...", action: #selector(addIdentityJwt(_:)), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "With URL ...", action: #selector(addIdentityUrl(_:)), keyEquivalent: ""))
        let location = NSPoint(x: 0, y: menu.size.height * -1) // Magic number to adjust the height.
        menu.popUp(positioning: nil, at: location, in: sender)
    }
    
    @IBAction func removeIdentityButton(_ sender: Any) {
        applyManagedConfig() // first: it can insert identities, moving the selection's index
        guard zids.count > 0 else { return }
        guard let indx = representedObject as? Int else { return }
        
        let zid = zids[indx]
        if let config = managedConfig, !config.canRemove(zid) {
            dialogAlert("Unable to remove identity", ManagedConfig.removeDisabledMessage)
            return
        }
        let text = "Deleting identity \(zid.name) (\(zid.id)) can't be undone"
        if dialogOKCancel(question: "Are you sure?", text: text) == true {
            let error = zidStore.remove(zid)
            guard error == nil else {
                dialogAlert("Unable to remove identity", error!.localizedDescription)
                return
            }
            
            self.zids.remove(at: indx)
            tunnelMgr.restartTunnel()
            selectAfterRemoval(selected: nil, at: indx)
        }
    }

    /// Reloads the list after a removal and selects where the selection goes: never past the end, and no row when the
    /// list is empty
    private func selectAfterRemoval(selected:ZitiIdentity?, at indx:Int) {
        tableView.reloadData()
        let newIndx = zids.selectionAfterRemoval(selected: selected, at: indx)
        representedObject = newIndx
        if zids.count > 0 {
            tableView.selectRowIndexes([newIndx], byExtendingSelection: false)
        }
    }
    
    func toggleMfa(_ zId:ZitiIdentity, _ flag:NSControl.StateValue) {
        self.mfaSwitch.state = flag
        self.updateServiceUI(zId:zId)
    }
    
    func mfaVerify(_ zId: ZitiIdentity, _ mfaEnrollment:ZitiMfaEnrollment) {
        guard let provisioningUrl = mfaEnrollment.provisioningUrl else {
            zLog.error("Invalid provisioning URL")
            return
        }
        zLog.info("MFA provisioningUrl: \(provisioningUrl)")
        
        //if let code = dialogForString(question: "Setup MFA", text: provisioningUrl) {
        if let code = setupMfaDialog(provisioningUrl) {
            let msg = IpcMfaVerifyRequestMessage(zId.id, code)
            tunnelMgr.ipcClient.sendToAppex(msg) { respMsg, zErr in
                DispatchQueue.main.async {
                    guard zErr == nil else {
                        self.dialogAlert("Error sending provider message to verify MFA", zErr!.localizedDescription)
                        zId.mfaEnabled = false
                        zId.mfaVerified = false
                        let updatedZid = self.zidStore.update(zId, [.Mfa])
                        self.toggleMfa(updatedZid, .off)
                        return
                    }
                    guard let statusMsg = respMsg as? IpcMfaStatusResponseMessage,
                          let status = statusMsg.status else {
                        self.dialogAlert("IPC Error", "Unable to parse verification response message")
                        zId.mfaEnabled = false
                        zId.mfaVerified = false
                        let updatedZid = self.zidStore.update(zId, [.Mfa])
                        self.toggleMfa(updatedZid, .off)
                        return
                    }
                    guard status == Ziti.ZITI_OK else {
                        self.dialogAlert("MFA Verification Error", Ziti.zitiErrorString(status: status))
                        zId.mfaEnabled = false
                        zId.mfaVerified = false
                        let updatedZid = self.zidStore.update(zId, [.Mfa])
                        self.toggleMfa(updatedZid, .off)
                        return
                    }
                    
                    // Success!
                    zId.mfaVerified = true
                    zId.mfaPending = false
                    zId.lastMfaAuth = Date()
                    let updatedZid = self.zidStore.update(zId, [.Mfa])
                    self.updateServiceUI(zId:updatedZid)
                    
                    self.showRecoveryCodes(zId, mfaEnrollment.recoveryCodes)
                }
            }
        } else {
            zLog.info("Setup MFA cancelled")
            zId.mfaEnabled = false
            zId.mfaVerified = false
            let updatedZid = self.zidStore.update(zId, [.Mfa])
            self.toggleMfa(updatedZid, .off)
        }
    }
    
    @IBAction func onMfaToggle(_ sender: Any) {
        guard tunnelMgr.status == .connected || tunnelMgr.status == .connecting else {
            mfaSwitch.state = mfaSwitch.state == .on ? .off : .on
            dialogAlert("You must be Connected to change MFA state")
            return
        }
        
        if let indx = representedObject as? Int, zids.count > 0 {
            var zId = zids[indx]
            guard zId.isEnabled else {
                mfaSwitch.state = mfaSwitch.state == .on ? .off : .on
                dialogAlert("Identity must be Enabled to change MFA state")
                return
            }
            
            if mfaSwitch.state == .on {
                doMfaEnroll(zId)
            } else {
                // only need to prompt for code if enrollment is verified (else can just send empty string)
                var code:String?
                if !zId.isMfaVerified {
                    code = ""
                } else {
                    code = dialogForString(question: "Authorize MFA", text: "Enter code to disable MFA for \(zId.name):\(zId.id)")
                }
                
                if let code = code { // will be nil if user hit Cancel when prompted...
                    let msg = IpcMfaRemoveRequestMessage(zId.id, code)
                    tunnelMgr.ipcClient.sendToAppex(msg) { respMsg, zErr in
                        DispatchQueue.main.async {
                            guard zErr == nil else {
                                self.dialogAlert("Error sending provider message to disable MFA", zErr!.localizedDescription)
                                self.toggleMfa(zId, .on)
                                self.updateServiceUI(zId:zId)
                                return
                            }
                            guard let removeResp = respMsg as? IpcMfaStatusResponseMessage,
                                  let status = removeResp.status else {
                                self.dialogAlert("IPC Error", "Unable to parse MFA removal response message")
                                self.toggleMfa(zId, .on)
                                self.updateServiceUI(zId:zId)
                                return
                            }
                            
                            if status != Ziti.ZITI_OK {
                                self.dialogAlert("MFA Removal Error",
                                                 "Status code: \(status)\nDescription: \(Ziti.zitiErrorString(status: status))")
                                self.toggleMfa(zId, .on)
                            } else {
                                zLog.info("MFA removed for \(zId.name):\(zId.id)")
                                zId.mfaEnabled = false
                                zId = self.zidStore.update(zId, [.Mfa])
                                self.zids[indx] = zId
                                self.updateServiceUI(zId:zId)
                            }
                        }
                    }
                } else {
                    self.updateServiceUI(zId:zId)
                }
            }
        }
    }
    
    func doMfaAuth(_ zid: ZitiIdentity) {
        if let code = self.dialogForString(question: "Authorize MFA\n\(zid.name):\(zid.id)", text: "Enter your authentication code") {
            let msg = IpcMfaAuthQueryResponseMessage(zid.id, code)
            self.tunnelMgr.ipcClient.sendToAppex(msg) { respMsg, zErr in
                DispatchQueue.main.async {
                    guard zErr == nil else {
                        self.dialogAlert("Error sending provider message to auth MFA", zErr!.localizedDescription)
                        return
                    }
                    guard let statusMsg = respMsg as? IpcMfaStatusResponseMessage,
                          let status = statusMsg.status else {
                        self.dialogAlert("IPC Error", "Unable to parse auth response message")
                        return
                    }
                    guard status == Ziti.ZITI_OK else {
                        self.dialogAlert("MFA Auth Error", Ziti.zitiErrorString(status: status))
                        self.doMfaAuth(zid)
                        return
                    }
                    
                    // Success!
                    zid.lastMfaAuth = Date()
                    zid.mfaPending = false
                    let updatedZid = self.zidStore.update(zid, [.Mfa])
                    self.updateServiceUI(zId:updatedZid)
                }
            }
        }
    }
    
    func doMfaEnroll(_ zid: ZitiIdentity) {
        let msg = IpcMfaEnrollRequestMessage(zid.id)
        tunnelMgr.ipcClient.sendToAppex(msg) { respMsg, zErr in
            DispatchQueue.main.async {
                guard zErr == nil else {
                    self.dialogAlert("Error sending provider message to enable MFA", zErr!.localizedDescription)
                    self.toggleMfa(zid, .off)
                    return
                }
                guard let enrollResp = respMsg as? IpcMfaEnrollResponseMessage,
                    let mfaEnrollment = enrollResp.mfaEnrollment else {
                    self.dialogAlert("IPC Error", "Unable to parse enrollment response message")
                    self.toggleMfa(zid, .off)
                    return
                }

                zid.mfaEnabled = true
                zid.mfaPending = true
                zid.mfaVerified = mfaEnrollment.isVerified
                let updatedZid = self.zidStore.update(zid, [.Mfa])
                if let indx = self.zids.firstIndex(where: { $0.id == zid.id }) {
                    self.zids[indx] = updatedZid
                }
                self.updateServiceUI(zId: updatedZid)

                if !updatedZid.isMfaVerified {
                    self.mfaVerify(updatedZid, mfaEnrollment)
                }
            }
        }
    }

    @IBAction func onMfaAuthNow(_ sender: Any) {
        guard let indx = representedObject as? Int else { return }
        let zid = zids[indx]
        doMfaAuth(zid)
    }
    
    @IBAction func onMfaCodes(_ sender: Any) {
        guard let indx = representedObject as? Int else { return }
        let zid = zids[indx]
        
        if let code = self.dialogForString(question: "Authorize MFA\n\(zid.name):\(zid.id)", text: "Enter your authentication code") {
            let msg = IpcMfaGetRecoveryCodesRequestMessage(zid.id, code)
            self.tunnelMgr.ipcClient.sendToAppex(msg) { respMsg, zErr in
                DispatchQueue.main.async {
                    guard zErr == nil else {
                        self.dialogAlert("Error sending provider message to auth MFA", zErr!.localizedDescription)
                        return
                    }
                    guard let codesMsg = respMsg as? IpcMfaRecoveryCodesResponseMessage,
                          let status = codesMsg.status else {
                        self.dialogAlert("IPC Error", "Unable to parse recovery codes response message")
                        return
                    }
                    guard status == Ziti.ZITI_OK else {
                        self.dialogAlert("MFA Auth Error", Ziti.zitiErrorString(status: status))
                        self.onMfaCodes(sender)
                        return
                    }
                    
                    // Success!
                    self.showRecoveryCodes(zid, codesMsg.codes)
                }
            }
        }
    }
    
    @IBAction func onMfaNewCodes(_ sender: Any) {
        guard let indx = representedObject as? Int else { return }
        let zid = zids[indx]
        
        if let code = self.dialogForString(question: "Authorize MFA\n\(zid.name):\(zid.id)", text: "Enter your authentication code") {
            let msg = IpcMfaNewRecoveryCodesRequestMessage(zid.id, code)
            self.tunnelMgr.ipcClient.sendToAppex(msg) { respMsg, zErr in
                DispatchQueue.main.async {
                    guard zErr == nil else {
                        self.dialogAlert("Error sending provider message to auth MFA", zErr!.localizedDescription)
                        return
                    }
                    guard let codesMsg = respMsg as? IpcMfaRecoveryCodesResponseMessage,
                          let status = codesMsg.status else {
                        self.dialogAlert("IPC Error", "Unable to parse recovery codes response message")
                        return
                    }
                    guard status == Ziti.ZITI_OK else {
                        self.dialogAlert("MFA Auth Error", Ziti.zitiErrorString(status: status))
                        self.onMfaCodes(sender)
                        return
                    }
                    
                    // Success!
                    self.showRecoveryCodes(zid, codesMsg.codes)
                }
            }
        }
    }
    
    /// called when handling notification. initiate ext auth immediately if only one provider exists or one was chosen when enrolling, otherwise display combobox with the last used selected
    func doExtAuth(_ zid: ZitiIdentity) {
        if let providers = zid.jwtProviders {
            // save some clicking if there's only one provider, or one was chosen when enrolling
            if let provider = zid.loginJWTProvider {
                doExternalAuth(zid, provider)
                return
            }
            let providerNames = providers.map(\.name)
            let providerName = dialogForListSelect(question: "External Authentication Required",
                                                   text: "Select authentication provider for '\(zid.name)'",
                                                   options: providerNames,
                                                   selected: zid.defaultJWTProvider?.name)
            if let provider = providers.first(where: { $0.name == providerName }) {
                doExternalAuth(zid, provider)
            }
        }
    }

    func doExternalAuth(_ zid: ZitiIdentity, _ provider: JWTProvider) {
        let msg = IpcExternalAuthRequestMessage(zid.id, provider.name)
        self.tunnelMgr.ipcClient.sendToAppex(msg) { respMsg, zErr in
            DispatchQueue.main.async {
                guard zErr == nil else {
                    self.dialogAlert("Error sending provider message to authenticate externally", zErr!.localizedDescription)
                    return
                }
                guard let statusMsg = respMsg as? IpcExternalAuthResponseMessage,
                      let urlString = statusMsg.url,
                      let url = URL(string: urlString) else {
                    self.dialogAlert("IPC Error", "Unable to parse auth response message")
                    return
                }
                zid.useJWTProvider(provider)
                _ = self.zidStore.update(zid, [.SelectedJWTProvider, .EnrollProvider])
                
                let opened = NSWorkspace.shared.open(url)
                if !opened {
                    self.dialogAlert("Unable to open autentication URL \(urlString). Please copy and paste into your browser.")
                }
            }
        }
    }

    @IBAction func externalAuthProviderSelected(_ sender: Any) {
        guard let indx = representedObject as? Int else { return }
        let zid = zids[indx]
        zLog.info("zid: \(zid.debugDescription)")

        guard let mi = sender as? NSMenuItem else { return }
        guard let provider = mi.representedObject as? JWTProvider else { return }

        doExternalAuth(zid, provider)
    }

    @IBAction func onExternalAuth(_ sender: NSButton) {
        guard let indx = representedObject as? Int else { return }
        let zid = zids[indx]
        if let providers = zid.jwtProviders {
            guard view.window != nil else { return }
            
            // save some clicking if there's only one provider, or one was chosen when enrolling
            if let provider = zid.loginJWTProvider {
                doExternalAuth(zid, provider)
                return
            }
            
            let menu = NSMenu()
            for case let provider? in providers {
                let mi = NSMenuItem(title: provider.name, action: #selector(externalAuthProviderSelected(_:)), keyEquivalent: "")
                mi.representedObject = provider
                mi.state = provider.name == zid.defaultJWTProvider?.name ? .on : .off
                menu.addItem(mi)
            }
            let location = NSPoint(x: 0, y: menu.size.height - 20)
            menu.popUp(positioning: nil, at: location, in: sender)
        }
    }

    @IBAction func onEnrollButton(_ sender: Any) {
        applyManagedConfig()
        guard let zid = selectedIdentity else { return }
        if let config = managedConfig, !config.canEnroll(zid) {
            dialogAlert("Unable to enroll \(zid.name)", SharedRestrictions.addDisabledMessage)
            return
        }
        enroll(managedConfig?.hint(for: zid) ?? Enrollment.Hint())
    }

    func enroll(_ hint:Enrollment.Hint = Enrollment.Hint()) {
        guard let indx = representedObject as? Int else { return }
        let zid = zids[indx]

        guard let presentedItemURL = zidStore.presentedItemURL else {
            self.dialogAlert("Unable to enroll \(zid.name)", "Unable to access group container")
            return
        }
        enrollingIds.append(zid)
        updateServiceUI(zId: zid)

        let jwtFile = presentedItemURL.appendingPathComponent("\(zid.id).jwt", isDirectory:false).path
        Enrollment(zid, ui: self, hint: hint, policy: { [tunnelMgr] in tunnelMgr.enrollmentPolicy }).start(jwtFile: jwtFile) { result in
            self.enrollingIds.removeAll { $0.id == zid.id }
            switch result {
            case .enrolled(let zidResp, let enrollTo):
                self.handleEnrollmentSuccess(zid: zid, zidResp: zidResp, enrollTo: enrollTo)
            case .failed(let msg):
                _ = self.zidStore.store(zid)
                self.updateServiceUI(zId: zid)
                self.dialogAlert("Unable to enroll \(zid.name)", msg)
            case .cancelled:
                self.updateServiceUI(zId: zid)
            case .refused(let msg):
                // removing it also forgets anything stored under its temporary id; the list drops it when the store reports the removal
                if let error = self.zidStore.remove(zid) {
                    zLog.error("Unable to remove refused identity \(zid.name): \(error.localizedDescription)")
                }
                self.dialogAlert("Unable to enroll \(zid.name)", msg)
            }
        }
    }

    func handleEnrollmentSuccess(zid: ZitiIdentity, zidResp: CZiti.ZitiIdentity,
                                 enrollTo: ZitiIdentity.EnrollTo) {
        // the list may have changed while enrolling (e.g., an identity added from a link, or a copy of this one read
        // back from disk), so fall back to its temporary id
        let tempId = zid.id
        let indx = zids.firstIndex { $0 === zid } ?? zids.firstIndex { $0.id == tempId }
        var zid = zid
        let idChanged = zid.applyEnrollmentResponse(zidResp, enrollTo: enrollTo, zidStore: zidStore)

        if !idChanged {
            zid = zidStore.update(zid, [.Enabled, .Enrolled, .CZitiIdentity, .EnrollTo, .EnrollProvider, .Mfa])
        }
        if let indx = indx {
            zids[indx] = zid
        }
        if idChanged {
            tableView.reloadData()
        }
        updateServiceUI(zId: zid)
        tunnelMgr.restartTunnel()
    }
}

extension ViewController: EnrollmentUI {
    func chooseEnrollTo(_ zid: ZitiIdentity, _ completion: @escaping (ZitiIdentity.EnrollTo?) -> Void) {
        let alert = NSAlert()
        alert.messageText = "Select Enrollment Type"
        alert.informativeText = "Choose how to enroll '\(zid.name)'"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 100))

        // Use NSMatrix for proper radio button grouping
        let radioMatrix = NSMatrix(frame: NSRect(x: 0, y: 8, width: 340, height: 84),
                                   mode: .radioModeMatrix,
                                   cellClass: NSButtonCell.self,
                                   numberOfRows: 2, numberOfColumns: 1)
        radioMatrix.autorecalculatesCellSize = true
        radioMatrix.cellSize = NSSize(width: 340, height: 42)

        if let certCell = radioMatrix.cell(atRow: 0, column: 0) as? NSButtonCell {
            certCell.title = "Device Certificate\n    Permanent, tied to this machine"
            certCell.setButtonType(.radio)
            certCell.font = NSFont.systemFont(ofSize: 13)
        }
        if let tokenCell = radioMatrix.cell(atRow: 1, column: 0) as? NSButtonCell {
            tokenCell.title = "User Session\n    Requires periodic login, tied to user account"
            tokenCell.setButtonType(.radio)
            tokenCell.font = NSFont.systemFont(ofSize: 13)
        }

        // Default to User Session
        radioMatrix.selectCell(atRow: 1, column: 0)

        container.addSubview(radioMatrix)
        alert.accessoryView = container

        guard alert.runModal() == .alertFirstButtonReturn else {
            completion(nil)
            return
        }
        completion(radioMatrix.selectedRow == 0 ? .cert : .token)
    }

    func chooseProvider(_ zid: ZitiIdentity, _ names: [String], _ completion: @escaping (String?) -> Void) {
        completion(dialogForListSelect(question: "Select Provider", text: "Select authentication provider for '\(zid.name)'", options: names))
    }

    func confirmBasicEnroll(_ info: (title: String, detail: String, action: String), _ completion: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = info.title
        alert.informativeText = info.detail
        alert.alertStyle = .warning
        alert.addButton(withTitle: info.action)
        alert.addButton(withTitle: "Cancel")
        completion(alert.runModal() == .alertFirstButtonReturn)
    }

    func openAuthURL(_ url: URL, _ completion: @escaping (Bool) -> Void) {
        completion(NSWorkspace.shared.open(url))
    }

    func authFinished() {
        NSApp.requestUserAttention(.informationalRequest)
        NSRunningApplication.current.activate(options: .activateIgnoringOtherApps)
        view.window?.makeKeyAndOrderFront(nil)
    }

    func mfaSetup(_ zid: ZitiIdentity, _ provisioningUrl: String, _ error: String?, _ submit: @escaping (String?) -> Void) {
        if let error = error {
            dialogAlert("Invalid MFA Code", error)
        }
        submit(setupMfaDialog(provisioningUrl))
    }

    func mfaCode(_ zid: ZitiIdentity, _ error: String?, _ submit: @escaping (String?) -> Void) {
        if let error = error {
            dialogAlert("Invalid MFA Code", error)
        }
        submit(dialogForString(question: "Authorize MFA\n\(zid.name):\(zid.id)", text: "Enter your authentication code"))
    }

    func showError(_ msg: String) {
        dialogAlert(msg)
    }
}

extension ViewController: NSTableViewDataSource {
    func numberOfRows(in tableView: NSTableView) -> Int {
        return zids.count
    }
}

extension ViewController: NSTableViewDelegate {
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if let cell = tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier(rawValue: "defaultRow"), owner: nil) as? NSTableCellView {
            
            let zid = zids[row]
            cell.textField?.stringValue = zid.name
            
            let tunnelStatus = tunnelMgr.status
            var imageName:String = "NSStatusNone"
            var tooltip:String?
            
            if zid.isEnabled && zid.isMfaEnabled && zid.isMfaPending {
                tooltip = "MFA Pending"
            } else if !zid.allServicePostureChecksPassing() {
                tooltip = "Posture check(s) failing"
            }
            
            if zid.isEnrolled == true, zid.isEnabled == true, let edgeStatus = zid.edgeStatus {
                switch edgeStatus.status {
                case .Available:
                    imageName = (tunnelStatus == .connected) ? "NSStatusAvailable" : "NSStatusPartiallyAvailable"
                case .PartiallyAvailable:
                    imageName = "NSStatusPartiallyAvailable"
                case .Unavailable:
                    imageName = "NSStatusUnavailable"
                default:
                    imageName = "NSStatusNone"
                }
                
                if tunnelStatus != .connected {
                    tooltip = "Status: \(connectStatus.stringValue)"
                } else if edgeStatus.status != .Available && zid.needsRestart() {
                    tooltip = "Connection reset may be required to access services"
                } else {
                    tooltip = "Controller Status: \(edgeStatus.status.rawValue)"
                }
            }
            cell.imageView?.image = NSImage(named:imageName) ?? nil
            cell.toolTip = tooltip // nil intentional if no tooltip set...
            return cell
        }
        return nil
    }
}


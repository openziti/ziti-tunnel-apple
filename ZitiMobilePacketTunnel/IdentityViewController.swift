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
import MessageUI
import CZiti

class IdentityEnabledCell: UITableViewCell {
    weak var ivc:IdentityViewController?
    @IBOutlet weak var `switch`: UISwitch!
    @IBOutlet weak var label: UILabel!
    @IBAction func valueChanged(_ sender: Any) {
        ivc?.onEnabledValueChanged(self.switch.isOn)
    }
}

class ForgetIdentityCell: UITableViewCell {
    weak var ivc:IdentityViewController?
    @IBAction func onButton(_ sender: Any) {
        ivc?.onForgetIdentity()
    }
}

class EnrollIdentityCell: UITableViewCell {
    weak var ivc:IdentityViewController?
    @IBAction func onButton(_ sender: Any) {
        ivc?.onEnroll()
    }
}

class MfaAuthNowCell : UITableViewCell {
    weak var ivc:IdentityViewController?
    @IBOutlet weak var authNowBtn: UIButton!
    @IBOutlet weak var authProviderBtn: UIButton!
    
    @IBAction func onButton(_ sender: Any) {
        guard let zid = ivc?.zid else { return }
        if zid.isExtAuthPending {
            ivc?.doExtAuth()
            return
        }
        if zid.isMfaPending {
            ivc?.doMfaAuth()
            return
        }
    }
    
    func updateFor(_ zid:ZitiIdentity) {
        var authNeed: String?
        if zid.isExtAuthPending {
            authNeed = "idp"
            self.authProviderBtn.isHidden = false
            var selectedFound: Bool = false
            let selected = zid.defaultJWTProvider
            if let providers = zid.jwtProviders, !providers.isEmpty {
                var elements: [UIMenuElement] = []
                for provider in providers {
                    let e = UIAction(title: provider.name, identifier: nil) { _ in
                        zid.selectedJWTProvider = provider
                        _ = ZitiIdentityStore().update(zid, [.SelectedJWTProvider])
                    }
                    if provider.name == selected?.name {
                        selectedFound = true
                        e.state = .on
                    }
                    elements.append(e)
                }
                self.authProviderBtn.menu = self.authProviderBtn.menu?.replacingChildren(elements)
                if selectedFound {
                    self.authProviderBtn.setTitle(selected?.name, for: UIControl.State.normal)
                }
            }
        } else if zid.isMfaPending {
            authNeed = "mfa"
            self.authProviderBtn.isHidden = true
        }

        if let authNeed = authNeed {
            self.authNowBtn.setTitle(NSLocalizedString("Auth Now (\(authNeed))", comment: ""), for: .normal)
        } else {
            self.authNowBtn.setTitle(NSLocalizedString("Authenticated", comment: ""), for: .normal)
            self.authProviderBtn.isHidden = true
        }
    }
}

class MfaCodesCell : UITableViewCell {
    weak var ivc:IdentityViewController?
    @IBAction func onButton(_ sender: Any) {
        guard let zid = ivc?.zid else { return }
        
        let sb = UIStoryboard.init(name: "Main", bundle: Bundle.main)
        if let vc = sb.instantiateViewController(withIdentifier: "MFA_CODE_VC") as? MfaCodeViewController {
            vc.completionHandler = { [weak self] code in
                if let code = code {
                    let msg = IpcMfaGetRecoveryCodesRequestMessage(zid.id, code)
                    TunnelMgr.shared.ipcClient.sendToAppex(msg) { respMsg, zErr in
                        DispatchQueue.main.async {
                            guard zErr == nil else {
                                self?.ivc?.dialogAlert("Error sending provider message to auth MFA", zErr!.localizedDescription)
                                return
                            }
                            guard let codesMsg = respMsg as? IpcMfaRecoveryCodesResponseMessage,
                                  let status = codesMsg.status else {
                                self?.ivc?.dialogAlert("IPC Error", "Unable to parse recovery codes response message")
                                return
                            }
                            guard status == Ziti.ZITI_OK else {
                                self?.ivc?.dialogAlert("MFA Error", Ziti.zitiErrorString(status: status))
                                return
                            }

                            // Success!
                            self?.ivc?.performSegue(withIdentifier: "MFA_CODES_SEGUE", sender: codesMsg.codes)
                        }
                    }
                }
                vc.dismiss(animated: true)
            }
            self.ivc?.present(vc, animated: true)
        }
    }
}

class MfaNewCodesCell : UITableViewCell {
    weak var ivc:IdentityViewController?
    @IBAction func onButton(_ sender: Any) {
        guard let zid = ivc?.zid else { return }
        
        let sb = UIStoryboard.init(name: "Main", bundle: Bundle.main)
        if let vc = sb.instantiateViewController(withIdentifier: "MFA_CODE_VC") as? MfaCodeViewController {
            vc.completionHandler = { [weak self] code in
                if let code = code {
                    let msg = IpcMfaNewRecoveryCodesRequestMessage(zid.id, code)
                    TunnelMgr.shared.ipcClient.sendToAppex(msg) { respMsg, zErr in
                        DispatchQueue.main.async {
                            guard zErr == nil else {
                                self?.ivc?.dialogAlert("Error sending provider message to auth MFA", zErr!.localizedDescription)
                                return
                            }
                            guard let codesMsg = respMsg as? IpcMfaRecoveryCodesResponseMessage,
                                  let status = codesMsg.status else {
                                self?.ivc?.dialogAlert("IPC Error", "Unable to parse recovery codes response message")
                                return
                            }
                            guard status == Ziti.ZITI_OK else {
                                self?.ivc?.dialogAlert("MFA Error", Ziti.zitiErrorString(status: status))
                                return
                            }

                            // Success!
                            self?.ivc?.performSegue(withIdentifier: "MFA_CODES_SEGUE", sender: codesMsg.codes)
                        }
                    }
                }
                vc.dismiss(animated: true)
            }
            self.ivc?.present(vc, animated: true)
        }
    }
}

class MfaEnabledCell : UITableViewCell {
    weak var ivc:IdentityViewController?
    
    @IBOutlet weak var mfaLockImageView: UIImageView!
    @IBOutlet weak var mfaSwitch: UISwitch!
    
    func refresh() {
        guard let zid = ivc?.zid else { return }
        
        let tStatus = TunnelMgr.shared.status
        mfaSwitch.isEnabled = zid.isEnabled && (tStatus == .connected || tStatus == .connecting)
        mfaSwitch.isOn = zid.isMfaEnabled
        
        mfaLockImageView.image = UIImage(systemName: "lock.slash")
        mfaLockImageView.tintColor = .systemGray
        let mfaPostureChecksFailing = zid.failingPostureChecks().filter({ $0 == "MFA"}).first != nil
        
        if zid.isEnabled && zid.isMfaEnabled && (tStatus == .connecting || tStatus == .connected) {
            mfaLockImageView.image = UIImage(systemName: "lock.fill")
            if zid.isMfaPending {
                mfaLockImageView.tintColor = .systemRed
            } else {
                if !mfaPostureChecksFailing {
                    mfaLockImageView.tintColor = .systemGreen
                } else {
                    mfaLockImageView.tintColor = .systemYellow
                }
            }
        } 
    }
    
    func toggleMfa(_ state:Bool) {
        mfaSwitch.isOn = state
        ivc?.tableView.reloadData()
        ivc?.tvc?.tableView.reloadData()
    }
    
    func mfaVerify(_ mfaEnrollment:ZitiMfaEnrollment) {
        guard let provisioningUrl = mfaEnrollment.provisioningUrl else {
            zLog.error("Invalid provisioning URL")
            return
        }
        zLog.info("MFA provisioningUrl: \(provisioningUrl)")
        
        let sb = UIStoryboard.init(name: "Main", bundle: Bundle.main)
        if let vc = sb.instantiateViewController(withIdentifier: "MFA_VERIFY_VC") as? MfaVerifyViewController {
            vc.provisioningUrl = provisioningUrl
            vc.completionHandler = { [weak self] code in
                guard let zid = self?.ivc?.zid else { return }
                
                if let code = code {
                    let msg = IpcMfaVerifyRequestMessage(zid.id, code)
                    TunnelMgr.shared.ipcClient.sendToAppex(msg) { respMsg, zErr in
                        DispatchQueue.main.async {
                            guard zErr == nil else {
                                self?.ivc?.dialogAlert("Error sending provider message to verify MFA", zErr!.localizedDescription)
                                zid.mfaEnabled = false
                                zid.mfaVerified = false
                                if let updatedZid = self?.ivc?.tvc?.zidStore.update(zid, [.Mfa]) {
                                    self?.ivc?.tvc?.zids.updateIdentity(updatedZid)
                                }
                                self?.toggleMfa(false)
                                return
                            }
                            guard let statusMsg = respMsg as? IpcMfaStatusResponseMessage,
                                  let status = statusMsg.status else {
                                self?.ivc?.dialogAlert("IPC Error", "Unable to parse verification response message")
                                zid.mfaEnabled = false
                                zid.mfaVerified = false
                                if let updatedZid = self?.ivc?.tvc?.zidStore.update(zid, [.Mfa]) {
                                    self?.ivc?.tvc?.zids.updateIdentity(updatedZid)
                                }
                                self?.toggleMfa(false)
                                return
                            }
                            guard status == Ziti.ZITI_OK else {
                                self?.ivc?.dialogAlert("MFA Verification Error", Ziti.zitiErrorString(status: status))
                                zid.mfaEnabled = false
                                zid.mfaVerified = false
                                if let updatedZid = self?.ivc?.tvc?.zidStore.update(zid, [.Mfa]) {
                                    self?.ivc?.tvc?.zids.updateIdentity(updatedZid)
                                }
                                self?.toggleMfa(false)
                                return
                            }

                            // Success!
                            zid.mfaVerified = true
                            zid.mfaPending = false
                            zid.lastMfaAuth = Date()
                            if let updatedZid = self?.ivc?.tvc?.zidStore.update(zid, [.Mfa]) {
                                self?.ivc?.tvc?.zids.updateIdentity(updatedZid)
                            }
                            self?.ivc?.performSegue(withIdentifier: "MFA_CODES_SEGUE", sender: mfaEnrollment.recoveryCodes)
                        }
                    }
                } else {
                    zLog.info("Setup MFA cancelled")
                    zid.mfaEnabled = false
                    zid.mfaVerified = false
                    if let updatedZid = self?.ivc?.tvc?.zidStore.update(zid, [.Mfa]) {
                        self?.ivc?.tvc?.zids.updateIdentity(updatedZid)
                    }
                    self?.toggleMfa(false)
                }
                vc.dismiss(animated: true)
            }
            self.window?.rootViewController?.present(vc, animated: true)
        }
    }
    
    @IBAction func onMfaToggle(_ sender: Any) {
        guard let zid = ivc?.zid else {
            zLog.error("Invalid identity")
            mfaSwitch.isOn = !mfaSwitch.isOn
            return
        }
        
        if mfaSwitch.isOn {
            enableMfa(zid)
        } else {
            // only prompt for code if enrollment is verified, else just send empty string
            if !zid.isMfaVerified {
                disableMfa(zid, "")
            } else {
                let sb = UIStoryboard.init(name: "Main", bundle: Bundle.main)
                if let vc = sb.instantiateViewController(withIdentifier: "MFA_CODE_VC") as? MfaCodeViewController {
                    vc.completionHandler = { [weak self] code in
                        if let code = code {
                            self?.disableMfa(zid, code)
                        } else { // cancel
                            DispatchQueue.main.async {
                                self?.ivc?.tableView.reloadData()
                            }
                        }
                        vc.dismiss(animated: true)
                    }
                    self.window?.rootViewController?.present(vc, animated: true)
                }
            }
        }
    }
    
    func enableMfa(_ zid:ZitiIdentity) {
        let msg = IpcMfaEnrollRequestMessage(zid.id)
        TunnelMgr.shared.ipcClient.sendToAppex(msg) { respMsg, zErr in
            DispatchQueue.main.async {
                guard zErr == nil else {
                    self.ivc?.dialogAlert("Error sending provider message to enable MFA", zErr!.localizedDescription)
                    self.toggleMfa(false)
                    return
                }
                guard let enrollResp = respMsg as? IpcMfaEnrollResponseMessage,
                    let mfaEnrollment = enrollResp.mfaEnrollment else {
                    self.ivc?.dialogAlert("IPC Error", "Unable to parse enrollment response message")
                    self.toggleMfa(false)
                    return
                }

                zid.mfaEnabled = true
                zid.mfaPending = true
                zid.mfaVerified = mfaEnrollment.isVerified
                if let zidStore = self.ivc?.tvc?.zidStore {
                    self.ivc?.zid = zidStore.update(zid, [.Mfa])
                    self.ivc?.tvc?.zids.updateIdentity(zid)
                }
                self.ivc?.tableView.reloadData()
                self.ivc?.tvc?.tableView.reloadData()

                if !zid.isMfaVerified {
                    self.mfaVerify(mfaEnrollment)
                }
            }
        }
    }
    
    func disableMfa(_ zid:ZitiIdentity, _ code:String) {
        let msg = IpcMfaRemoveRequestMessage(zid.id, code)
        TunnelMgr.shared.ipcClient.sendToAppex(msg) { respMsg, zErr in
            DispatchQueue.main.async {
                guard zErr == nil else {
                    self.ivc?.dialogAlert("Error sending provider message to disable MFA", zErr!.localizedDescription)
                    self.toggleMfa(true)
                    return
                }
                guard let removeResp = respMsg as? IpcMfaStatusResponseMessage,
                      let status = removeResp.status else {
                    self.ivc?.dialogAlert("IPC Error", "Unable to parse MFA removal response message")
                    self.toggleMfa(true)
                    return
                }

                if status != Ziti.ZITI_OK {
                    self.ivc?.dialogAlert("MFA Removal Error",
                                     "Status code: \(status)\nDescription: \(Ziti.zitiErrorString(status: status))")
                    self.toggleMfa(true)
                } else {
                    zLog.info("MFA removed for \(zid.name):\(zid.id)")
                    zid.mfaEnabled = false
                    if let zidStore = self.ivc?.tvc?.zidStore {
                        self.ivc?.zid = zidStore.update(zid, [.Mfa])
                        self.ivc?.tvc?.zids.updateIdentity(zid)
                    }
                    self.ivc?.tableView.reloadData()
                    self.ivc?.tvc?.tableView.reloadData()
                }
            }
        }
    }
}

class IdentityViewController: UITableViewController, MFMailComposeViewControllerDelegate {
    
    weak var tvc:TableViewController?
    /// The service screen open from this one, if any
    weak var serviceVc:ServiceViewController?
    var zid:ZitiIdentity?

    override func viewDidLoad() {
        super.viewDidLoad()
    }
    
    func dialogAlert(_ msg:String, _ text:String? = nil) {
        let alert = UIAlertController(
            title: msg,
            message: text,
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(
            title: NSLocalizedString("OK", comment: "Default action"),
            style: .default))
        self.present(alert, animated: true, completion: nil)
    }
    
    func onEnabledValueChanged(_ enabled:Bool) {
        if let zid = self.zid {
            zid.enabled = enabled
            self.zid = tvc?.zidStore.update(zid, [.Enabled])
            // the identity changed in place, which doesn't set the list the report follows
            StatusSummary.reportChanged()
            tableView.reloadData()
            tvc?.tunnelMgr.sendEnabledMessage(zid) { code in
                zLog.info("Completion response for Set Enabled \(zid.isEnabled) for \(zid.name):\(zid.id), with code \(code)")
            }
            tvc?.tableView.reloadData()
        }
    }
    
    func onForgetIdentity() {
        let alert = UIAlertController(
            title:"Are you sure?",
            message: "Deleting identity \(zid?.name ?? "") cannot be undone.",
            preferredStyle: .alert)
        
        alert.addAction(UIAlertAction(
            title: NSLocalizedString("OK", comment: "Default action"),
            style: .default,
            handler: { _ in
                if let zid = self.zid {
                    // the configuration may have changed while this was showing
                    self.tvc?.applyManagedConfig()
                    if let config = self.tvc?.managedConfig, !config.canRemove(zid) {
                        self.dialogAlert("Unable to remove identity", ManagedConfig.removeDisabledMessage)
                        return
                    }
                    if let error = self.tvc?.zidStore.remove(zid) {
                        // still on disk, so it stays listed and the tunnel keeps running it
                        self.dialogAlert("Unable to remove identity", error.localizedDescription)
                        return
                    }
                    // by id: a change report may have replaced the listed copy since this screen opened
                    if let indx = self.tvc?.zids.firstIndex(where: { $0.id == zid.id }) {
                        self.tvc?.zids.remove(at: indx)
                    }
                    self.tvc?.tunnelMgr.restartTunnel()
                }
                self.navigationController?.popViewController(animated: true)
                self.tvc?.tableView.reloadData()
        }))
        
        alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Cancel"), style: .cancel))
        present(alert, animated: true, completion: nil)
    }
    
    // Spinner management
    private var enrollmentSpinner: SpinnerViewController?

    private func showSpinner() {
        guard enrollmentSpinner == nil else { return }
        let spinner = SpinnerViewController()
        addChild(spinner)
        spinner.view.frame = view.frame
        view.addSubview(spinner.view)
        spinner.didMove(toParent: self)
        enrollmentSpinner = spinner
    }

    private func hideSpinner() {
        guard let spinner = enrollmentSpinner else { return }
        spinner.willMove(toParent: nil)
        spinner.view.removeFromSuperview()
        spinner.removeFromParent()
        enrollmentSpinner = nil
    }

    // Background task to keep the app alive during OIDC browser auth.
    // Without this, iOS may suspend the app while Safari is in the foreground,
    // freezing the local HTTP callback server used by the SDK's OIDC flow.
    private var enrollmentBackgroundTask: UIBackgroundTaskIdentifier = .invalid

    private func beginEnrollmentBackgroundTask() {
        endEnrollmentBackgroundTask()
        enrollmentBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "ZitiEnrollment") { [weak self] in
            zLog.warn("Enrollment background task expired")
            self?.endEnrollmentBackgroundTask()
        }
    }

    private func endEnrollmentBackgroundTask() {
        if enrollmentBackgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(enrollmentBackgroundTask)
            enrollmentBackgroundTask = .invalid
        }
    }

    /// Without a hint, the organization's provider and type for the identity's network, if it has set them
    func onEnroll(_ hint:Enrollment.Hint? = nil) {
        guard let zid = self.zid else { return }
        tvc?.applyManagedConfig()
        if let config = tvc?.managedConfig, !config.canEnroll(zid) {
            dialogAlert("Unable to enroll \(zid.name)", SharedRestrictions.addDisabledMessage)
            return
        }
        let hint = hint ?? tvc?.managedConfig?.hint(for: zid) ?? Enrollment.Hint()
        guard let presentedItemURL = self.tvc?.zidStore.presentedItemURL else {
            dialogAlert("Unable to enroll \(zid.name)", "Unable to access group container")
            return
        }

        showSpinner()
        tvc?.enrollingIds.append(zid)

        let jwtFile = presentedItemURL.appendingPathComponent("\(zid.id).jwt", isDirectory: false).path
        // the manager is taken now, so the policy can't turn unknown during the sign-in; without the list there's none
        // to ask: unknown, not unrestricted
        let policy:() -> Enrollment.Policy = { [tunnelMgr = tvc?.tunnelMgr] in tunnelMgr?.enrollmentPolicy ?? .unknown }
        Enrollment(zid, ui: self, hint: hint, policy: policy).start(jwtFile: jwtFile) { result in
            self.hideSpinner()
            self.tvc?.enrollingIds.removeAll { $0 === zid }
            switch result {
            case .enrolled(let zidResp, let enrollTo):
                self.handleEnrollmentSuccess(zidResp: zidResp, enrollTo: enrollTo)
            case .failed(let msg):
                _ = self.tvc?.zidStore.store(zid)
                self.tableView.reloadData()
                self.tvc?.tableView.reloadData()
                self.dialogAlert("Unable to enroll \(zid.name)", msg)
            case .cancelled:
                break
            case .refused(let msg):
                // removing it also forgets anything stored under its temporary id; the list drops it when the store reports the removal
                if let error = self.tvc?.zidStore.remove(zid) {
                    zLog.error("Unable to remove refused identity \(zid.name): \(error.localizedDescription)")
                }
                let alert = UIAlertController(title: "Unable to enroll \(zid.name)", message: msg,
                                              preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "Default action"), style: .default) { _ in
                    self.navigationController?.popViewController(animated: true)
                })
                self.present(alert, animated: true, completion: nil)
            }
        }
    }

    private func handleEnrollmentSuccess(zidResp: CZiti.ZitiIdentity, enrollTo: ZitiIdentity.EnrollTo) {
        guard let zid = self.zid, let zidStore = tvc?.zidStore else { return }
        let tempId = zid.id
        let idChanged = zid.applyEnrollmentResponse(zidResp, enrollTo: enrollTo, zidStore: zidStore)

        if !idChanged {
            self.zid = zidStore.update(zid, [.Enabled, .Enrolled, .CZitiIdentity, .EnrollTo, .EnrollProvider, .Mfa])
            // the identity changed in place, which doesn't set the list the report follows
            StatusSummary.reportChanged()
        } else if let indx = tvc?.zids.firstIndex(where: { $0.id == tempId }) {
            tvc?.zids[indx] = zid
        }

        tableView.reloadData()
        tvc?.tableView.reloadData()
        tvc?.tunnelMgr.restartTunnel()
    }
    
    func doMfaAuth() {
        guard let zid = self.zid else { return }
        
        let sb = UIStoryboard.init(name: "Main", bundle: Bundle.main)
        if let vc = sb.instantiateViewController(withIdentifier: "MFA_CODE_VC") as? MfaCodeViewController {
            vc.completionHandler = { [weak self] code in
                if let code = code {
                    let msg = IpcMfaAuthQueryResponseMessage(zid.id, code)
                    TunnelMgr.shared.ipcClient.sendToAppex(msg) { respMsg, zErr in
                        DispatchQueue.main.async {
                            guard zErr == nil else {
                                self?.dialogAlert("Error sending provider message to auth MFA", zErr!.localizedDescription)
                                return
                            }
                            guard let statusMsg = respMsg as? IpcMfaStatusResponseMessage,
                                  let status = statusMsg.status else {
                                self?.dialogAlert("IPC Error", "Unable to parse auth response message")
                                return
                            }
                            guard status == Ziti.ZITI_OK else {
                                self?.dialogAlert("MFA Auth Error", Ziti.zitiErrorString(status: status))
                                return
                            }

                            // Success!
                            zid.lastMfaAuth = Date()
                            zid.mfaPending = false
                            if let updatedZid = self?.tvc?.zidStore.update(zid, [.Mfa]) {
                                self?.tvc?.zids.updateIdentity(updatedZid)
                            }
                            self?.tableView.reloadData()
                        }
                    }
                } else { // cancel
                    DispatchQueue.main.async {
                        self?.tableView.reloadData()
                    }
                }
                vc.dismiss(animated: true)
            }
            self.present(vc, animated: true)
        }
    }
    
    func doMfaEnroll() {
        guard let zid = self.zid else { return }

        let msg = IpcMfaEnrollRequestMessage(zid.id)
        TunnelMgr.shared.ipcClient.sendToAppex(msg) { respMsg, zErr in
            DispatchQueue.main.async {
                guard zErr == nil else {
                    self.dialogAlert("Error sending provider message to enable MFA", zErr!.localizedDescription)
                    return
                }
                guard let enrollResp = respMsg as? IpcMfaEnrollResponseMessage,
                    let mfaEnrollment = enrollResp.mfaEnrollment else {
                    self.dialogAlert("IPC Error", "Unable to parse enrollment response message")
                    return
                }

                zid.mfaEnabled = true
                zid.mfaPending = true
                zid.mfaVerified = mfaEnrollment.isVerified
                if let zidStore = self.tvc?.zidStore {
                    self.zid = zidStore.update(zid, [.Mfa])
                    self.tvc?.zids.updateIdentity(zid)
                }
                self.tableView.reloadData()
                self.tvc?.tableView.reloadData()

                guard !zid.isMfaVerified,
                      let provisioningUrl = mfaEnrollment.provisioningUrl else { return }
                zLog.info("MFA provisioningUrl: \(provisioningUrl)")

                let sb = UIStoryboard.init(name: "Main", bundle: Bundle.main)
                if let vc = sb.instantiateViewController(withIdentifier: "MFA_VERIFY_VC") as? MfaVerifyViewController {
                    vc.provisioningUrl = provisioningUrl
                    vc.completionHandler = { [weak self] code in
                        if let code = code {
                            let msg = IpcMfaVerifyRequestMessage(zid.id, code)
                            TunnelMgr.shared.ipcClient.sendToAppex(msg) { respMsg, zErr in
                                DispatchQueue.main.async {
                                    guard zErr == nil else {
                                        self?.dialogAlert("Error sending provider message to verify MFA", zErr!.localizedDescription)
                                        zid.mfaEnabled = false
                                        zid.mfaVerified = false
                                        if let updatedZid = self?.tvc?.zidStore.update(zid, [.Mfa]) {
                                            self?.tvc?.zids.updateIdentity(updatedZid)
                                        }
                                        self?.tableView.reloadData()
                                        self?.tvc?.tableView.reloadData()
                                        return
                                    }
                                    guard let statusMsg = respMsg as? IpcMfaStatusResponseMessage,
                                          let status = statusMsg.status else {
                                        self?.dialogAlert("IPC Error", "Unable to parse verification response message")
                                        zid.mfaEnabled = false
                                        zid.mfaVerified = false
                                        if let updatedZid = self?.tvc?.zidStore.update(zid, [.Mfa]) {
                                            self?.tvc?.zids.updateIdentity(updatedZid)
                                        }
                                        self?.tableView.reloadData()
                                        self?.tvc?.tableView.reloadData()
                                        return
                                    }
                                    guard status == Ziti.ZITI_OK else {
                                        self?.dialogAlert("MFA Verification Error", Ziti.zitiErrorString(status: status))
                                        zid.mfaEnabled = false
                                        zid.mfaVerified = false
                                        if let updatedZid = self?.tvc?.zidStore.update(zid, [.Mfa]) {
                                            self?.tvc?.zids.updateIdentity(updatedZid)
                                        }
                                        self?.tableView.reloadData()
                                        self?.tvc?.tableView.reloadData()
                                        return
                                    }
                                    // Success!
                                    zid.mfaVerified = true
                                    zid.mfaPending = false
                                    zid.lastMfaAuth = Date()
                                    if let updatedZid = self?.tvc?.zidStore.update(zid, [.Mfa]) {
                                        self?.tvc?.zids.updateIdentity(updatedZid)
                                    }
                                    self?.performSegue(withIdentifier: "MFA_CODES_SEGUE", sender: mfaEnrollment.recoveryCodes)
                                }
                            }
                        } else {
                            zLog.info("Setup MFA cancelled")
                            zid.mfaEnabled = false
                            zid.mfaVerified = false
                            if let updatedZid = self?.tvc?.zidStore.update(zid, [.Mfa]) {
                                self?.tvc?.zids.updateIdentity(updatedZid)
                            }
                            self?.tableView.reloadData()
                            self?.tvc?.tableView.reloadData()
                        }
                        vc.dismiss(animated: true)
                    }
                    self.present(vc, animated: true)
                }
            }
        }
    }

    func doExtAuth() {
        guard let zid = self.zid else { return }
        guard let providers = zid.jwtProviders, !providers.isEmpty else {
            self.dialogAlert("No JWT Providers", "The identity \(zid.name) has no associated JWT providers")
            return
        }
        
        if let provider = zid.defaultJWTProvider {
            let msg = IpcExternalAuthRequestMessage(zid.id, provider.name)
            TunnelMgr.shared.ipcClient.sendToAppex(msg) { respMsg, zErr in
                DispatchQueue.main.async {
                    guard zErr == nil else {
                        self.dialogAlert("Error sending provider message to auth idp", zErr!.localizedDescription)
                        return
                    }
                    guard let statusMsg = respMsg as? IpcExternalAuthResponseMessage,
                          let urlString = statusMsg.url,
                          let url = URL(string: urlString) else {
                        self.dialogAlert("IPC Error", "Unable to parse auth response message")
                        return
                    }
                    zid.useJWTProvider(provider)
                    _ = self.tvc?.zidStore.update(zid, [.SelectedJWTProvider, .EnrollProvider])
                    
                    UIApplication.shared.open(url) { (success) in
                        if !success {
                            self.dialogAlert("Unable to open authentication URL \(urlString). Please copy and paste into your browser.")
                            return
                        }
                    }
                }
            }
        } else {
            self.dialogAlert("Authentication provider not selected", "Please select an authentication provider from the list")
            return
        }
    }

    func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
        controller.dismiss(animated: true)
    }

    // MARK: - Table view data source

    override func numberOfSections(in tableView: UITableView) -> Int {
        return 5
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        var nRows = 1
        if section == 1 {
            // authNow button
            if let zid = self.zid {
                let tStatus = TunnelMgr.shared.status
                if zid.isEnabled && (zid.isMfaEnabled || zid.isExtAuthEnabled) && (tStatus == .connecting || tStatus == .connected) {
                    nRows += 1
                    
                    // codes and newCode buttons
                    if zid.isMfaEnabled && !zid.isMfaPending {
                        nRows += 2
                    }
                }
            }
        } else if section == 2 {
            nRows = 5
        } else if section == 3 {
            if zid?.isEnrolled ?? false {
                nRows = zid?.services.count ?? 0
            } else {
                nRows = 1
            }
        } else if section == 4 {
            // forget
            if let zid = zid, !(tvc?.managedConfig?.canRemove(zid) ?? true) {
                nRows = 0
            }
        }
        return nRows
    }
    
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        if section == 3 && zid?.services.count ?? 0 > 0 && zid?.isEnrolled ?? false {
            return "Services"
        }
        return nil
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        var cell:UITableViewCell?
            
        if indexPath.section == 0 {
            cell = tableView.dequeueReusableCell(withIdentifier: "IDENTITY_ENABLED_CELL", for: indexPath)
            if let ivCell = cell as? IdentityEnabledCell {
                ivCell.ivc = self
                ivCell.switch.isOn = zid?.isEnabled ?? false
                ivCell.switch.isEnabled = zid.map { $0.isEnrolled && !(tvc?.tunnelMgr.isBlocked($0) ?? false) } ?? false
                ivCell.label.isEnabled = ivCell.switch.isEnabled
            }
        } else if indexPath.section == 1 {
            if indexPath.row == 0 {
                cell = tableView.dequeueReusableCell(withIdentifier: "MFA_CELL", for: indexPath)
                if let mfaEnabledCell = cell as? MfaEnabledCell {
                    mfaEnabledCell.ivc = self
                    mfaEnabledCell.refresh()
                }
            } else if indexPath.row == 1 {
                cell = tableView.dequeueReusableCell(withIdentifier: "MFA_AUTH_NOW_CELL", for: indexPath)
                if let mfaAuthNowCell = cell as? MfaAuthNowCell {
                    if let zid = zid {
                        mfaAuthNowCell.updateFor(zid)
                    }
                    mfaAuthNowCell.ivc = self
                }
            } else if indexPath.row == 2 {
                cell = tableView.dequeueReusableCell(withIdentifier: "MFA_RECOVERY_CODES_CELL", for: indexPath)
                if let mfaCodesCell = cell as? MfaCodesCell {
                    mfaCodesCell.ivc = self
                }
            } else if indexPath.row == 3 {
                cell = tableView.dequeueReusableCell(withIdentifier: "MFA_NEW_RECOVERY_CODES_CELL", for: indexPath)
                if let mfaNewCodesCell = cell as? MfaNewCodesCell {
                    mfaNewCodesCell.ivc = self
                }
            }
        } else if indexPath.section == 2 {
            cell = tableView.dequeueReusableCell(withIdentifier: "IDENTITY_VALUE_CELL", for: indexPath)
            if indexPath.row == 0 {
                cell?.textLabel?.text = "Name"
                cell?.detailTextLabel?.text = zid?.name
            } else if indexPath.row == 1 {
                cell?.textLabel?.text = "Network"
                cell?.detailTextLabel?.text = zid?.networkDisplay
            } else if indexPath.row == 2 {
                cell?.textLabel?.text = "Version"
                cell?.detailTextLabel?.text = zid?.controllerVersion ?? "unknown"
            } else if indexPath.row == 3 {
                cell?.textLabel?.text = "Status"
                let cs = zid?.edgeStatus ?? ZitiIdentity.EdgeStatus(0, status:.None)
                var csStr = ""
                if zid?.isEnrolled ?? false == false {
                    csStr = "None"
                } else if cs.status == .PartiallyAvailable {
                    csStr = "Partially Available"
                } else {
                    csStr = cs.status.rawValue
                }
                //csStr += " (as of \(DateFormatter().timeSince(cs.lastContactAt)))"
                cell?.detailTextLabel?.text = csStr
            } else {
                cell?.textLabel?.text = "Enrollment Status"
                if let zid = zid, tvc?.tunnelMgr.isBlocked(zid) ?? false {
                    cell?.detailTextLabel?.text = CABundlePolicy.blockedStatus
                } else {
                    cell?.detailTextLabel?.text = zid?.enrollmentStatusDisplay ?? ""
                }
            }
        } else if indexPath.section == 3 {
            if let zid = zid, zid.isEnrolled {
                cell = tableView.dequeueReusableCell(withIdentifier: "IDENTITY_SERVICE_CELL", for: indexPath)
                cell?.textLabel?.text = zid.services[indexPath.row].name
                
                var protoStr = ""
                if let protos = zid.services[indexPath.row].protocols {
                    protoStr = "\(protos)"
                }
                let typeStr = zid.services[indexPath.row].typeDescription(interceptOnly: tvc?.tunnelMgr.interceptOnly ?? false)
                cell?.detailTextLabel?.text = "[\(typeStr)][\(protoStr)]:\(zid.services[indexPath.row].addresses ?? ""):[\(zid.services[indexPath.row].portRanges ?? "-1")] "
                
                let tunnelStatus = tvc?.tunnelMgr.status ?? .disconnected
                let edgeStatus = zid.edgeStatus?.status ?? .Unavailable
                var imageName:String = "StatusNone"
                
                if tunnelStatus == .connected, edgeStatus != .Unavailable,
                   zid.isEnrolled == true, zid.isEnabled == true, let svcStatus = zid.services[indexPath.row].status {
                    
                    switch svcStatus.status {
                    case .Available: imageName = "StatusAvailable"
                    case .PartiallyAvailable: imageName = "StatusPartiallyAvailable"
                    case .Unavailable: imageName = "StatusUnavailable"
                    default: imageName = "StatusNone"
                    }
                }
                cell?.imageView?.image = UIImage(named: imageName)
            } else {
                cell = tableView.dequeueReusableCell(withIdentifier: "IDENTITY_ENROLL_CELL", for: indexPath)
                if let ivCell = cell as? EnrollIdentityCell { ivCell.ivc = self }
            }
        } else {
            cell = tableView.dequeueReusableCell(withIdentifier: "IDENTITY_FORGET_CELL", for: indexPath)
            if let ivCell = cell as? ForgetIdentityCell { ivCell.ivc = self }
        }
        return cell! // Don't let this happen!
    }
    
    override func prepare(for segue: UIStoryboardSegue, sender: Any?) {
        if let svcVc = segue.destination as? ServiceViewController {
            serviceVc = svcVc
            if let ip = tableView.indexPathForSelectedRow, ip.section == 3 {
                svcVc.svc = zid?.services[ip.row]
            }
        } else if let codeVc = segue.destination as? MfaCodesViewController {
            codeVc.zid = self.zid
            if let codes = sender as? [String] {
                codeVc.codes = codes
            }
        }
    }
}

extension IdentityViewController: EnrollmentUI {
    func chooseEnrollTo(_ zid: ZitiIdentity, _ completion: @escaping (ZitiIdentity.EnrollTo?) -> Void) {
        hideSpinner()
        let alert = UIAlertController(title: "Select Enrollment Type",
                                      message: "Device Certificate: permanent, tied to this device\n\nUser Session: requires periodic login, tied to user account",
                                      preferredStyle: .alert)

        alert.addAction(UIAlertAction(title: "Device Certificate", style: .default) { _ in
            self.showSpinner()
            completion(.cert)
        })
        alert.addAction(UIAlertAction(title: "User Session", style: .default) { _ in
            self.showSpinner()
            completion(.token)
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in
            completion(nil)
        })
        self.present(alert, animated: true, completion: nil)
    }

    func chooseProvider(_ zid: ZitiIdentity, _ names: [String], _ completion: @escaping (String?) -> Void) {
        hideSpinner()
        let alert = UIAlertController(title: "Select Provider",
                                      message: "Select authentication provider",
                                      preferredStyle: .actionSheet)
        for name in names {
            alert.addAction(UIAlertAction(title: name, style: .default) { _ in
                self.showSpinner()
                completion(name)
            })
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in
            completion(nil)
        })
        // action sheets need an anchor on iPad
        if let popover = alert.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        self.present(alert, animated: true, completion: nil)
    }

    func confirmBasicEnroll(_ info: (title: String, detail: String, action: String), _ completion: @escaping (Bool) -> Void) {
        hideSpinner()
        let alert = UIAlertController(title: info.title, message: info.detail, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: info.action, style: .default) { _ in
            self.showSpinner()
            completion(true)
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in
            completion(false)
        })
        self.present(alert, animated: true, completion: nil)
    }

    func openAuthURL(_ url: URL, _ completion: @escaping (Bool) -> Void) {
        beginEnrollmentBackgroundTask()
        UIApplication.shared.open(url) { success in
            if !success {
                self.endEnrollmentBackgroundTask()
            }
            completion(success)
        }
    }

    func authFinished() {
        endEnrollmentBackgroundTask()
    }

    func mfaSetup(_ zid: ZitiIdentity, _ provisioningUrl: String, _ error: String?, _ submit: @escaping (String?) -> Void) {
        if let error = error {
            dialogAlert("Invalid MFA Code", error)
        }
        let sb = UIStoryboard.init(name: "Main", bundle: Bundle.main)
        guard let vc = sb.instantiateViewController(withIdentifier: "MFA_VERIFY_VC") as? MfaVerifyViewController else {
            submit(nil)
            return
        }
        vc.provisioningUrl = provisioningUrl
        vc.completionHandler = { code in
            submit(code)
            vc.dismiss(animated: true)
        }
        self.present(vc, animated: true)
    }

    func mfaCode(_ zid: ZitiIdentity, _ error: String?, _ submit: @escaping (String?) -> Void) {
        if let error = error {
            dialogAlert("Invalid MFA Code", error)
        }
        let sb = UIStoryboard.init(name: "Main", bundle: Bundle.main)
        guard let vc = sb.instantiateViewController(withIdentifier: "MFA_CODE_VC") as? MfaCodeViewController else {
            submit(nil)
            return
        }
        vc.completionHandler = { code in
            submit(code)
            vc.dismiss(animated: true)
        }
        self.present(vc, animated: true)
    }

    func showError(_ msg: String) {
        dialogAlert(msg)
    }
}

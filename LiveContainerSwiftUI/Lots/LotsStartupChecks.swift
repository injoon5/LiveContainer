//
//  LotsStartupChecks.swift
//  Lots: port of LCTabView's `.task` startup checks (docs/design/library.md §1.4). Same UserDefaults
//  keys, same logic, same LC copy. Each function names its LCTabView origin so upstream syncs can diff
//  them: when Views/LCTabView.swift changes upstream, re-check this file.
//

import UIKit

@MainActor
enum LotsStartupChecks {
    /// Set by closeDuplicatedWindow, read by the scene-disconnect observer (LCTabView.shouldToggleMainWindowOpen).
    private static var shouldToggleMainWindowOpen = false
    private static var disconnectObserver: NSObjectProtocol?

    /// Runs the six checks in LCTabView's order. The last launch error is shown in a sheet; the other
    /// findings are shown one after another with LC's error alert.
    static func run(from vc: UIViewController) {
        closeDuplicatedWindow(from: vc)
        let lastLaunchError = checkLastLaunchError()
        var errors: [String] = []
        if let e = checkTeamId() { errors.append(e) }
        if let e = checkAndSaveBundleId() { errors.append(e) }
        if let e = checkGetTaskAllow() { errors.append(e) }
        if let e = checkPrivateContainerBookmark() { errors.append(e) }

        if let lastLaunchError {
            LotsLaunchErrorViewController.present(errorText: lastLaunchError, from: vc) {
                presentErrors(errors, from: vc)
            }
        } else {
            presentErrors(errors, from: vc)
        }
    }

    /// LC's error alert (lc.common.error, OK, Copy), one at a time. LCTabView showed only the last one.
    private static func presentErrors(_ errors: [String], from vc: UIViewController) {
        guard let message = errors.first else { return }
        let rest = Array(errors.dropFirst())
        let alert = UIAlertController(title: "lc.common.error".loc, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "lc.common.ok".loc, style: .default) { _ in
            presentErrors(rest, from: vc)
        })
        alert.addAction(UIAlertAction(title: "lc.common.copy".loc, style: .default) { _ in
            UIPasteboard.general.string = message
            presentErrors(rest, from: vc)
        })
        var top: UIViewController = vc
        while let presented = top.presentedViewController { top = presented }
        top.present(alert, animated: true)
    }

    // MARK: Ported checks

    /// Port of LCTabView.closeDuplicatedWindow, plus its `.onReceive(UIScene.didDisconnectNotification)`.
    /// Uses `view.window?.windowScene?.session` in place of `sceneDelegate.window?.windowScene?.session`.
    static func closeDuplicatedWindow(from vc: UIViewController) {
        let scene = vc.view.window?.windowScene
        if let session = scene?.session, DataManager.shared.model.mainWindowOpened {
            UIApplication.shared.requestSceneSessionDestruction(session, options: nil) { e in
                print(e)
            }
        } else {
            shouldToggleMainWindowOpen = true
        }
        DataManager.shared.model.mainWindowOpened = true

        guard disconnectObserver == nil else { return }
        disconnectObserver = NotificationCenter.default.addObserver(
            forName: UIScene.didDisconnectNotification, object: nil, queue: .main
        ) { [weak scene] note in
            Task { @MainActor in
                if let scene1 = scene, let scene2 = note.object as? UIWindowScene, scene1 == scene2,
                   shouldToggleMainWindowOpen {
                    DataManager.shared.model.mainWindowOpened = false
                }
            }
        }
    }

    /// Port of LCTabView.checkLastLaunchError. Returns the error text to show in the sheet.
    static func checkLastLaunchError() -> String? {
        var errorStr = UserDefaults.standard.string(forKey: "error")

        if errorStr == nil && UserDefaults.standard.bool(forKey: "SigningInProgress") {
            errorStr = "lc.signer.crashDuringSignErr".loc
            UserDefaults.standard.removeObject(forKey: "SigningInProgress")
        }

        guard let errorStr else {
            return nil
        }
        UserDefaults.standard.removeObject(forKey: "error")
        return errorStr
    }

    /// Port of LCTabView.checkTeamId. Returns an error message, or nil.
    static func checkTeamId() -> String? {
        if let certificateTeamId = UserDefaults.standard.string(forKey: "LCCertificateTeamId") {
            if DataManager.shared.model.multiLCStatus != 2 {
                return nil
            }

            guard let primaryLCTeamId = Bundle.main.infoDictionary?["PrimaryLiveContainerTeamId"] as? String else {
                print("Unable to find PrimaryLiveContainerTeamId")
                return nil
            }
            if certificateTeamId != primaryLCTeamId {
                return "lc.settings.multiLC.teamIdMismatch".loc
            }
            return nil
        }

        guard let currentTeamId = LCSharedUtils.teamIdentifier() else {
            print("Failed to determine team id.")
            return nil
        }

        if DataManager.shared.model.multiLCStatus == 2 {
            guard let primaryLCTeamId = Bundle.main.infoDictionary?["PrimaryLiveContainerTeamId"] as? String else {
                print("Unable to find PrimaryLiveContainerTeamId")
                return nil
            }
            if currentTeamId != primaryLCTeamId {
                return "lc.settings.multiLC.teamIdMismatch".loc
            }
        }
        UserDefaults.standard.set(currentTeamId, forKey: "LCCertificateTeamId")
        return nil
    }

    /// Port of LCTabView.checkAndSaveBundleId. Returns an error message, or nil.
    static func checkAndSaveBundleId() -> String? {
        if DataManager.shared.model.multiLCStatus == 2 {
            let scheme = UserDefaults.lcAppUrlScheme() ?? ""
            LCUtils.appGroupUserDefault.set(Bundle.main.bundleIdentifier, forKey: "LCBundleID.\(scheme)")
        }

        if UserDefaults.standard.bool(forKey: "LCBundleIdChecked") {
            return nil
        }

        let task = SecTaskCreateFromSelf(nil)
        guard let value = SecTaskCopyValueForEntitlement(task, "application-identifier" as CFString, nil),
              let appIdentifier = value.takeRetainedValue() as? String else {
            return "Unable to determine application-identifier"
        }

        guard let bundleId = Bundle.main.bundleIdentifier else {
            return nil
        }

        var correctBundleId = ""
        if appIdentifier.count > 11 {
            let startIndex = appIdentifier.index(appIdentifier.startIndex, offsetBy: 11)
            correctBundleId = String(appIdentifier[startIndex...])
        }

        var error: String? = nil
        if bundleId != correctBundleId {
            error = "lc.settings.bundleIdMismatch %@ %@".localizeWithFormat(bundleId, correctBundleId)
        }
        UserDefaults.standard.set(true, forKey: "LCBundleIdChecked")
        return error
    }

    /// Port of LCTabView.checkGetTaskAllow. Returns an error message, or nil.
    static func checkGetTaskAllow() -> String? {
        let task = SecTaskCreateFromSelf(nil)
        guard let value = SecTaskCopyValueForEntitlement(task, "get-task-allow" as CFString, nil),
              (value.takeRetainedValue() as? NSNumber)?.boolValue ?? false else {
            return "lc.settings.notDevCert".loc
        }
        return nil
    }

    /// Port of LCTabView.checkPrivateContainerBookmark. Returns an error message, or nil.
    static func checkPrivateContainerBookmark() -> String? {
        if DataManager.shared.model.multiLCStatus == 2 {
            return nil
        }
        if LCUtils.appGroupUserDefault.object(forKey: "LCLaunchExtensionPrivateDocBookmark") != nil {
            return nil
        }

        guard let bookmark = LCUtils.bookmark(for: LCPath.docPath) else {
            return "Failed to create bookmark for Documents folder?"
        }
        LCUtils.appGroupUserDefault.set(bookmark, forKey: "LCLaunchExtensionPrivateDocBookmark")
        return nil
    }
}

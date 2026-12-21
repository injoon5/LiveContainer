//
//  LotsAppActions.swift
//  App actions shared by the Library, deep links and context menus (docs/design/library.md §3).
//  Also the LCAppModelDelegate for every model (§3.6).
//
//  FROZEN INTERFACE (BOARD.md Contracts). Keep every signature.
//

import UIKit
import SwiftUI
import Combine
import SafariServices

@MainActor
final class LotsAppActions: LCAppModelDelegate {
    static let shared = LotsAppActions()

    /// Set by LotsRootViewController. Alerts and sheets present from its top-most presented controller.
    weak var root: UIViewController?

    /// The App settings sheet, so `closeNavigationView()` can dismiss it.
    private weak var settingsSheet: UIViewController?
    private var modelObservers: Set<AnyCancellable> = []

    /// Where alerts and sheets present from: the root's top-most presented controller.
    var presenter: UIViewController? {
        var top = root
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }

    /// Sets this object as the delegate of every installed model, now and whenever the lists change
    /// (LCAppListView does this in its onAppear; Lots never shows that view). Called by the root.
    func startObservingModels() {
        guard modelObservers.isEmpty else { return }
        let shared = DataManager.shared.model
        shared.$apps.sink { [weak self] apps in self?.adopt(apps) }.store(in: &modelObservers)
        shared.$hiddenApps.sink { [weak self] apps in self?.adopt(apps) }.store(in: &modelObservers)
    }

    private func adopt(_ models: [LCAppModel]) {
        for model in models where !(model.delegate is LotsAppActions) {
            model.delegate = self
        }
    }

    // MARK: Open (§3.1)

    /// §3.1: checks the lock, multitask state, then runs the app's selected container.
    /// Port of LCAppBannerViewController.runButtonTapped + runApp(multitask:).
    func open(_ model: LCAppModel) {
        if #available(iOS 16.0, *),
           let currentDataFolder = model.uiSelectedContainer?.folderName,
           MultitaskManager.isUsing(container: currentDataFolder) {
            var found = false
            if #available(iOS 16.1, *) {
                found = MultitaskWindowManager.openExistingAppWindow(dataUUID: currentDataFolder)
            }
            if !found {
                found = MultitaskDockManager.shared.bringMultitaskViewToFront(uuid: currentDataFolder)
            }
            if found {
                return
            }
        }

        Task {
            guard await self.unlockIfNeeded(model.appInfo.isLocked) else { return }
            do {
                try await model.runApp()
            } catch {
                self.presenter?.showError(error.localizedDescription)
            }
        }
    }

    /// §1.3 `livecontainer-launch`: finds the app by relative bundle path in apps (then hiddenApps
    /// unless LCStrictHiding) and runs it. Shows alert A7 if nothing matches.
    /// Port of LCAppListView.launchAppWithBundleId (the builtinSideStore case is left out: Lots hides SideStore).
    func launch(relativeBundlePath: String, container: String?, urlStr: String?, forceJIT: Bool?) async {
        if relativeBundlePath.isEmpty {
            return
        }
        let shared = DataManager.shared.model
        var appFound: LCAppModel? = nil
        var isFoundAppLocked = false
        if let app = shared.apps.first(where: { $0.appInfo.relativeBundlePath == relativeBundlePath }) {
            appFound = app
            isFoundAppLocked = app.appInfo.isLocked
        }
        if appFound == nil && !LCUtils.appGroupUserDefault.bool(forKey: "LCStrictHiding"),
           let app = shared.hiddenApps.first(where: { $0.appInfo.relativeBundlePath == relativeBundlePath }) {
            appFound = app
            isFoundAppLocked = true
        }

        guard let appFound else {
            showAlert(title: LotsStrings.alertAppNotFoundTitle,
                      message: LotsStrings.alertAppNotFoundMessage(relativeBundlePath))
            return
        }
        guard await unlockIfNeeded(isFoundAppLocked) else { return }

        do {
            try await appFound.runApp(multitask: nil, containerFolderName: container, urlStr: urlStr, forceJIT: forceJIT)
        } catch {
            presenter?.showError(error.localizedDescription)
        }
    }

    /// Runs the installed app that handles `scheme`, passing it `urlStr`. Returns false when no app
    /// claims the scheme. Port of the non-http branch of LCAppListView.openWebView.
    func openURL(_ urlStr: String, scheme: String) async -> Bool {
        let shared = DataManager.shared.model
        var lists = [shared.apps]
        if shared.isHiddenAppUnlocked || !LCUtils.appGroupUserDefault.bool(forKey: "LCStrictHiding") {
            lists.append(shared.hiddenApps)
        }
        let appToLaunch = lists.joined().first { app in
            (app.appInfo.urlSchemes() as? [String] ?? []).contains(scheme)
        }
        guard let appToLaunch else { return false }
        guard await unlockIfNeeded(appToLaunch.appInfo.isLocked) else { return true }
        do {
            try await appToLaunch.runApp(urlStr: urlStr)
        } catch {
            presenter?.showError(error.localizedDescription)
        }
        return true
    }

    /// LC's lock check: Face ID / passcode unless hidden apps are already unlocked.
    private func unlockIfNeeded(_ locked: Bool) async -> Bool {
        guard locked && !DataManager.shared.model.isHiddenAppUnlocked else { return true }
        do {
            return try await LCUtils.authenticateUser()
        } catch {
            presenter?.showError(error.localizedDescription)
            return false
        }
    }

    // MARK: Add to Home Screen and App settings (§3.4)

    /// §3.4
    func addToHomeScreen(_ model: LCAppModel) {
        guard let profile = model.appInfo.generateWebClipConfig(withContainerId: model.uiSelectedContainer?.folderName,
                                                               iconStyle: .Original),
              let data = try? PropertyListSerialization.data(fromPropertyList: profile, format: .xml, options: 0),
              let url = URL(string: "data:application/x-apple-aspen-config;base64,\(data.base64EncodedString())") else {
            showAlert(title: LotsStrings.alertHomeScreenFailedTitle, message: LotsStrings.alertHomeScreenFailedMessage)
            return
        }
        presenter?.present(SFSafariViewController(url: url), animated: true)
    }

    /// §3.4: LCAppSettingsView in a NavigationStack sheet with Done.
    func showSettings(_ model: LCAppModel) {
        var host: UIHostingController<LotsAppSettingsHost>?
        let controller = UIHostingController(rootView: LotsAppSettingsHost(model: model, onDone: {
            host?.dismiss(animated: true)
        }))
        host = controller
        controller.modalPresentationStyle = .pageSheet
        controller.sheetPresentationController?.detents = [.large()]
        settingsSheet = controller
        presenter?.present(controller, animated: true)
    }

    // MARK: Delete (§3.5, with LC's keep-data choice)

    /// §3.5: confirmation (LC's keep-data choice), then uninstall and remove from the shared model.
    /// Port of LCAppBannerViewController.uninstall(). LC asks twice (uninstall? then delete data?);
    /// Lots asks once with both choices, per the user decision of 2026-12-21.
    func delete(_ model: LCAppModel) {
        guard !model.uiIsShared, let presenter else { return }
        let appInfo = model.appInfo
        let name = appInfo.displayName() ?? model.displayName
        let containers = appInfo.containers
        let availableOnMac: Bool = {
            guard let bundleId = appInfo.bundleIdentifier() else { return false }
            return LotsSourceStore.shared.sources.contains { $0.apps.contains { $0.bundleIdentifier == bundleId } }
        }()

        // No data folders yet (never opened): nothing to keep, so no data wording.
        let parts = [containers.isEmpty ? nil : LotsStrings.alertDeleteKeepDataMessage,
                     availableOnMac ? LotsStrings.alertDeleteAvailableOnMac : nil].compactMap { $0 }
        let message: String? = parts.isEmpty ? nil : parts.joined(separator: " ")
        let alert = UIAlertController(title: LotsStrings.alertDeleteTitle(name), message: message, preferredStyle: .alert)
        if containers.isEmpty {
            alert.addAction(UIAlertAction(title: LotsStrings.alertDeleteButton, style: .destructive) { [weak self] _ in
                self?.uninstall(model, name: name, removeData: false)
            })
        } else {
            alert.addAction(UIAlertAction(title: LotsStrings.alertDeleteAppAndData, style: .destructive) { [weak self] _ in
                self?.uninstall(model, name: name, removeData: true)
            })
            alert.addAction(UIAlertAction(title: LotsStrings.alertDeleteKeepData, style: .default) { [weak self] _ in
                self?.uninstall(model, name: name, removeData: false)
            })
        }
        alert.addAction(UIAlertAction(title: LotsStrings.cancel, style: .cancel))
        presenter.present(alert, animated: true)
    }

    /// The body of LCAppBannerViewController.uninstall() after its two prompts.
    private func uninstall(_ model: LCAppModel, name: String, removeData: Bool) {
        let appInfo = model.appInfo
        let containers = appInfo.containers
        do {
            guard let bundlePath = appInfo.bundlePath() else {
                throw CocoaError(.fileNoSuchFile)
            }
            let fileManager = FileManager.default
            try fileManager.removeItem(atPath: bundlePath)
            // LCAppListView.removeApp
            let shared = DataManager.shared.model
            shared.apps.removeAll { $0 == model }
            shared.hiddenApps.removeAll { $0 == model }

            if removeData {
                for container in containers {
                    let dataUUID = container.folderName
                    try fileManager.removeItem(at: LCPath.dataPath.appendingPathComponent(dataUUID))
                    LCUtils.removeAppKeychain(dataUUID: dataUUID)
                    shared.appDataFolderNames.removeAll { $0 == dataUUID }
                }
            }
        } catch {
            showAlert(title: LotsStrings.alertDeleteFailedTitle(name), message: error.localizedDescription)
        }
    }

    // MARK: Alerts

    func showAlert(title: String, message: String?) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: LotsStrings.ok, style: .default))
        presenter?.present(alert, animated: true)
    }

    // MARK: LCAppModelDelegate (§3.6)

    func closeNavigationView() {
        guard let sheet = settingsSheet, sheet.presentingViewController != nil else { return }
        sheet.dismiss(animated: true)
    }

    /// Same as LCAppListView.changeAppVisibility.
    func changeAppVisibility(app: LCAppModel) {
        DispatchQueue.main.async {
            let shared = DataManager.shared.model
            if app.appInfo.isHidden {
                shared.apps.removeAll { $0 == app }
                if !shared.hiddenApps.contains(app) {
                    shared.hiddenApps.append(app)
                }
                UserDefaults.lcShared().mutableArrayValue(forKey: "LCGuestURLSchemes")
                    .removeObjects(in: app.appInfo.urlSchemes() as! [Any])
            } else {
                shared.hiddenApps.removeAll { $0 == app }
                if !shared.apps.contains(app) {
                    shared.apps.append(app)
                }
                UserDefaults.lcShared().mutableArrayValue(forKey: "LCGuestURLSchemes")
                    .addObjects(from: app.appInfo.urlSchemes() as! [Any])
            }
        }
    }

    /// iOS 26 has no JIT enabler here: clear LC's pending launch and say so (alert A9).
    func jitLaunch(appName: String, classicMode: UInt) async {
        showJITUnavailable(appName)
    }

    func jitLaunch(withScript script: String, appName: String, classicMode: UInt) async {
        showJITUnavailable(appName)
    }

    func jitLaunch(withPID pid: Int, withScript script: String?, appName: String) async {
        showJITUnavailable(appName)
    }

    private func showJITUnavailable(_ appName: String) {
        UserDefaults.standard.removeObject(forKey: "selected")
        showAlert(title: LotsStrings.alertNeedsJITTitle(appName), message: LotsStrings.alertNeedsJITMessage)
    }

    /// LC's "running this app ends the multitasking apps" prompt.
    func showRunWhenMultitaskAlert() async -> Bool? {
        guard let presenter else { return nil }
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: nil,
                                          message: "lc.appBanner.confirmRunWhenMultitasking".loc,
                                          preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: LotsStrings.multitaskOpen, style: .destructive) { _ in
                continuation.resume(returning: true)
            })
            alert.addAction(UIAlertAction(title: LotsStrings.cancel, style: .cancel) { _ in
                continuation.resume(returning: false)
            })
            presenter.present(alert, animated: true)
        }
    }
}

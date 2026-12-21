//
//  LCInstaller.swift
//  LiveContainer
//
//  Installs an .ipa into LiveContainer without any UI. Extracted from LCAppListView.installIpaFile
//  so other screens can install and update apps. Behaviour matches the original: decompress, pick a
//  folder (asking the caller when the bundle id or folder already exists), move, patch and sign,
//  carry over the replaced app's settings, and update SharedModel.
//

import Foundation

@MainActor
enum LCInstaller {
    struct Result {
        /// The installed app's new model, already added to `DataManager.shared.model.apps` (or `hiddenApps`).
        let model: LCAppModel
        /// The model it replaced (now removed from the shared model), or nil for a fresh install.
        let replaced: LCAppModel?
        /// Non-nil when signing reported something. With `signSucceeded` true it's a warning.
        let signError: String?
        let signSucceeded: Bool
    }

    /// Installs `ipa`.
    /// - Parameters:
    ///   - progress: the caller's parent progress gets two children: decompress (80) and sign (20).
    ///     Pass a fresh `Progress(totalUnitCount: 100)`.
    ///   - chooseReplacement: called only when an app with the same bundle id is installed (or its folder
    ///     exists). `options[0]` is always "install as a new copy"; the others replace an installed app.
    ///     Return nil to cancel (the installer cleans up and returns nil).
    ///   - delegate: set as the new model's `delegate`.
    /// - Returns: nil when cancelled (by `chooseReplacement` or by failed hidden-app authentication).
    /// - Throws: errors with localized descriptions, as LC showed them.
    static func install(
        ipa: URL,
        progress: Progress,
        delegate: LCAppModelDelegate?,
        chooseReplacement: @MainActor ([AppReplaceOption]) async -> AppReplaceOption?
    ) async throws -> Result? {
        let fm = FileManager.default
        let sharedModel = DataManager.shared.model

        let decompressProgress = Progress.discreteProgress(totalUnitCount: 100)
        progress.addChild(decompressProgress, withPendingUnitCount: 80)

        // A temp folder per install, so two installs never share one Payload folder.
        let workDir = fm.temporaryDirectory.appendingPathComponent("LCInstaller-\(UUID().uuidString)")
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }
        let payloadPath = workDir.appendingPathComponent("Payload")

        // decompress
        guard await decompress(ipa.path, workDir.path, decompressProgress) == 0 else {
            throw "lc.appList.urlFileIsNotIpaError".loc
        }

        let payloadContents = try fm.contentsOfDirectory(atPath: payloadPath.path)
        guard let appBundleName = payloadContents.first(where: { $0.hasSuffix(".app") }) else {
            throw "lc.appList.bundleNotFondError".loc
        }

        let appFolderPath = payloadPath.appendingPathComponent(appBundleName)

        guard let newAppInfo = LCAppInfo(bundlePath: appFolderPath.path) else {
            throw "lc.appList.infoPlistCannotReadError".loc
        }

        var appRelativePath = "\(newAppInfo.bundleIdentifier()!.sanitizeNonACSII()).app"
        var outputFolder = LCPath.bundlePath.appendingPathComponent(appRelativePath)
        var appToReplace: LCAppModel? = nil
        // Folder exists or the bundle id is installed: ask the caller which bundle to replace
        var sameBundleIdApp = sharedModel.apps.filter { app in
            app.appInfo.bundleIdentifier()! == newAppInfo.bundleIdentifier()
        }
        if sameBundleIdApp.count == 0 {
            sameBundleIdApp = sharedModel.hiddenApps.filter { app in
                app.appInfo.bundleIdentifier()! == newAppInfo.bundleIdentifier()
            }

            // we found a hidden app, we need to authenticate before proceeding
            if sameBundleIdApp.count > 0 && !sharedModel.isHiddenAppUnlocked {
                if !(try await LCUtils.authenticateUser()) {
                    return nil
                }
            }
        }

        if fm.fileExists(atPath: outputFolder.path) || sameBundleIdApp.count > 0 {
            appRelativePath = "\(newAppInfo.bundleIdentifier()!)_\(Int(CFAbsoluteTimeGetCurrent())).app"

            var installOptions = [AppReplaceOption(isReplace: false, nameOfFolderToInstall: appRelativePath)]
            for app in sameBundleIdApp {
                installOptions.append(AppReplaceOption(isReplace: true, nameOfFolderToInstall: app.appInfo.relativeBundlePath, appToReplace: app))
            }

            guard let installOptionChosen = await chooseReplacement(installOptions) else {
                // user cancelled
                return nil
            }

            if let appToReplace = installOptionChosen.appToReplace, appToReplace.uiIsShared {
                outputFolder = LCPath.lcGroupBundlePath.appendingPathComponent(installOptionChosen.nameOfFolderToInstall)
            } else {
                outputFolder = LCPath.bundlePath.appendingPathComponent(installOptionChosen.nameOfFolderToInstall)
            }
            appRelativePath = installOptionChosen.nameOfFolderToInstall
            appToReplace = installOptionChosen.appToReplace
            if installOptionChosen.isReplace {
                try fm.removeItem(at: outputFolder)
            }
        }
        // Move it!
        try fm.moveItem(at: appFolderPath, to: outputFolder)
        guard let finalNewApp = LCAppInfo(bundlePath: outputFolder.path) else {
            throw "lc.appList.appInfoInitError".loc
        }
        finalNewApp.relativeBundlePath = appRelativePath

        // patch and sign it
        var signError: String? = nil
        var signSuccess = false
        await withUnsafeContinuation({ c in
            if appToReplace?.uiDontSign ?? false || LCUtils.appGroupUserDefault.bool(forKey: "LCDontSignApp") {
                finalNewApp.dontSign = true
            }
            finalNewApp.patchExecAndSignIfNeed(completionHandler: { success, error in
                signError = error
                signSuccess = success
                c.resume()
            }, progressHandler: { signProgress in
                progress.addChild(signProgress!, withPendingUnitCount: 20)
            }, forceSign: false)
        })
        // we leave it unsigned even if signing failed

        if let appToReplace {
            LCAppModel.copy(fromApp: appToReplace, toAppInfo: finalNewApp)
        } else {
            // enable SDK version spoof by default
            finalNewApp.spoofSDKVersion = true
        }
        finalNewApp.installationDate = Date.now

        let newAppModel = LCAppModel(appInfo: finalNewApp, delegate: delegate)
        if let appToReplace {
            if appToReplace.uiIsHidden {
                sharedModel.hiddenApps.removeAll { $0 == appToReplace }
                sharedModel.hiddenApps.append(newAppModel)
            } else {
                sharedModel.apps.removeAll { $0 == appToReplace }
                sharedModel.apps.append(newAppModel)
            }
        } else {
            sharedModel.apps.append(newAppModel)

            // add url schemes
            if let urlSchemes = finalNewApp.urlSchemes(), urlSchemes.count > 0 {
                UserDefaults.lcShared().mutableArrayValue(forKey: "LCGuestURLSchemes")
                    .addObjects(from: urlSchemes as! [Any])
            }
        }

        return Result(model: newAppModel, replaced: appToReplace, signError: signError, signSucceeded: signSuccess)
    }

    @concurrent
    private nonisolated static func decompress(_ path: String, _ destination: String, _ progress: Progress) async -> Int32 {
        extract(path, destination, progress)
    }
}

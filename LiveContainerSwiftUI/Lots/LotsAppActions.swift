//
//  LotsAppActions.swift
//  App actions shared by the Library, deep links and context menus (docs/design/library.md §3).
//  Also the LCAppModelDelegate for every model (§3.6).
//
//  FROZEN INTERFACE (BOARD.md Contracts). Stub: the shell agent fills in the bodies.
//

import UIKit

@MainActor
final class LotsAppActions: LCAppModelDelegate {
    static let shared = LotsAppActions()

    /// Set by LotsRootViewController. Alerts and sheets present from its top-most presented controller.
    weak var root: UIViewController?

    /// §3.1: checks the lock, multitask state, then runs the app's selected container.
    func open(_ model: LCAppModel) {}

    /// §1.3 `livecontainer-launch`: finds the app by relative bundle path in apps (then hiddenApps
    /// unless LCStrictHiding) and runs it. Shows alert A7 if nothing matches.
    func launch(relativeBundlePath: String, container: String?, urlStr: String?, forceJIT: Bool?) async {}

    /// §3.4
    func addToHomeScreen(_ model: LCAppModel) {}
    /// §3.4: LCAppSettingsView in a NavigationStack sheet with Done.
    func showSettings(_ model: LCAppModel) {}
    /// §3.5: confirmation (LC's keep-data choice), then uninstall and remove from the shared model.
    func delete(_ model: LCAppModel) {}

    // MARK: LCAppModelDelegate (§3.6)
    func closeNavigationView() {}
    func changeAppVisibility(app: LCAppModel) {}
    func jitLaunch(appName: String, classicMode: UInt) async {}
    func jitLaunch(withScript script: String, appName: String, classicMode: UInt) async {}
    func jitLaunch(withPID pid: Int, withScript script: String?, appName: String) async {}
    func showRunWhenMultitaskAlert() async -> Bool? { nil }
}

//
//  LotsRootViewController.swift
//  Lots: the root tab bar controller (docs/design/library.md §1.2). Library (UIKit) and Settings
//  (LC's LCSettingsView, hosted). No appearance customization: iOS 26 draws the bars in Liquid Glass.
//
//  Library tab badge: from any view controller inside the Library tab,
//      (tabBarController as? LotsRootViewController)?.setLibraryBadge("3")   // nil clears it
//  or, on iOS 18+, `tabBarController?.tab(forIdentifier: LotsRootViewController.libraryTabID)?.badgeValue`.
//

import UIKit
import SwiftUI

final class LotsRootViewController: UITabBarController, UITabBarControllerDelegate {
    static let libraryTabID = "library"
    static let settingsTabID = "settings"

    private let sceneDelegate: SceneDelegate
    private var didAppearOnce = false

    init(sceneDelegate: SceneDelegate) {
        self.sceneDelegate = sceneDelegate
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private(set) lazy var libraryNavigationController: UINavigationController = {
        let nav = UINavigationController(rootViewController: LotsLibraryViewController())
        nav.navigationBar.prefersLargeTitles = true
        nav.tabBarItem = UITabBarItem(title: LotsStrings.libraryTitle,
                                      image: UIImage(systemName: "square.stack.3d.up.fill"), tag: 0)
        return nav
    }()

    /// LCSettingsView brings its own NavigationView: not wrapped in a UINavigationController.
    private lazy var settingsController: UIViewController = {
        let view = LCSettingsView()
            .environmentObject(DataManager.shared.model)
            .environmentObject(LCAppSortManager.shared)
            // Its certificate file importer (betterFileImporter) reads SceneDelegate from the environment.
            .environmentObject(sceneDelegate)
        let host = UIHostingController(rootView: view)
        host.tabBarItem = UITabBarItem(title: LotsStrings.tabSettings, image: UIImage(systemName: "gearshape.fill"), tag: 1)
        return host
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        delegate = self

        LotsAppActions.shared.root = self
        LotsAppActions.shared.startObservingModels()
        LotsInstallQueue.shared.modelDelegate = LotsAppActions.shared

        if #available(iOS 18.0, *) {
            mode = .tabBar
            let library = UITab(title: LotsStrings.libraryTitle,
                                image: UIImage(systemName: "square.stack.3d.up.fill"),
                                identifier: Self.libraryTabID) { [unowned self] _ in self.libraryNavigationController }
            let settings = UITab(title: LotsStrings.tabSettings,
                                 image: UIImage(systemName: "gearshape.fill"),
                                 identifier: Self.settingsTabID) { [unowned self] _ in self.settingsController }
            tabs = [library, settings]
        } else {
            viewControllers = [libraryNavigationController, settingsController]
        }
        DataManager.shared.model.selectedTab = .apps
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didAppearOnce else { return }
        didAppearOnce = true
        LotsSourceStore.shared.start()
        LotsDeepLinkRouter.shared.attach(root: self)
        LotsStartupChecks.run(from: self)
    }

    // MARK: Badge

    /// The number of "Updates available" rows as a string, or nil for none.
    func setLibraryBadge(_ value: String?) {
        if #available(iOS 18.0, *) {
            tab(forIdentifier: Self.libraryTabID)?.badgeValue = value
        } else {
            libraryNavigationController.tabBarItem.badgeValue = value
        }
    }

    // MARK: Selecting tabs (keeps LC's SharedModel.selectedTab in sync; the certificate link needs it)

    /// Selects Library, pops it to its root and dismisses any sheet, then runs `completion`.
    func showLibrary(completion: (() -> Void)? = nil) {
        DataManager.shared.model.selectedTab = .apps
        select(Self.libraryTabID)
        libraryNavigationController.popToRootViewController(animated: false)
        dismissPresented(completion: completion)
    }

    /// `livecontainer://certificate?...`: forwarded to LCSettingsView in the order spec §1.3 gives.
    func forwardToSettings(_ url: URL) {
        dismissPresented {
            // (1) LC's tab state first: LCSettingsView only takes links when selectedTab == .settings.
            DataManager.shared.model.selectedTab = .settings
            // (2) Select the tab; this loads the hosting view, so LCSettingsView.onAppear takes the link.
            self.select(Self.settingsTabID)
            // (3) Hand LC the link. If the view is already loaded, .onChange(of: deepLink) handles it.
            DataManager.shared.model.deepLink = url
        }
    }

    private func select(_ identifier: String) {
        if #available(iOS 18.0, *) {
            if let tab = tab(forIdentifier: identifier) {
                selectedTab = tab
            }
        } else {
            selectedViewController = identifier == Self.libraryTabID ? libraryNavigationController : settingsController
        }
    }

    private func dismissPresented(completion: (() -> Void)?) {
        if let presented = presentedViewController, !presented.isBeingDismissed {
            dismiss(animated: true, completion: completion)
        } else {
            completion?()
        }
    }

    // MARK: UITabBarControllerDelegate

    @available(iOS 18.0, *)
    func tabBarController(_ tabBarController: UITabBarController, didSelectTab selectedTab: UITab, previousTab: UITab?) {
        DataManager.shared.model.selectedTab = selectedTab.identifier == Self.settingsTabID ? .settings : .apps
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        if #available(iOS 18.0, *) { return }
        DataManager.shared.model.selectedTab = viewController === settingsController ? .settings : .apps
    }
}

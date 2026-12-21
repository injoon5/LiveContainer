//
//  LotsDeepLinkRouter.swift
//  Lots: handles the URLs LCTabView.dispatchURL / LCAppListView.handleURL used to handle
//  (docs/design/library.md §1.3). Lots doesn't show LCAppListView, so its handlers never run;
//  only `certificate` is forwarded to LC (the hosted LCSettingsView).
//

import UIKit
import SafariServices

@MainActor
final class LotsDeepLinkRouter {
    static let shared = LotsDeepLinkRouter()

    private weak var root: LotsRootViewController?
    private var pending: [URL] = []
    private var installObserver: NSObjectProtocol?

    private init() {
        // LC's AltStore sources view (and anything else in LC) posts this to install a URL.
        installObserver = NotificationCenter.default.addObserver(
            forName: NSNotification.InstallAppNotification, object: nil, queue: .main
        ) { notification in
            guard let info = notification.object as? [String: Any], let url = info["url"] as? URL else { return }
            Task { @MainActor in LotsDeepLinkRouter.shared.install(url) }
        }
    }

    /// Called by LotsRootViewController on its first viewDidAppear. Flushes queued URLs.
    func attach(root: LotsRootViewController) {
        self.root = root
        let queued = pending
        pending.removeAll()
        queued.forEach(dispatch)
    }

    /// Entry point from `.onOpenURL`. Queues until the root is attached (cold launch).
    func handle(_ url: URL) {
        guard root != nil else {
            pending.append(url)
            return
        }
        dispatch(url)
    }

    // MARK: Dispatch (LCTabView.dispatchURL + LCAppListView.handleURL)

    private func dispatch(_ url: URL) {
        guard let root else {
            pending.append(url)
            return
        }

        if url.isFileURL {
            root.showLibrary()
            install(url)
            return
        }
        // sidestore://: SideStore is hidden in Lots.
        if url.scheme?.lowercased() == "sidestore" {
            return
        }
        guard let host = url.host?.lowercased() else { return }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []

        switch host {
        case "install":
            guard let value = items.first(where: { $0.name == "url" })?.value, let installURL = URL(string: value) else { return }
            root.showLibrary()
            install(installURL)

        case "livecontainer-launch":
            // Parsed exactly like LCAppListView.handleURL.
            var bundleName: String? = nil
            var containerName: String? = nil
            var forceJIT: Bool? = nil
            var urlStr: String? = nil
            for item in items {
                if item.name == "bundle-name", let value = item.value {
                    bundleName = value
                } else if item.name == "container-folder-name", let value = item.value {
                    containerName = value
                } else if item.name == "jit", let value = item.value {
                    if value == "true" {
                        forceJIT = true
                    } else if value == "false" {
                        forceJIT = false
                    }
                } else if item.name == "open-url" {
                    if let data = Data(base64Encoded: item.value ?? ""), let decoded = String(data: data, encoding: .utf8) {
                        urlStr = decoded
                    }
                }
            }
            // bundle-name=ui just brings LiveContainer's UI forward.
            guard let bundleName, bundleName != "ui" else { return }
            root.showLibrary()
            Task {
                await LotsAppActions.shared.launch(relativeBundlePath: bundleName, container: containerName,
                                                   urlStr: urlStr, forceJIT: forceJIT)
            }

        case "open-url", "open-web-page":
            // LC reads the first query item, whatever its name.
            guard let value = items.first?.value, !value.isEmpty,
                  let data = Data(base64Encoded: value), let decoded = String(data: data, encoding: .utf8) else { return }
            root.showLibrary {
                Task { await self.openLink(decoded) }
            }

        case "certificate":
            root.forwardToSettings(url)

        default:
            // `source` (LC's Sources tab is hidden) and anything else.
            return
        }
    }

    // MARK: Actions

    /// `.file` for file URLs, `.remote` otherwise. The queue does LC's security-scope, bookmark and
    /// Inbox handling for files (LotsInstallQueue.openLocalIpa).
    private func install(_ url: URL) {
        if url.isFileURL {
            LotsInstallQueue.shared.enqueue(.file(url))
        } else {
            LotsInstallQueue.shared.enqueue(.remote(url))
        }
    }

    /// Port of LCAppListView.openWebView for deep links: http(s) opens in Safari View Controller; any
    /// other scheme launches the installed app that claims it; otherwise alert A8.
    private func openLink(_ urlString: String) async {
        guard var components = URLComponents(string: urlString), components.url != nil else {
            LotsAppActions.shared.showAlert(title: LotsStrings.alertCantOpenLinkTitle,
                                            message: LotsStrings.alertCantOpenLinkMessage(urlString))
            return
        }
        if components.scheme == nil || components.scheme == "" {
            components.scheme = "https"
        }
        guard let url = components.url, let scheme = components.scheme else { return }

        if scheme.lowercased() == "http" || scheme.lowercased() == "https" {
            LotsAppActions.shared.presenter?.present(SFSafariViewController(url: url), animated: true)
            return
        }
        if !(await LotsAppActions.shared.openURL(url.absoluteString, scheme: scheme)) {
            LotsAppActions.shared.showAlert(title: LotsStrings.alertCantOpenLinkTitle,
                                            message: LotsStrings.alertCantOpenLinkMessage(scheme))
        }
    }
}

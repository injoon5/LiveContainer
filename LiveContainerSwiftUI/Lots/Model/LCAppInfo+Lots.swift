//
//  LCAppInfo+Lots.swift
//  Lots metadata stored in the guest app's Info.plist (LCAppInfo.info), like LC's own settings.
//
//  FROZEN INTERFACE (BOARD.md Contracts).
//

import Foundation

extension LCAppInfo {
    private static let lotsInstalledVersionKey = "LotsInstalledVersion"

    /// CFBundleVersion of the installed bundle, read fresh from the bundle's Info.plist (spec §0).
    /// `info()` is LC's own LCAppInfo.plist and has no CFBundleVersion; LCAppInfo's `_infoPlist` is
    /// loaded once at init, so it would be stale after an in-place update; `Bundle(path:)` caches.
    var lotsBuildVersion: String? {
        guard let bundlePath = bundlePath(),
              let plist = NSDictionary(contentsOfFile: bundlePath + "/Info.plist"),
              let value = plist["CFBundleVersion"] as? String, !value.isEmpty else {
            return nil
        }
        return value
    }

    /// True when the bundle declares an icon (CFBundleIcons / CFBundleIconFiles / CFBundleIconFile).
    /// Read fresh from the bundle's Info.plist, like `lotsBuildVersion`.
    var lotsHasOwnIcon: Bool {
        guard let bundlePath = bundlePath(),
              let plist = NSDictionary(contentsOfFile: bundlePath + "/Info.plist") else {
            return false
        }
        func present(_ value: Any?) -> Bool {
            switch value {
            case let s as String: return !s.isEmpty
            case let a as [Any]: return !a.isEmpty
            default: return false
            }
        }
        let primary = (plist["CFBundleIcons"] as? [String: Any])?["CFBundlePrimaryIcon"] as? [String: Any]
        return present(primary?["CFBundleIconName"]) || present(primary?["CFBundleIconFiles"])
            || present(plist["CFBundleIconFiles"]) || present(plist["CFBundleIconFile"])
    }

    /// The manifest version this app was installed from (key "LotsInstalledVersion", JSON-encoded
    /// LotsVersion). Lets badges and release notes work while the Mac is offline. Setting it saves.
    var lotsInstalledVersion: LotsVersion? {
        get {
            guard let data = info()?[Self.lotsInstalledVersionKey] as? Data else { return nil }
            return try? JSONDecoder().decode(LotsVersion.self, from: data)
        }
        set {
            guard let info = info() else { return }
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                info[Self.lotsInstalledVersionKey] = data
            } else {
                info.removeObject(forKey: Self.lotsInstalledVersionKey)
            }
            save()
        }
    }
}

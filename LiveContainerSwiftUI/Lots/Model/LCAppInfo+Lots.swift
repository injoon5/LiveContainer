//
//  LCAppInfo+Lots.swift
//  Lots metadata stored in the guest app's Info.plist (LCAppInfo.info), like LC's own settings.
//
//  FROZEN INTERFACE (BOARD.md Contracts). Stub: the model agent fills in the body.
//

import Foundation

extension LCAppInfo {
    /// CFBundleVersion of the installed bundle.
    var lotsBuildVersion: String? { nil }

    /// The manifest version this app was installed from (key "LotsInstalledVersion", JSON-encoded
    /// LotsVersion). Lets badges and release notes work while the Mac is offline. Setting it saves.
    var lotsInstalledVersion: LotsVersion? {
        get { nil }
        set {}
    }
}

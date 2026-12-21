//
//  LCInstaller.swift
//  LiveContainer
//
//  Installs an .ipa into LiveContainer without any UI. Extracted from LCAppListView.installIpaFile
//  so other screens can install and update apps. Behaviour matches the original: decompress, pick a
//  folder (asking the caller when the bundle id or folder already exists), move, patch and sign,
//  carry over the replaced app's settings, and update SharedModel.
//
//  FROZEN INTERFACE (Lots BOARD.md Contracts). Stub: the installer agent fills in the body.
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
        fatalError("LCInstaller.install not implemented yet")
    }
}

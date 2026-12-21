//
//  LotsStrings+Shell.swift
//  Lots: copy for the root, deep links, startup checks and app actions (docs/design/library.md §5).
//  The library agent owns Library/LotsStrings.swift; these extend the same enum.
//

import Foundation

extension LotsStrings {
    // MARK: Tabs
    static let tabSettings = String(localized: "Settings")                                                 // T2

    // MARK: Delete (A1/A2/A3, plus LC's keep-data choice: user decision 2026-12-21 overrides §3.5)
    static func alertDeleteTitle(_ name: String) -> String { String(localized: "Delete “\(name)”?") }        // A1
    /// A2 variant when the app has data: LC asks whether to keep it.
    static let alertDeleteKeepDataMessage = String(localized: "You can keep its data in case you install it again.")
    static let alertDeleteAvailableOnMac = String(localized: "You can install it again from your Mac.")    // A3
    static let alertDeleteButton = String(localized: "Delete")
    static let alertDeleteAppAndData = String(localized: "Delete app and data")
    static let alertDeleteKeepData = String(localized: "Delete app, keep data")
    static let cancel = String(localized: "Cancel")
    static func alertDeleteFailedTitle(_ name: String) -> String { String(localized: "Couldn't delete “\(name)”") } // A5

    // MARK: Other action alerts
    static let alertHomeScreenFailedTitle = String(localized: "Couldn't add to Home Screen")              // A6
    static let alertHomeScreenFailedMessage = String(localized: "Try again later.")
    static let alertAppNotFoundTitle = String(localized: "App not found")                                 // A7
    static func alertAppNotFoundMessage(_ name: String) -> String { String(localized: "“\(name)” isn't installed in Lots.") }
    static let alertCantOpenLinkTitle = String(localized: "Can't open this link")                         // A8
    static func alertCantOpenLinkMessage(_ scheme: String) -> String { String(localized: "No installed app can open “\(scheme)” links.") }
    static func alertNeedsJITTitle(_ name: String) -> String { String(localized: "Can't open “\(name)”") }   // A9
    static let alertNeedsJITMessage = String(localized: "This app needs JIT, which isn't available on this iPhone.")
    static let multitaskOpen = String(localized: "Open")

    // MARK: Startup checks
    static let lastLaunchFailedTitle = String(localized: "Last launch failed")                            // S1

    // MARK: Source store errors (shown inside E6 / S12)
    static let sourceTimedOut = String(localized: "The request timed out.")
    static let sourceUnresolved = String(localized: "Couldn't find its address.")
    static func sourceHTTPStatus(_ code: Int) -> String { String(localized: "The server returned an error (\(code)).") }
}

//
//  LotsStrings.swift
//  Lots: all Library copy (docs/design/library.md §5). Sentence case, typographic quotes and ellipses.
//  The shell agent adds its own strings in LotsStrings+Shell.swift as an extension of this enum.
//

import Foundation

enum LotsStrings {
    // MARK: Tabs, navigation and sections
    static let libraryTitle = String(localized: "Library")                       // T1
    static let updateAll = String(localized: "Update all")                       // N1
    static let headerUpdates = String(localized: "Updates available")            // H-updates
    static let headerInstalled = String(localized: "Installed")                  // H-installed
    static let headerAvailable = String(localized: "Available on Mac")           // H-available

    // MARK: Nav subtitles (§2.6, N2–N7)
    static let subtitleSearching = String(localized: "Looking for your Mac…")
    static let subtitleChecking = String(localized: "Checking for updates…")
    static let subtitleNotFound = String(localized: "Mac not found")
    static let subtitleLocalNetworkDenied = String(localized: "Local Network is off")
    static func subtitleFailed(_ macName: String) -> String { String(localized: "Can't reach \(macName)") }

    // MARK: Buttons and states
    static let open = String(localized: "Open")                                  // B-open
    static let update = String(localized: "Update")                              // B-update
    static let install = String(localized: "Install")                            // B-install
    static let stopDownload = String(localized: "Stop download")                 // B-stop
    static let statusOpening = String(localized: "Opening…")                     // St1
    static let statusWaiting = String(localized: "Waiting…")                     // St2
    static let statusDownloading = String(localized: "Downloading…")             // St3
    static let statusInstalling = String(localized: "Installing…")               // St4
    static let badgeDev = String(localized: "Dev")
    static let badgeRelease = String(localized: "Release")
    static let a11yDevBuild = String(localized: "Dev build")
    static let a11yReleaseBuild = String(localized: "Release build")
    static func a11yVersion(_ version: String) -> String { String(localized: "Version \(version)") }
    static let a11yInstalled = String(localized: "Installed")
    static let a11yUpdateAvailable = String(localized: "Update available")
    static let a11yNotInstalled = String(localized: "Not installed")
    static let a11yOpening = String(localized: "Opening")
    static let a11yWaiting = String(localized: "Waiting")
    static func a11yDownloading(_ percent: String) -> String { String(localized: "Downloading, \(percent)") }
    static func a11yInstalling(_ percent: String) -> String { String(localized: "Installing, \(percent)") }

    // MARK: Context menu and swipe
    static let menuUpdate = String(localized: "Update")
    static let menuInstall = String(localized: "Install")
    static let menuOpen = String(localized: "Open")
    static let menuReleaseNotes = String(localized: "Release notes")
    static let menuAddToHomeScreen = String(localized: "Add to Home Screen")
    static let menuAppSettings = String(localized: "App settings")
    static let menuDeleteApp = String(localized: "Delete app")
    static let swipeDelete = String(localized: "Delete")

    // MARK: Empty and status states (§2.8)
    static let emptySearching = String(localized: "Looking for your Mac…")         // E1
    static let emptyChecking = String(localized: "Checking for apps…")             // E2
    static let emptyNoApps = String(localized: "No apps yet")                      // E3
    static let emptyNoAppsCommand = "lots push"
    static let emptyNoAppsSecondary = String(localized: "Run lots push on your Mac to add an app.")
    static let emptyLearnMore = String(localized: "Learn more")                    // E3-button
    static let emptyNotFound = String(localized: "Can't find your Mac")            // E4
    static let emptyNotFoundCommand = "lots serve"
    static let emptyNotFoundSecondary = String(localized: "Make sure your Mac is on, running lots serve, and on the same Wi-Fi network as your iPhone.")
    static let emptyTryAgain = String(localized: "Try again")                      // E4-button
    static let emptyLocalNetwork = String(localized: "Local Network is off")       // E5
    static let emptyLocalNetworkSecondary = String(localized: "Lots needs Local Network access to find your Mac.")
    static let emptyOpenSettings = String(localized: "Open Settings")              // E5-button
    static let emptyFailed = String(localized: "Can't load apps")                  // E6
    static func emptyFailedSecondary(_ macName: String, _ message: String) -> String {
        String(localized: "\(macName) didn't respond. \(message)")
    }
    static let statusNotFoundTitle = String(localized: "Can't find your Mac")      // S10
    static let statusPullToRetry = String(localized: "Updates aren't available right now. Pull down to try again.")
    static let statusLocalNetworkTitle = String(localized: "Local Network is off") // S11
    static let statusLocalNetworkSecondary = String(localized: "Turn on Local Network for Lots in Settings to check for updates.")
    static func statusFailedTitle(_ macName: String) -> String { String(localized: "Can't reach \(macName)") } // S12

    // MARK: Help sheet (§2.9)
    static let helpTitle = String(localized: "Add apps from your Mac")             // H-title
    static let helpStep1 = String(localized: "Make sure lots serve is running on your Mac.")
    static let helpStep1Command = "lots serve"
    static let helpStep2 = String(localized: "In your project folder, run lots push --scheme YourScheme.")
    static let helpStep2Command = "lots push --scheme YourScheme"
    static let helpStep3 = String(localized: "Keep your iPhone on the same Wi-Fi network as your Mac.")
    static let helpFooter = String(localized: "Your app appears in Library a few seconds after the push finishes.")

    // MARK: Release notes sheet (§3.3)
    static let notesWhatsNew = String(localized: "What's new")                     // R-h1
    static let notesInformation = String(localized: "Information")                // R-h2
    static let notesVersion = String(localized: "Version")
    static let notesBuild = String(localized: "Build")
    static let notesChannel = String(localized: "Channel")
    static let notesCommit = String(localized: "Commit")
    static let notesPushed = String(localized: "Pushed")
    static let notesSize = String(localized: "Size")
    static let notesInstalledVersion = String(localized: "Installed version")
    static let notesBundleID = String(localized: "Bundle ID")
    static func notesDirty(_ commit: String) -> String { String(localized: "\(commit) (uncommitted changes)") }
    static let notesNone = String(localized: "No release notes for this build.")   // R1
    static let notesUpdateFooter = String(localized: "Updating keeps this app's data.")          // R2
    static let notesInstallFooter = String(localized: "Installing downloads this app from your Mac.") // R3

    // MARK: Alerts
    static let ok = String(localized: "OK")
    static let tryAgain = String(localized: "Try again")
    static func alertCloseToUpdateTitle(_ name: String) -> String { String(localized: "Close “\(name)” to update it") }      // A4
    static func alertCloseToUpdateMessage(_ name: String) -> String { String(localized: "“\(name)” is open in a window. Close it, then try again.") }
    static func alertWarningTitle(_ name: String) -> String { String(localized: "“\(name)” installed with a warning") }     // A10
    static func alertUpdateFailedTitle(_ name: String) -> String { String(localized: "Couldn't update “\(name)”") }         // A11
    static func alertInstallFailedTitle(_ name: String) -> String { String(localized: "Couldn't install “\(name)”") }
    static func alertBatchFailedTitle(_ count: Int) -> String { String(localized: "Couldn't update \(count) apps") }        // A12
    static func alertBatchFailedMessage(_ names: String) -> String { String(localized: "\(names) didn't finish updating.") }

    // MARK: VoiceOver announcements
    static func announceUpdated(_ name: String) -> String { String(localized: "\(name) updated") }     // V1
    static func announceInstalled(_ name: String) -> String { String(localized: "\(name) installed") } // V2
}

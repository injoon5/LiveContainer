//
//  LotsLibraryBuilder.swift
//  Pure matching and sorting for the Library (docs/design/library.md §2.3, §2.4, §4.1).
//
//  FROZEN INTERFACE (BOARD.md Contracts). Stub: the model agent fills in `build`.
//  Types here are used by the UI agent's view controller and card.
//

import Foundation

enum LibrarySection: Hashable { case status, updates, installed, available }

enum LibraryItemID: Hashable {
    case status
    case installed(relativeBundlePath: String)
    case available(bundleId: String)
    case pending(taskID: UUID)
}

enum CardState: Hashable {
    case open, opening, update, install, waiting
    /// fraction 0...1
    case downloading(Double)
    case installing(Double)
}

enum LibraryRowKind: Hashable { case installed, available, pending }

/// Display state for one row. Hashable so the VC can reconfigure only changed rows.
struct LibraryRow: Hashable {
    var id: LibraryItemID
    var kind: LibraryRowKind
    var name: String
    var bundleId: String?
    /// Installed CFBundleShortVersionString, or the candidate's version for available rows.
    var version: String?
    /// Installed CFBundleVersion, or the candidate's build for available rows.
    var build: String?
    var channel: LotsVersionInfo.Channel?
    /// Date of the installed (or candidate) build, for "2 hours ago".
    var date: Date?
    /// The newer manifest version, when an update is available; the candidate for available rows.
    var candidate: LotsVersion?
    /// Release notes to show: candidate's when updating/installing, else the installed version's.
    var notes: String?
    var iconURL: URL?
    var state: CardState
    /// Install task driving this row, if any.
    var taskID: UUID?
}

struct LibrarySnapshot: Equatable {
    var sections: [(section: LibrarySection, items: [LibraryItemID])]
    var rows: [LibraryItemID: LibraryRow]
    /// Rows in .updates, for the tab badge and "Update all".
    var updateCount: Int

    static func == (a: LibrarySnapshot, b: LibrarySnapshot) -> Bool {
        a.rows == b.rows && a.updateCount == b.updateCount
            && a.sections.map(\.section) == b.sections.map(\.section)
            && a.sections.map(\.items) == b.sections.map(\.items)
    }
}

/// Input for one installed app, extracted from LCAppModel so the builder stays pure and testable.
struct LibraryInstalledInput: Hashable {
    var relativeBundlePath: String
    var name: String
    var bundleId: String
    var version: String
    var build: String?
    var installed: LotsVersion?
    var isOpening: Bool
}

/// Install task phase as the builder sees it (mapped from LotsInstallTask.Phase by the caller,
/// so this file compiles on its own with LotsManifest.swift for tests).
enum LibraryTaskPhase: Hashable { case waiting, downloading, installing, done }

/// Input for one install task.
struct LibraryTaskInput: Hashable {
    var taskID: UUID
    /// relativeBundlePath of the model being updated, for `.update`.
    var updating: String?
    /// bundle id for `.install`, or once known for `.file`/`.remote`.
    var bundleId: String?
    /// Display name for pending rows (URL's last path component without extension).
    var pendingName: String?
    var phase: LibraryTaskPhase
    var fraction: Double
}

enum LotsLibraryBuilder {
    /// - Parameters:
    ///   - hiddenBundleIds: bundle ids of hidden apps (never shown, but they stop "available" rows).
    ///   - showStatusRow: true when the status row should appear (see §2.3 table).
    static func build(installed: [LibraryInstalledInput],
                      hiddenBundleIds: Set<String>,
                      sources: [LotsSource],
                      tasks: [LibraryTaskInput],
                      query: String,
                      showStatusRow: Bool) -> LibrarySnapshot {
        LibrarySnapshot(sections: [], rows: [:], updateCount: 0)
    }
}

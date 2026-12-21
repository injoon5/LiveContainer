//
//  LotsLibraryBuilder.swift
//  Pure matching and sorting for the Library (docs/design/library.md §2.3, §2.4, §4.1).
//
//  Interface frozen in BOARD.md Contracts. Types here are used by the Library view controller and card.
//  Pure: compiles on its own with LotsManifest.swift (tools/Tests/LibraryBuilderTests/run.sh).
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
    ///   - installed: visible installed apps (`apps`), not hidden ones.
    ///   - hiddenBundleIds: bundle ids of hidden apps (never shown, but they stop "available" rows).
    ///   - tasks: install tasks in enqueue order. Set `updating` for `.update`, `bundleId` for `.install`,
    ///     and `pendingName` for `.file`/`.remote`. Tasks in `.done` don't drive any row.
    ///   - showStatusRow: true when the Mac status is `.notFound`, `.localNetworkDenied` or `.failed`.
    ///     The row appears only when Installed or Updates has items, and never while searching.
    ///     `rows` has no entry for `.status`: the view controller draws it from `LotsSourceStatus`.
    static func build(installed: [LibraryInstalledInput],
                      hiddenBundleIds: Set<String>,
                      sources: [LotsSource],
                      tasks: [LibraryTaskInput],
                      query: String,
                      showStatusRow: Bool) -> LibrarySnapshot {
        let candidates = newestVersions(in: sources)
        let installedIds = Set(installed.map(\.bundleId))

        // Canonical copy per bundle id (BOARD.md Contracts): `<bundleId>.app`, else first by name.
        var canonicalPath: [String: String] = [:]
        for (bundleId, copies) in Dictionary(grouping: installed, by: \.bundleId) {
            canonicalPath[bundleId] = canonical(of: copies)?.relativeBundlePath
        }

        let active = tasks.filter { $0.phase != .done }
        var updateTasks: [String: LibraryTaskInput] = [:]
        var installTasks: [String: LibraryTaskInput] = [:]
        var pendingTasks: [LibraryTaskInput] = []
        for task in active {
            if let path = task.updating {
                if updateTasks[path] == nil { updateTasks[path] = task }
            } else if task.pendingName != nil {
                pendingTasks.append(task)
            } else if let bundleId = task.bundleId {
                if installTasks[bundleId] == nil { installTasks[bundleId] = task }
            }
        }

        var rows: [LibraryItemID: LibraryRow] = [:]
        var updates: [LibraryRow] = []
        var installedRows: [LibraryRow] = []
        var available: [LibraryRow] = []

        for app in installed {
            let id = LibraryItemID.installed(relativeBundlePath: app.relativeBundlePath)
            let isCanonical = canonicalPath[app.bundleId] == app.relativeBundlePath
            let match = isCanonical ? candidates[app.bundleId] : nil
            var candidate: LotsVersion? = nil
            if let match, LotsBuildVersion.isNewer(key(match.version), than: app.build ?? app.version) {
                candidate = match.version
            }
            let task = updateTasks[app.relativeBundlePath]
            // Apps installed outside Lots (by link, or before records existed) borrow the manifest entry
            // for their exact build. Canonical copy only; nothing is saved.
            let record = app.installed
                ?? (isCanonical ? matchingVersion(bundleId: app.bundleId, version: app.version, build: app.build, in: sources) : nil)

            let state: CardState
            if let task {
                state = cardState(task)
            } else if app.isOpening {
                state = .opening
            } else if candidate != nil {
                state = .update
            } else {
                state = .open
            }

            var row = LibraryRow(id: id, kind: .installed, name: app.name, bundleId: app.bundleId,
                                 version: app.version, build: app.build,
                                 channel: record?.lots?.channel,
                                 date: record.flatMap(buildDate(of:)) ?? app.build.flatMap(parseBuildStamp),
                                 candidate: candidate,
                                 notes: candidate?.localizedDescription ?? record?.localizedDescription,
                                 iconURL: match.flatMap { $0.app.iconURL }.flatMap(URL.init(string:)),
                                 state: state, taskID: task?.taskID)
            if candidate == nil, task != nil, let match {
                // An update in progress whose build is no longer newer still shows what it installs.
                row.candidate = match.version
            }
            rows[id] = row
            if candidate != nil || task != nil {
                updates.append(row)
            } else {
                installedRows.append(row)
            }
        }

        for (bundleId, match) in candidates where !installedIds.contains(bundleId) && !hiddenBundleIds.contains(bundleId) {
            let id = LibraryItemID.available(bundleId: bundleId)
            let task = installTasks[bundleId]
            let row = LibraryRow(id: id, kind: .available, name: match.app.name, bundleId: bundleId,
                                 version: match.version.version, build: match.version.buildVersion,
                                 channel: match.version.lots?.channel,
                                 date: buildDate(of: match.version),
                                 candidate: match.version,
                                 notes: match.version.localizedDescription,
                                 iconURL: match.app.iconURL.flatMap(URL.init(string:)),
                                 state: task.map(cardState) ?? .install, taskID: task?.taskID)
            rows[id] = row
            available.append(row)
        }

        var pendingRows: [LibraryRow] = []
        for task in pendingTasks.reversed() { // newest first
            let id = LibraryItemID.pending(taskID: task.taskID)
            let row = LibraryRow(id: id, kind: .pending, name: task.pendingName ?? "", bundleId: task.bundleId,
                                 version: nil, build: nil, channel: nil, date: nil, candidate: nil, notes: nil,
                                 iconURL: nil, state: cardState(task), taskID: task.taskID)
            rows[id] = row
            pendingRows.append(row)
        }

        updates.sort(by: byNameThenPath)
        installedRows.sort(by: byNameThenPath)
        available.sort(by: byNameThenPath)
        let updateCount = updates.count

        // Search
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        func matches(_ row: LibraryRow) -> Bool {
            q.isEmpty || row.name.localizedStandardContains(q) || (row.bundleId?.localizedStandardContains(q) ?? false)
        }
        let shownUpdates = updates.filter(matches)
        let shownInstalled = (pendingRows + installedRows).filter(matches)
        let shownAvailable = available.filter(matches)

        var sections: [(section: LibrarySection, items: [LibraryItemID])] = []
        if showStatusRow && q.isEmpty && !(updates.isEmpty && pendingRows.isEmpty && installedRows.isEmpty) {
            sections.append((.status, [.status]))
        }
        if !shownUpdates.isEmpty { sections.append((.updates, shownUpdates.map(\.id))) }
        if !shownInstalled.isEmpty { sections.append((.installed, shownInstalled.map(\.id))) }
        if !shownAvailable.isEmpty { sections.append((.available, shownAvailable.map(\.id))) }

        let shownIds = Set(sections.flatMap(\.items))
        rows = rows.filter { shownIds.contains($0.key) }
        return LibrarySnapshot(sections: sections, rows: rows, updateCount: updateCount)
    }

    // MARK: - Helpers (also used by the card for update rows: their meta line describes `candidate`)

    /// The comparison key of a manifest version: `buildVersion`, else `version`.
    static func key(_ v: LotsVersion) -> String { v.buildVersion ?? v.version }

    /// `LotsVersion.date` (ISO 8601) if present, else `buildVersion` parsed as UTC `yyyyMMddHHmmss`.
    static func buildDate(of v: LotsVersion) -> Date? {
        if let s = v.date {
            if let d = try? Date(s, strategy: .iso8601) { return d }
            if let d = try? Date(s, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return d }
        }
        return v.buildVersion.flatMap(parseBuildStamp)
    }

    /// Parses a dev build stamp, UTC `yyyyMMddHHmmss` (exactly 14 digits).
    static func parseBuildStamp(_ s: String) -> Date? {
        guard s.count == 14, s.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        let digits = Array(s)
        func int(_ r: Range<Int>) -> Int { Int(String(digits[r]))! }
        var c = DateComponents()
        c.year = int(0..<4); c.month = int(4..<6); c.day = int(6..<8)
        c.hour = int(8..<10); c.minute = int(10..<12); c.second = int(12..<14)
        guard (1...12).contains(c.month!), (1...31).contains(c.day!), c.hour! < 24, c.minute! < 60, c.second! < 61 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: c)
    }

    /// The manifest version whose buildVersion equals the installed CFBundleVersion and whose version
    /// equals CFBundleShortVersionString. First match in source → app → version order.
    static func matchingVersion(bundleId: String, version: String, build: String?, in sources: [LotsSource]) -> LotsVersion? {
        guard let build else { return nil }
        for source in sources {
            for app in source.apps where app.bundleIdentifier == bundleId {
                if let match = app.versions.first(where: { $0.buildVersion == build && $0.version == version }) {
                    return match
                }
            }
        }
        return nil
    }

    /// The newest version per bundle id across all sources, with the app entry that lists it.
    static func newestVersions(in sources: [LotsSource]) -> [String: (app: LotsApp, version: LotsVersion)] {
        var best: [String: (app: LotsApp, version: LotsVersion)] = [:]
        for source in sources {
            for app in source.apps {
                for version in app.versions {
                    if let current = best[app.bundleIdentifier],
                       !LotsBuildVersion.isNewer(key(version), than: key(current.version)) {
                        continue
                    }
                    best[app.bundleIdentifier] = (app, version)
                }
            }
        }
        return best
    }

    /// Canonical copy among installed copies of one bundle id: the one in `<bundleId>.app`, else the first
    /// by name (`localizedStandardCompare`, then folder). Same rule as `LotsInstallQueue.canonical(of:)`.
    static func canonical(of copies: [LibraryInstalledInput]) -> LibraryInstalledInput? {
        if let exact = copies.first(where: { $0.relativeBundlePath == "\($0.bundleId).app" }) { return exact }
        return copies.min { a, b in
            let order = a.name.localizedStandardCompare(b.name)
            if order != .orderedSame { return order == .orderedAscending }
            return a.relativeBundlePath < b.relativeBundlePath
        }
    }

    private static func cardState(_ task: LibraryTaskInput) -> CardState {
        switch task.phase {
        case .waiting, .done: return .waiting
        case .downloading: return .downloading(task.fraction)
        case .installing: return .installing(task.fraction)
        }
    }

    /// Name (`localizedStandardCompare`), then folder for installed rows or bundle id for available ones.
    private static func byNameThenPath(_ a: LibraryRow, _ b: LibraryRow) -> Bool {
        let order = a.name.localizedStandardCompare(b.name)
        if order != .orderedSame { return order == .orderedAscending }
        return tieBreak(a.id) < tieBreak(b.id)
    }

    private static func tieBreak(_ id: LibraryItemID) -> String {
        switch id {
        case .installed(let path): return path
        case .available(let bundleId): return bundleId
        case .pending(let taskID): return taskID.uuidString
        case .status: return ""
        }
    }
}

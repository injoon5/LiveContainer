//
//  LotsInstallQueue.swift
//  Lots: serial queue of downloads + installs through LCInstaller.
//
//  FROZEN INTERFACE (BOARD.md Contracts). Stub: the installer agent fills in the body.
//

import Foundation
import Combine

@MainActor
final class LotsInstallTask: ObservableObject, Identifiable {
    enum Kind {
        /// Replace this installed model in place (data kept) with `version` of `app`.
        case update(LCAppModel, LotsApp, LotsVersion)
        /// Fresh install of a manifest app.
        case install(LotsApp, LotsVersion)
        /// Local .ipa/.tipa (share sheet, Files). Replaces the canonical installed copy with the same bundle id, if any.
        case file(URL)
        /// `livecontainer://install?url=`. Same replace rule as `.file`.
        case remote(URL)
    }
    enum Phase: Hashable {
        case waiting, downloading, installing
        case finished(warning: String?)
        case failed(message: String)
        case cancelled
    }

    let id = UUID()
    let kind: Kind
    /// Parent progress, 100 units: download 70, install (decompress + sign) 30.
    let progress = Progress(totalUnitCount: 100)
    @Published fileprivate(set) var phase: Phase = .waiting
    /// Known up front for manifest tasks; after unzip for file/remote.
    @Published fileprivate(set) var bundleId: String?
    /// The installed model after `.finished`.
    @Published fileprivate(set) var resultModel: LCAppModel?
    /// Set by "Update all".
    var batchID: UUID?

    init(kind: Kind, batchID: UUID? = nil) {
        self.kind = kind
        self.batchID = batchID
    }

    /// Only while `.waiting` or `.downloading`.
    func cancel() {}
}

@MainActor
final class LotsInstallQueue: ObservableObject {
    static let shared = LotsInstallQueue()

    /// Waiting and active tasks, plus finished/failed/cancelled ones until `acknowledge(_:)`.
    @Published private(set) var tasks: [LotsInstallTask] = []

    /// Delegate set on models the installer creates. The UI sets this to `LotsAppActions.shared`.
    var modelDelegate: LCAppModelDelegate?

    @discardableResult
    func enqueue(_ kind: LotsInstallTask.Kind, batchID: UUID? = nil) -> LotsInstallTask {
        let t = LotsInstallTask(kind: kind, batchID: batchID)
        tasks.append(t)
        return t
    }

    /// The UI calls this after it has shown a finished/failed/cancelled task's outcome; removes it.
    func acknowledge(_ task: LotsInstallTask) {
        tasks.removeAll { $0 === task }
    }
}

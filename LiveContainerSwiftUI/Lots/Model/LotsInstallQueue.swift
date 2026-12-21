//
//  LotsInstallQueue.swift
//  Lots: serial queue of downloads + installs through LCInstaller.
//
//  Interface frozen in BOARD.md Contracts.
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

    fileprivate var downloadTask: URLSessionDownloadTask?
    fileprivate var cancelRequested = false

    init(kind: Kind, batchID: UUID? = nil) {
        self.kind = kind
        self.batchID = batchID
        switch kind {
        case .update(_, let app, _), .install(let app, _):
            bundleId = app.bundleIdentifier
        case .file, .remote:
            break
        }
    }

    /// Only while `.waiting` or `.downloading`.
    func cancel() {
        switch phase {
        case .waiting:
            cancelRequested = true
            phase = .cancelled
        case .downloading:
            cancelRequested = true
            downloadTask?.cancel()
        default:
            break
        }
    }

    /// The manifest version this task installs, for manifest kinds.
    fileprivate var manifestVersion: LotsVersion? {
        switch kind {
        case .update(_, _, let v), .install(_, let v): return v
        case .file, .remote: return nil
        }
    }
}

@MainActor
final class LotsInstallQueue: ObservableObject {
    static let shared = LotsInstallQueue()

    /// Waiting and active tasks, plus finished/failed/cancelled ones until `acknowledge(_:)`.
    @Published private(set) var tasks: [LotsInstallTask] = []

    /// Delegate set on models the installer creates. The UI sets this to `LotsAppActions.shared`.
    var modelDelegate: LCAppModelDelegate?

    private var isRunning = false

    @discardableResult
    func enqueue(_ kind: LotsInstallTask.Kind, batchID: UUID? = nil) -> LotsInstallTask {
        let t = LotsInstallTask(kind: kind, batchID: batchID)
        tasks.append(t)
        runNext()
        return t
    }

    /// The UI calls this after it has shown a finished/failed/cancelled task's outcome; removes it.
    func acknowledge(_ task: LotsInstallTask) {
        tasks.removeAll { $0 === task }
    }

    // MARK: - Running

    private func runNext() {
        guard !isRunning, let next = tasks.first(where: { $0.phase == .waiting }) else { return }
        isRunning = true
        Task { @MainActor in
            await run(next)
            isRunning = false
            runNext()
        }
    }

    private func run(_ task: LotsInstallTask) async {
        // It may have been cancelled between being picked and starting.
        guard task.phase == .waiting else { return }
        var downloaded: URL?
        var scopedURL: URL?
        var inboxFile: URL?
        defer {
            if let downloaded { try? FileManager.default.removeItem(at: downloaded) }
            scopedURL?.stopAccessingSecurityScopedResource()
            if let inboxFile { try? FileManager.default.removeItem(at: inboxFile) }
            task.downloadTask = nil
        }

        do {
            if DataManager.shared.model.multiLCStatus == 2 {
                throw "lc.appList.manageInPrimaryTip".loc
            }

            // 1. Get the .ipa on disk (70 units).
            let ipa: URL
            switch task.kind {
            case .update(_, _, let version), .install(_, let version):
                guard let url = URL(string: version.downloadURL) else { throw "lc.appList.urlInvalidError".loc }
                downloaded = try await download(url, for: task)
                ipa = downloaded!
            case .remote(let url):
                downloaded = try await download(url, for: task)
                ipa = downloaded!
            case .file(let url):
                let access = try Self.openLocalIpa(url)
                if access.didStartAccessing { scopedURL = access.url }
                if access.isInInbox { inboxFile = access.url }
                let done = Progress(totalUnitCount: 1)
                done.completedUnitCount = 1
                task.progress.addChild(done, withPendingUnitCount: 70)
                ipa = access.url
            }
            if task.cancelRequested {
                task.phase = .cancelled
                return
            }

            // 2. Install (30 units).
            task.phase = .installing
            let installProgress = Progress(totalUnitCount: 100)
            task.progress.addChild(installProgress, withPendingUnitCount: 30)
            let replacing: LCAppModel? = if case .update(let model, _, _) = task.kind { model } else { nil }
            let result = try await LCInstaller.install(ipa: ipa, progress: installProgress, delegate: modelDelegate) { options in
                Self.chooseReplacement(options, replacing: replacing)
            }
            guard let result else {
                // Hidden-app authentication was declined.
                task.phase = .cancelled
                return
            }

            task.bundleId = result.model.appInfo.bundleIdentifier()
            if let version = task.manifestVersion {
                result.model.appInfo.lotsInstalledVersion = version
            }
            task.resultModel = result.model

            var warning: String? = nil
            if let signError = result.signError {
                warning = result.signSucceeded
                    ? "\("lc.appList.signSuccessWithError".loc)\n\n\(signError)"
                    : signError.loc
            }
            task.phase = .finished(warning: warning)
        } catch {
            if task.cancelRequested || (error as? URLError)?.code == .cancelled {
                task.phase = .cancelled
            } else {
                task.phase = .failed(message: error.localizedDescription)
            }
        }
    }

    // MARK: - Replace policy (BOARD.md Contracts)

    /// `.update` replaces its model. Everything else replaces the canonical installed copy with the same
    /// bundle id without asking (data kept), else installs a new copy (`options[0]`).
    static func chooseReplacement(_ options: [AppReplaceOption], replacing: LCAppModel?) -> AppReplaceOption? {
        if let replacing, let match = options.first(where: { $0.appToReplace === replacing }) {
            return match
        }
        let candidates = options.compactMap(\.appToReplace)
        if let canonical = canonical(of: candidates),
           let match = options.first(where: { $0.appToReplace === canonical }) {
            return match
        }
        return options.first
    }

    /// Canonical copy among models sharing one bundle id: the one in `<bundleId>.app`, else the first by
    /// name (`localizedStandardCompare`, then folder). `LotsLibraryBuilder` uses the same rule.
    static func canonical(of models: [LCAppModel]) -> LCAppModel? {
        if let exact = models.first(where: { model in
            guard let id = model.appInfo.bundleIdentifier() else { return false }
            return model.appInfo.relativeBundlePath == "\(id).app"
        }) {
            return exact
        }
        return models.min { a, b in
            let order = (a.appInfo.displayName() ?? "").localizedStandardCompare(b.appInfo.displayName() ?? "")
            if order != .orderedSame { return order == .orderedAscending }
            return (a.appInfo.relativeBundlePath ?? "") < (b.appInfo.relativeBundlePath ?? "")
        }
    }

    // MARK: - Download

    private func download(_ url: URL, for task: LotsInstallTask) async throws -> URL {
        task.phase = .downloading
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("LotsDownload-\(UUID().uuidString).ipa")
        return try await withCheckedThrowingContinuation { (c: CheckedContinuation<URL, Error>) in
            let downloadTask = Self.makeDownloadTask(url: url, destination: destination) { c.resume(with: $0) }
            task.progress.addChild(downloadTask.progress, withPendingUnitCount: 70)
            task.downloadTask = downloadTask
            if task.cancelRequested {
                downloadTask.cancel()
            }
            downloadTask.resume()
        }
    }

    private nonisolated static func makeDownloadTask(
        url: URL, destination: URL,
        completion: @escaping @Sendable (Swift.Result<URL, Error>) -> Void
    ) -> URLSessionDownloadTask {
        URLSession.shared.downloadTask(with: url) { location, response, error in
            if let error {
                completion(.failure(error))
                return
            }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                let reason = HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
                completion(.failure("\(http.statusCode) \(reason)"))
                return
            }
            guard let location else {
                completion(.failure(URLError(.badServerResponse)))
                return
            }
            do {
                // The temp file is deleted when this handler returns, so move it now.
                try FileManager.default.moveItem(at: location, to: destination)
                completion(.success(destination))
            } catch {
                completion(.failure(error))
            }
        }
    }

    // MARK: - Local files

    private struct LocalIpa {
        var url: URL
        var didStartAccessing: Bool
        var isInInbox: Bool
    }

    /// Same checks as `LCAppListView.installFromUrl` for file URLs: extension, the share extension's
    /// bookmark, security-scoped access, and whether the file sits in Documents/Inbox (deleted afterwards).
    private static func openLocalIpa(_ url: URL) throws -> LocalIpa {
        var installUrl = url
        let fileExtension = installUrl.pathExtension.lowercased()
        if fileExtension != "ipa" && fileExtension != "tipa" {
            throw "lc.appList.urlFileIsNotIpaError".loc
        }

        let fm = FileManager.default
        var didStartAccessing = false
        if !fm.isReadableFile(atPath: installUrl.path),
           let bookmarkData = LCUtils.appGroupUserDefault.data(forKey: "LCLaunchExtensionFileBookmark") {
            do {
                var isStale = false
                let resolvedURL = try URL(
                    resolvingBookmarkData: bookmarkData,
                    options: URL.BookmarkResolutionOptions(rawValue: 1 << 10),
                    relativeTo: nil,
                    bookmarkDataIsStale: &isStale
                )
                installUrl = resolvedURL
                didStartAccessing = resolvedURL.startAccessingSecurityScopedResource()
            } catch {
                throw "Failed to resolve shared IPA bookmark: \(error.localizedDescription)"
            }
        }

        if !fm.isReadableFile(atPath: installUrl.path) && !didStartAccessing {
            didStartAccessing = installUrl.startAccessingSecurityScopedResource()
        }

        if !fm.isReadableFile(atPath: installUrl.path) && !didStartAccessing {
            throw "lc.appList.ipaAccessError".loc
        }

        var isInInbox = false
        if let documentsDirectory = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
            let inboxURL = documentsDirectory.appendingPathComponent("Inbox")
            isInInbox = installUrl.deletingLastPathComponent().standardizedFileURL == inboxURL.standardizedFileURL
        }
        return LocalIpa(url: installUrl, didStartAccessing: didStartAccessing, isInInbox: isInInbox)
    }
}

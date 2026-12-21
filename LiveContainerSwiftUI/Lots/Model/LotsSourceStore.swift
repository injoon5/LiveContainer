//
//  LotsSourceStore.swift
//  Lots: finds the Mac dev server over Bonjour (_lots._tcp) and fetches its manifest.
//
//  FROZEN INTERFACE (BOARD.md Contracts).
//
//  How it works:
//  - An NWBrowser browses `_lots._tcp` (with TXT records) for as long as the app runs.
//  - `refresh()` waits up to `browseTimeout` for a result, resolves each result to an address
//    (an NWConnection to the service endpoint, then `currentPath.remoteEndpoint`; IPv4 first),
//    and GETs `http://<address>:<port>/apps.json`. The server rewrites relative URLs with the Host
//    header, so requesting it by address gives URLs the phone can reach.
//  - The last good manifests are cached in Application Support and loaded at start.
//  - Local Network denial shows up as the browser waiting with a DNS PolicyDenied error.
//

import Foundation
import Combine
import Network

enum LotsSourceStatus: Equatable {
    /// Browsing, nothing found yet.
    case searching
    /// Found a Mac, fetching its manifest.
    case checking(macName: String)
    case ready(macName: String, checkedAt: Date)
    /// Browsing finished without finding a Mac (after the browse timeout).
    case notFound
    /// The user denied Local Network access.
    case localNetworkDenied
    case failed(macName: String, message: String)
}

@MainActor
final class LotsSourceStore: ObservableObject {
    static let shared = LotsSourceStore()

    @Published private(set) var status: LotsSourceStatus = .searching
    /// Fetched manifests, with absolute URLs (the server rewrites them). Cached on disk, so the last
    /// manifest is available at launch before the network answers.
    @Published private(set) var sources: [LotsSource] = []

    // MARK: Tuning (refresh() must return within 10 s)
    private static let browseTimeout: TimeInterval = 5
    private static let resolveTimeout: TimeInterval = 2.5
    private static let refreshBudget: TimeInterval = 9.5
    /// kDNSServiceErr_PolicyDenied (dns_sd.h): Local Network access is off for this app.
    private static let dnsPolicyDenied: Int32 = -65570

    private var started = false
    private var cacheLoaded = false
    private var browser: NWBrowser?
    private var browseResults: Set<NWBrowser.Result> = []
    private var browserDenied = false
    private var refreshTask: Task<Void, Never>?

    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 8
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    private struct Server: Sendable {
        let endpoint: NWEndpoint
        let macName: String
        let path: String
        /// "host.local:port" from the TXT record, tried before resolving the endpoint.
        let txtHostPort: String?
    }

    private enum StoreError: LocalizedError {
        case timedOut
        case unresolved
        case badStatus(Int)
        var errorDescription: String? {
            switch self {
            case .timedOut: return LotsStrings.sourceTimedOut
            case .unresolved: return LotsStrings.sourceUnresolved
            case .badStatus(let code): return LotsStrings.sourceHTTPStatus(code)
            }
        }
    }

    // MARK: Public

    /// Browses (if not already), resolves, fetches every found server's /apps.json. Returns within 10 s.
    /// Concurrent calls share one refresh.
    func refresh() async {
        loadCacheIfNeeded()
        if let running = refreshTask {
            await running.value
            return
        }
        let task = Task { await self.performRefresh() }
        refreshTask = task
        await task.value
        refreshTask = nil
    }

    /// Starts browsing and does a first refresh. Idempotent. Called once at launch by the UI.
    func start() {
        guard !started else { return }
        started = true
        loadCacheIfNeeded()
        startBrowserIfNeeded()
        Task { await self.refresh() }
    }

    // MARK: Refresh

    private func performRefresh() async {
        let deadline = Date().addingTimeInterval(Self.refreshBudget)
        startBrowserIfNeeded()

        if browseResults.isEmpty {
            status = browserDenied ? .localNetworkDenied : .searching
            let browseDeadline = Date().addingTimeInterval(Self.browseTimeout)
            while browseResults.isEmpty && !browserDenied && Date() < browseDeadline {
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
        }

        let servers = currentServers()
        guard !servers.isEmpty else {
            status = browserDenied ? .localNetworkDenied : .notFound
            return
        }
        status = .checking(macName: servers[0].macName)

        let session = self.session
        let remaining = max(1, deadline.timeIntervalSinceNow)
        var fetched: [(name: String, source: LotsSource)] = []
        var failures: [(name: String, message: String)] = []
        await withTaskGroup(of: (String, Result<LotsSource, Error>).self) { group in
            for server in servers {
                group.addTask {
                    do {
                        let source = try await Self.withTimeout(remaining) {
                            try await Self.fetch(server, session: session)
                        }
                        return (server.macName, .success(source))
                    } catch {
                        return (server.macName, .failure(error))
                    }
                }
            }
            for await (name, result) in group {
                switch result {
                case .success(let source): fetched.append((name, source))
                case .failure(let error): failures.append((name, error.localizedDescription))
                }
            }
        }

        if !fetched.isEmpty {
            fetched.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            sources = fetched.map(\.source)
            saveCache()
            status = .ready(macName: fetched[0].name, checkedAt: Date())
        } else if let failure = failures.first {
            // Keep the cached sources so installed apps still show their badges and notes.
            status = .failed(macName: failure.name, message: failure.message)
        } else {
            status = .notFound
        }
    }

    private func currentServers() -> [Server] {
        var byName: [String: Server] = [:]
        for result in browseResults {
            guard case let .service(serviceName, _, _, _) = result.endpoint else { continue }
            var macName = serviceName
            var path = LotsBonjour.manifestPath
            var txtHostPort: String?
            if case let .bonjour(txt) = result.metadata {
                if let name = txt[LotsBonjour.TXT.name], !name.isEmpty { macName = name }
                if let p = txt[LotsBonjour.TXT.manifestPath], p.hasPrefix("/") { path = p }
                if let host = txt[LotsBonjour.TXT.host], !host.isEmpty,
                   let port = txt[LotsBonjour.TXT.port], UInt16(port) != nil {
                    txtHostPort = "\(host):\(port)"
                }
            }
            // The same service can show up once per interface; keep one.
            if byName[serviceName] == nil {
                byName[serviceName] = Server(endpoint: result.endpoint, macName: macName, path: path, txtHostPort: txtHostPort)
            }
        }
        return byName.values.sorted { $0.macName.localizedStandardCompare($1.macName) == .orderedAscending }
    }

    // MARK: Network (nonisolated)

    private nonisolated static func fetch(_ server: Server, session: URLSession) async throws -> LotsSource {
        // 1. The Mac's mDNS name from TXT: the system resolver picks a working address (as IPA downloads do).
        if let txtHostPort = server.txtHostPort {
            do {
                let source = try await get("http://\(txtHostPort)\(server.path)", session: session)
                LotsRefreshLog.write("ok \(txtHostPort)")
                return source
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                LotsRefreshLog.write("txt host \(txtHostPort) failed: \(error)")
            }
        }
        // 2. Resolve the service endpoint to an address.
        let hostPort: String
        do {
            hostPort = try await withTimeout(resolveTimeout) { try await resolve(server.endpoint, ipv4Only: true) }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            LotsRefreshLog.write("resolve \(server.endpoint) (IPv4) failed: \(error)")
            do {
                hostPort = try await withTimeout(resolveTimeout) { try await resolve(server.endpoint, ipv4Only: false) }
            } catch {
                LotsRefreshLog.write("resolve \(server.endpoint) failed: \(error)")
                throw error
            }
        }
        do {
            let source = try await get("http://\(hostPort)\(server.path)", session: session)
            LotsRefreshLog.write("ok \(hostPort)")
            return source
        } catch {
            LotsRefreshLog.write("resolved \(hostPort) failed: \(error)")
            throw error
        }
    }

    private nonisolated static func get(_ urlString: String, session: URLSession) async throws -> LotsSource {
        guard let url = URL(string: urlString) else { throw StoreError.unresolved }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw StoreError.badStatus(http.statusCode)
        }
        return try JSONDecoder().decode(LotsSource.self, from: data)
    }

    /// Connects to the Bonjour service and returns "host:port" of the connected peer, formatted for a URL.
    private nonisolated static func resolve(_ endpoint: NWEndpoint, ipv4Only: Bool) async throws -> String {
        let params = NWParameters.tcp
        if ipv4Only, let ip = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ip.version = .v4
        }
        let connection = NWConnection(to: endpoint, using: params)
        let queue = DispatchQueue(label: "dev.lots.resolve")
        final class Once: @unchecked Sendable { var done = false }
        let once = Once()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
                @Sendable func finish(_ result: Result<String, Error>) {
                    guard !once.done else { return }
                    once.done = true
                    connection.stateUpdateHandler = nil
                    connection.cancel()
                    continuation.resume(with: result)
                }
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        if case let .hostPort(host, port)? = connection.currentPath?.remoteEndpoint {
                            finish(.success("\(urlHost(host)):\(port.rawValue)"))
                        } else {
                            finish(.failure(StoreError.unresolved))
                        }
                    case .waiting(let error), .failed(let error):
                        finish(.failure(error))
                    case .cancelled:
                        finish(.failure(CancellationError()))
                    default:
                        break
                    }
                }
                connection.start(queue: queue)
            }
        } onCancel: {
            connection.cancel()
        }
    }

    private nonisolated static func urlHost(_ host: NWEndpoint.Host) -> String {
        switch host {
        case .ipv4(let address):
            return "\(address)"
        case .ipv6(let address):
            // Link-local addresses carry a zone ("fe80::1%en0"); in a URL the % is escaped.
            let text = "\(address)".replacingOccurrences(of: "%", with: "%25")
            return "[\(text)]"
        case .name(let name, _):
            return name
        @unknown default:
            return "\(host)"
        }
    }

    private nonisolated static func withTimeout<T: Sendable>(_ seconds: TimeInterval,
                                                             _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                throw StoreError.timedOut
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw StoreError.timedOut }
            return first
        }
    }

    // MARK: Browser

    private func startBrowserIfNeeded() {
        guard browser == nil else { return }
        let params = NWParameters()
        params.includePeerToPeer = false
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: LotsBonjour.serviceType, domain: nil), using: params)
        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in self?.browserStateChanged(state) }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in self?.browseResultsChanged(results) }
        }
        self.browser = browser
        browser.start(queue: .main)
    }

    private func browserStateChanged(_ state: NWBrowser.State) {
        switch state {
        case .waiting(let error):
            handleBrowserError(error)
        case .failed(let error):
            handleBrowserError(error)
            // Restarted by the next refresh().
            browser?.cancel()
            browser = nil
        case .ready:
            let wasDenied = browserDenied
            browserDenied = false
            if wasDenied { Task { await self.refresh() } }
        default:
            break
        }
    }

    private func handleBrowserError(_ error: NWError) {
        guard case let .dns(code) = error, code == Self.dnsPolicyDenied else { return }
        browserDenied = true
        if refreshTask == nil && browseResults.isEmpty {
            status = .localNetworkDenied
        }
    }

    private func browseResultsChanged(_ results: Set<NWBrowser.Result>) {
        browseResults = results
        guard !results.isEmpty, refreshTask == nil else { return }
        switch status {
        case .searching, .notFound, .localNetworkDenied:
            // A Mac appeared after the last check gave up (or access was just granted).
            Task { await self.refresh() }
        default:
            break
        }
    }

    // MARK: Cache

    private static var cacheURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("Lots", isDirectory: true).appendingPathComponent("sources.json")
    }

    private func loadCacheIfNeeded() {
        guard !cacheLoaded else { return }
        cacheLoaded = true
        guard let url = Self.cacheURL, let data = try? Data(contentsOf: url),
              let cached = try? JSONDecoder().decode([LotsSource].self, from: data) else { return }
        if sources.isEmpty { sources = cached }
    }

    private func saveCache() {
        guard let url = Self.cacheURL else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(sources).write(to: url, options: .atomic)
        } catch {
            NSLog("[Lots] couldn't cache sources: \(error)")
        }
    }
}

/// Appends one line per refresh attempt to Application Support/Lots/refresh.log (kept under 64 KB), so a
/// failing refresh can be diagnosed from the Mac: `devicectl device copy from --domain-type appDataContainer`.
enum LotsRefreshLog {
    private static let queue = DispatchQueue(label: "dev.lots.refreshlog")

    static func write(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        queue.async {
            guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
            let dir = base.appendingPathComponent("Lots", isDirectory: true)
            let url = dir.appendingPathComponent("refresh.log")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               (attrs[.size] as? Int ?? 0) > 64 * 1024 {
                try? FileManager.default.removeItem(at: url)
            }
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(Data(line.utf8))
                try? handle.close()
            } else {
                try? Data(line.utf8).write(to: url)
            }
        }
    }
}

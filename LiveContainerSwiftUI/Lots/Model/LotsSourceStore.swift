//
//  LotsSourceStore.swift
//  Lots: finds the Mac dev server over Bonjour (_lots._tcp) and fetches its manifest.
//
//  FROZEN INTERFACE (BOARD.md Contracts). Stub: the model agent fills in the body.
//

import Foundation
import Combine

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

    /// Browses (if not already), resolves, fetches every found server's /apps.json. Returns within 10 s.
    func refresh() async {}

    /// Starts browsing and does a first refresh. Idempotent. Called once at launch by the UI.
    func start() {}
}

// COPIED from tools/Sources/LotsManifest/LotsManifest.swift (monorepo). Do not edit here; edit there and re-copy.
// LotsManifest: AltStore source format plus optional Lots fields.
// Foundation only, no Mac-specific code: this file is copied into the fork (host/LiveContainerSwiftUI/Lots/).
// FROZEN CONTRACT (see BOARD.md). Add optional fields only; never rename or remove.

import Foundation

public struct LotsSource: Codable, Hashable, Sendable {
    public var name: String
    public var identifier: String
    public var apps: [LotsApp]

    public init(name: String, identifier: String, apps: [LotsApp] = []) {
        self.name = name
        self.identifier = identifier
        self.apps = apps
    }

    public func app(bundleIdentifier: String) -> LotsApp? {
        apps.first { $0.bundleIdentifier == bundleIdentifier }
    }
}

public struct LotsApp: Codable, Hashable, Sendable {
    public var name: String
    public var bundleIdentifier: String
    public var iconURL: String?
    /// Newest first.
    public var versions: [LotsVersion]

    public init(name: String, bundleIdentifier: String, iconURL: String? = nil, versions: [LotsVersion] = []) {
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.iconURL = iconURL
        self.versions = versions
    }

    public var latest: LotsVersion? { versions.first }
}

public struct LotsVersion: Codable, Hashable, Sendable {
    /// CFBundleShortVersionString
    public var version: String
    /// CFBundleVersion. For dev pushes, a UTC timestamp `yyyyMMddHHmmss`, so it sorts as a number.
    public var buildVersion: String?
    /// ISO 8601
    public var date: String?
    /// Release notes.
    public var localizedDescription: String?
    /// Absolute URL when served. On disk (server store) it is relative to the server root, e.g. `ipa/com.me.app/20261221153000.ipa`.
    public var downloadURL: String
    public var size: Int?
    public var lots: LotsVersionInfo?

    public init(version: String, buildVersion: String? = nil, date: String? = nil,
                localizedDescription: String? = nil, downloadURL: String, size: Int? = nil,
                lots: LotsVersionInfo? = nil) {
        self.version = version
        self.buildVersion = buildVersion
        self.date = date
        self.localizedDescription = localizedDescription
        self.downloadURL = downloadURL
        self.size = size
        self.lots = lots
    }
}

public struct LotsVersionInfo: Codable, Hashable, Sendable {
    public enum Channel: String, Codable, Sendable { case dev, release }
    public var channel: Channel
    public var commit: String?
    public var dirty: Bool?
    /// Project name from lots.json, for display on the Mac side.
    public var project: String?

    public init(channel: Channel, commit: String? = nil, dirty: Bool? = nil, project: String? = nil) {
        self.channel = channel
        self.commit = commit
        self.dirty = dirty
        self.project = project
    }
}

public enum LotsBuildVersion {
    /// Compares CFBundleVersion strings: numeric when both are all digits, otherwise dot-separated numeric components.
    /// Returns true when `candidate` is newer than `installed`.
    public static func isNewer(_ candidate: String, than installed: String) -> Bool {
        let a = components(candidate), b = components(installed)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    private static func components(_ s: String) -> [UInt64] {
        s.split(separator: ".").map { UInt64($0.filter(\.isNumber)) ?? 0 }
    }
}

/// Bonjour contract for the Mac dev server.
public enum LotsBonjour {
    public static let serviceType = "_lots._tcp"
    public static let defaultPort: UInt16 = 7878
    /// TXT record keys.
    public enum TXT {
        /// Protocol version, currently "1".
        public static let version = "v"
        /// Path of the manifest, "/apps.json".
        public static let manifestPath = "path"
        /// Mac's computer name, for display.
        public static let name = "name"
        /// Mac's mDNS host name ("Injoons-MacBook-Pro.local"). Clients fetch from http://<host>:<port> first.
        public static let host = "host"
        /// Listening port, as a decimal string.
        public static let port = "port"
    }
    public static let manifestPath = "/apps.json"
}

import AppKit
import Foundation

struct Mapping: Codable, Identifiable, Hashable {
    var id = UUID()
    var remote: String
    var local: String
    var share: String
}

enum Outcome {
    case revealed(String)
    case parent(String, wanted: String)
    case notMounted([String])
    case notResponding([String])
    case notFound(String)
    case notOn(String, system: String)
    case ambiguous([String])
    case empty

    var message: String? {
        switch self {
        case .revealed: return nil
        case .parent(let p, _): return "Closest match: \(p)"
        case .notMounted(let shares): return "Not mounted: \(shares.joined(separator: ", "))"
        case .notResponding(let systems): return "Not responding: \(systems.joined(separator: ", "))"
        case .notFound(let p): return "Not found: \(p)"
        case .notOn(let p, let system): return "Not on \(system): \(p)"
        case .ambiguous(let hits): return "Several matches, add a mapping: \(hits.joined(separator: ", "))"
        case .empty: return "No path"
        }
    }
}

/// Path cleaning and resolution. Synchronous; may block while mounting (call off the main thread).
struct Resolver {
    var mappings: [Mapping]
    var server: String
    var currentMounts: () -> [Mount] = Mount.current

    var probe = FileProbe.shared

    /// Systems that timed out during one lookup.
    private final class Unresponsive { var names: [String] = [] }
    private var unresponsive = Unresponsive()

    init(mappings: [Mapping], server: String, currentMounts: @escaping () -> [Mount] = Mount.current,
         probe: FileProbe = .shared) {
        self.mappings = mappings
        self.server = server
        self.currentMounts = currentMounts
        self.probe = probe
    }

    private func kind(_ p: String) -> FileProbe.Kind {
        let mount = networkMounts()
            .filter { Self.remainder(p, below: $0.mountPoint) != nil }
            .max { $0.mountPoint.count < $1.mountPoint.count }
        if let kind = probe.kind(of: p, volume: mount?.mountPoint ?? p) { return kind }
        let name = mount.map { MountedSystem.displayName($0.host) } ?? p
        if !unresponsive.names.contains(name) { unresponsive.names.append(name) }
        return .missing
    }

    private func exists(_ p: String) -> Bool { kind(p) != .missing }

    /// Runs one lookup. If a system timed out, a miss or a nearby folder proves nothing, so say that instead.
    private func reportingTimeouts(_ lookup: (Resolver) -> (Outcome, String)) -> (Outcome, String) {
        var fresh = self
        fresh.unresponsive = Unresponsive()
        let (outcome, cleaned) = lookup(fresh)
        let names = fresh.unresponsive.names
        switch outcome {
        case .revealed, .ambiguous: return (outcome, cleaned)
        default: return (names.isEmpty ? outcome : .notResponding(names), cleaned)
        }
    }

    // MARK: Rule 1: clean

    /// First non-empty line, without quotes or a file:// scheme.
    private func unwrap(_ raw: String) -> String {
        let line = raw.split(whereSeparator: \.isNewline)
            .map(String.init)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        var p = line.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'`")))

        if p.lowercased().hasPrefix("file://") {
            if let url = URL(string: p), url.isFileURL {
                p = url.path
            } else {
                p = String(p.dropFirst("file://".count))
                p = p.removingPercentEncoding ?? p
            }
        }

        return p
    }

    /// `file.swift:12:3` → `file.swift`, or nil without such a suffix.
    private func droppingLineSuffix(_ p: String) -> String? {
        guard let r = p.range(of: #":\d+(:\d+)?$"#, options: .regularExpression) else { return nil }
        return String(p[..<r.lowerBound])
    }

    func clean(_ raw: String) -> String {
        var p = unwrap(raw)
        if !exists(p), let shorter = droppingLineSuffix(p) { p = shorter }

        if p == "~" || p.hasPrefix("~/") {
            let rest = String(p.dropFirst())
            let local = NSHomeDirectory() + rest
            if exists(local) {
                p = local
            } else {
                let user = server.contains("@") ? String(server.prefix { $0 != "@" }) : ""
                p = (remoteHome(mappings, user: user) ?? NSHomeDirectory()) + rest
            }
        }

        if p.count > 1, p.hasSuffix("/") { p.removeLast() }
        return p
    }

    /// What `~` means on a server: a mapped home folder, else /home/<user>.
    private func remoteHome(_ mappings: [Mapping], user: String) -> String? {
        mappings.map { Self.trimSlash($0.remote) }
            .first { $0.range(of: #"^/(home|Users)/[^/]+$"#, options: .regularExpression) != nil }
            ?? (user.isEmpty ? nil : "/home/\(user)")
    }

    private static func trimSlash(_ p: String) -> String {
        p.count > 1 && p.hasSuffix("/") ? String(p.dropLast()) : p
    }

    /// The part of `path` below `prefix` ("" when equal), or nil when it is not below it.
    static func remainder(_ path: String, below prefix: String) -> String? {
        let prefix = trimSlash(prefix)
        if prefix.isEmpty { return nil }
        if prefix == "/" { return path == "/" ? "" : path }
        if path == prefix { return "" }
        return path.hasPrefix(prefix + "/") ? String(path.dropFirst(prefix.count)) : nil
    }

    // MARK: Mounts

    private func networkMounts() -> [Mount] { currentMounts().filter { !$0.isLocal } }

    /// Local root for a mapping, or nil when its share is not mounted.
    func localRoot(_ m: Mapping, mounts: [Mount]) -> String? {
        if !m.share.isEmpty,
           let mount = mounts.first(where: { $0.share.caseInsensitiveCompare(m.share) == .orderedSame }) {
            if m.local == mount.mountPoint || !exists(m.local) { return mount.mountPoint }
        }
        return exists(m.local) ? m.local : nil
    }

    func smbURL(for share: String, mounts: [Mount]) -> URL? {
        let shares = Set(mappings.map { $0.share.lowercased() })
        let host = mounts.first { shares.contains($0.share.lowercased()) }?.userHost ?? server
        guard !host.isEmpty else { return nil }
        let enc = share.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? share
        return URL(string: "smb://\(host)/\(enc)")
    }

    // MARK: Explicit system

    /// Resolves `raw` strictly inside the chosen system: no other system is searched, nothing gets
    /// mounted, and a miss is reported instead of falling back to a nearby folder.
    func resolve(_ raw: String, on target: Target) -> (Outcome, String) {
        reportingTimeouts { $0.lookUp(raw, on: target) }
    }

    private func lookUp(_ raw: String, on target: Target) -> (Outcome, String) {
        let p = unwrap(raw)
        guard !p.isEmpty else { return (.empty, p) }
        guard let system = MountedSystem.group(currentMounts()).first(where: { $0.id == target.id }) else {
            return (.notMounted([target.name]), p)
        }
        let full = absolute(p, on: system)
        var outcome = locate(full, on: system)
        // A real file may end in ":12", so only drop a line number when the full name is missing.
        if case .notOn = outcome, let shorter = droppingLineSuffix(full) {
            outcome = locate(shorter, on: system)
            return (outcome, shorter)
        }
        return (outcome, full)
    }

    private func mappings(on system: MountedSystem) -> [(remote: String, root: String)] {
        var out: [(String, String)] = []
        for mount in system.mounts where mount.mountPoint != "/" {
            for m in mappings {
                let sameShare = !m.share.isEmpty && !mount.isLocal
                    && m.share.caseInsensitiveCompare(mount.share) == .orderedSame
                if Self.remainder(m.local, below: mount.mountPoint) != nil {
                    out.append((m.remote, Self.trimSlash(m.local)))
                } else if sameShare {
                    // Same share name, other mount point (/Volumes/home-1): keep any subfolder.
                    let sub = Self.remainder(m.local, below: "/Volumes/" + m.share) ?? ""
                    out.append((m.remote, mount.mountPoint + Self.trimSlash(sub)))
                }
            }
            if let export = mount.exportPath { out.append((export, mount.mountPoint)) }
        }
        return out
    }

    /// Expands `~`, anchors relative paths and collapses `..` so a path cannot leave its system.
    private func absolute(_ path: String, on system: MountedSystem) -> String {
        var p = path
        if p == "~" || p.hasPrefix("~/") {
            let known = mappings(on: system).map { Mapping(remote: $0.remote, local: $0.root, share: "") }
            let user = system.mounts.first { !$0.user.isEmpty }?.user ?? ""
            let home = system.isRemote ? remoteHome(known, user: user) : NSHomeDirectory()
            p = (home ?? "") + p.dropFirst()
        }
        var parts: [Substring] = []
        for part in p.split(separator: "/") where part != "." {
            if part == ".." { _ = parts.popLast() } else { parts.append(part) }
        }
        return "/" + parts.joined(separator: "/")
    }

    private func locate(_ p: String, on system: MountedSystem) -> Outcome {
        let miss = Outcome.notOn(p, system: system.name)
        if system.isThisMac { return exists(p) ? .revealed(p) : miss }

        // Already a local path into this system, e.g. /Volumes/home/file
        if system.mounts.contains(where: { Self.remainder(p, below: $0.mountPoint) != nil }), exists(p) {
            return .revealed(p)
        }

        // The most specific mapping decides. Without one, the path is relative to a share's root.
        let matches = mappings(on: system).compactMap { m in
            Self.remainder(p, below: m.remote).map { (length: Self.trimSlash(m.remote).count, path: m.root + $0) }
        }
        let paths: [String]
        if let longest = matches.map(\.length).max() {
            paths = matches.filter { $0.length == longest }.map(\.path)
        } else {
            paths = system.mounts.map { p == "/" ? $0.mountPoint : $0.mountPoint + p }
        }
        let hits = Set(paths).filter(exists).sorted()
        return hits.count > 1 ? .ambiguous(hits) : hits.first.map { .revealed($0) } ?? miss
    }

    // MARK: Automatic (rules 2–7)

    func resolve(_ raw: String, mount: Bool = true) -> (Outcome, String) {
        reportingTimeouts { $0.lookUp(raw, mount: mount) }
    }

    private func lookUp(_ raw: String, mount: Bool) -> (Outcome, String) {
        let p = clean(raw)
        guard !p.isEmpty else { return (.empty, p) }

        // Rule 2: exists locally as-is
        if p.hasPrefix("/"), exists(p) { return (.revealed(p), p) }
        guard p.hasPrefix("/") else { return (.notFound(p), p) }

        var mounts = networkMounts()
        var attempt = candidates(p, mounts: mounts)
        if let hit = attempt.paths.first(where: exists) { return (.revealed(hit), p) }

        // Rule 7: mount missing shares and retry once
        if mount, !attempt.unmounted.isEmpty {
            for share in attempt.unmounted {
                if let url = smbURL(for: share, mounts: mounts) { Self.openSMB(url) }
            }
            let deadline = Date().addingTimeInterval(20)
            repeat {
                Thread.sleep(forTimeInterval: 0.5)
                mounts = networkMounts()
                attempt = candidates(p, mounts: mounts)
            } while !attempt.unmounted.isEmpty && Date() < deadline
            if let hit = attempt.paths.first(where: exists) { return (.revealed(hit), p) }
        }

        // Rule 6: closest existing parent
        if attempt.matched {
            let best = zip(attempt.paths, attempt.roots)
                .compactMap { closestParent($0, floor: $1) }
                .max { $0.count < $1.count }
            if let best { return (.parent(best, wanted: p), p) }
            if !attempt.unmounted.isEmpty { return (.notMounted(attempt.unmounted), p) }
        } else if let parent = closestParent(p, floor: "/") {
            return (.parent(parent, wanted: p), p)
        }
        return (.notFound(p), p)
    }

    /// Rules 3–5: map remote prefixes (longest first) to local paths.
    private func candidates(_ p: String, mounts: [Mount])
        -> (paths: [String], roots: [String], unmounted: [String], matched: Bool) {
        var paths: [String] = [], roots: [String] = [], unmounted: [String] = []
        var matched = false
        for m in mappings.sorted(by: { $0.remote.count > $1.remote.count }) {
            guard let rest = Self.remainder(p, below: m.remote) else { continue }
            matched = true
            if let root = localRoot(m, mounts: mounts) {
                paths.append(root + rest)
                roots.append(root)
            } else if !m.share.isEmpty, !unmounted.contains(m.share) {
                unmounted.append(m.share)
            }
        }
        return (paths, roots, unmounted, matched)
    }

    private func closestParent(_ path: String, floor: String) -> String? {
        var dir = (path as NSString).deletingLastPathComponent
        let blocked: Set<String> = ["/", "/Volumes"]
        while dir.count >= floor.count, !blocked.contains(dir) {
            if kind(dir) == .directory { return dir }
            let up = (dir as NSString).deletingLastPathComponent
            if up == dir { break }
            dir = up
        }
        return nil
    }

    static func openSMB(_ url: URL) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-g", url.absoluteString]
        try? task.run()
    }

    // MARK: Finder

    static func perform(_ outcome: Outcome) {
        switch outcome {
        case .revealed(let p):
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)])
        case .parent(let p, _):
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: p)
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.activate()
        default:
            break
        }
    }
}

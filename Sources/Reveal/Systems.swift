import Foundation

/// One mounted filesystem.
struct Mount: Hashable {
    var mountPoint: String
    var isLocal: Bool
    var user: String = ""
    var host: String = ""     // as reported by the kernel, e.g. nas._smb._tcp.local
    var share: String = ""    // SMB/AFP share name, or the exported path for NFS/SSHFS

    var userHost: String { user.isEmpty ? host : "\(user)@\(host)" }

    /// Exported path when the server reports one (NFS, SSHFS): an exact remote prefix.
    var exportPath: String? { share.hasPrefix("/") ? share : nil }

    /// Splits a kernel mount source: `//user@host/share`, `host:/export` or `https://host/path`.
    static func parseSource(_ from: String) -> (user: String, host: String, share: String)? {
        var s = from
        var authority: String, share: String
        if let scheme = s.range(of: "://") { s = "//" + s[scheme.upperBound...] }
        if s.hasPrefix("//") {
            s.removeFirst(2)
            guard let slash = s.firstIndex(of: "/") else { return nil }
            authority = String(s[..<slash])
            share = String(s[s.index(after: slash)...])
            share = share.removingPercentEncoding ?? share
        } else if let sep = s.range(of: ":/") {
            authority = String(s[..<sep.lowerBound])
            share = "/" + s[sep.upperBound...]
        } else {
            return nil
        }
        var user = ""
        if let at = authority.lastIndex(of: "@") {
            user = String(authority[..<at])
            authority = String(authority[authority.index(after: at)...])
        }
        guard !authority.isEmpty else { return nil }
        return (user, authority, share)
    }

    /// Everything a user would recognise as a place: this Mac, external volumes, network mounts.
    static func current() -> [Mount] {
        // getfsstat fills our own buffer; getmntinfo's shared one is not thread-safe.
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return [] }
        var buf = Array(repeating: statfs(), count: Int(count) + 8)
        let n = getfsstat(&buf, Int32(buf.count * MemoryLayout<statfs>.stride), MNT_NOWAIT)
        guard n > 0 else { return [] }

        return buf.prefix(Int(n)).compactMap { entry in
            var s = entry
            let type = cString(&s.f_fstypename)
            let from = cString(&s.f_mntfromname)
            let on = cString(&s.f_mntonname)
            let flags = Int32(bitPattern: s.f_flags)
            if on == "/" { return Mount(mountPoint: on, isLocal: true) }
            guard !["autofs", "devfs"].contains(type), !on.contains("/.") else { return nil }
            if flags & MNT_LOCAL != 0 {
                guard on.hasPrefix("/Volumes/"), flags & MNT_DONTBROWSE == 0 else { return nil }
                return Mount(mountPoint: on, isLocal: true)
            }
            guard let src = parseSource(from) else {
                return Mount(mountPoint: on, isLocal: false, host: (on as NSString).lastPathComponent)
            }
            return Mount(mountPoint: on, isLocal: false, user: src.user, host: src.host, share: src.share)
        }
    }

    private static func cString<T>(_ tuple: inout T) -> String {
        withUnsafePointer(to: &tuple) {
            $0.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<T>.size) { String(cString: $0) }
        }
    }
}

/// A system the user explicitly picked. Kept separate from its mounts so it survives a disconnect.
struct Target: Codable, Hashable {
    var id: String
    var name: String
}

/// This Mac, an external volume, or a server with all of its mounted shares.
struct MountedSystem: Identifiable, Hashable {
    var target: Target
    var mounts: [Mount]

    var id: String { target.id }
    var name: String { target.name }
    var isThisMac: Bool { mounts.contains { $0.mountPoint == "/" } }
    var isRemote: Bool { mounts.contains { !$0.isLocal } }
    var symbol: String { isThisMac ? "laptopcomputer" : isRemote ? "server.rack" : "externaldrive" }

    static func group(_ mounts: [Mount]) -> [MountedSystem] {
        var systems: [MountedSystem] = []
        for m in mounts {
            let target: Target
            if m.mountPoint == "/" {
                target = Target(id: "local:/", name: "This Mac")
            } else if m.isLocal {
                target = Target(id: "local:" + m.mountPoint, name: (m.mountPoint as NSString).lastPathComponent)
            } else {
                target = Target(id: "host:" + m.host.lowercased(), name: displayName(m.host))
            }
            if let i = systems.firstIndex(where: { $0.id == target.id }) {
                systems[i].mounts.append(m)
            } else {
                systems.append(MountedSystem(target: target, mounts: [m]))
            }
        }
        func rank(_ s: MountedSystem) -> Int { s.isThisMac ? 0 : s.isRemote ? 1 : 2 }
        return systems.sorted {
            (rank($0), $0.name.lowercased(), $0.id) < (rank($1), $1.name.lowercased(), $1.id)
        }
    }

    /// `my%20nas._smb._tcp.local` → `my nas`
    static func displayName(_ host: String) -> String {
        var h = host.lowercased().removingPercentEncoding ?? host.lowercased()
        if let r = h.range(of: #"\._[a-z]+\._tcp\..*$"#, options: .regularExpression) { h.removeSubrange(r) }
        if h.hasSuffix(".local") { h.removeLast(".local".count) }
        return h
    }
}

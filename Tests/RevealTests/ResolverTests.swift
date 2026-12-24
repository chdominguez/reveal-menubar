import XCTest
@testable import Reveal

final class ResolverTests: XCTestCase {
    private var tmp = ""
    private var nasA: Mount!, nasB: Mount!

    override func setUpWithError() throws {
        tmp = NSTemporaryDirectory() + "reveal-" + UUID().uuidString
        nasA = Mount(mountPoint: tmp + "/home", isLocal: false, user: "ana", host: "alpha._smb._tcp.local", share: "home")
        nasB = Mount(mountPoint: tmp + "/home-1", isLocal: false, user: "ana", host: "beta.local", share: "home")
        try touch("/home/docs/a.txt")
        try touch("/home-1/docs/a.txt")
        try touch("/home-1/only-b.txt")
    }

    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    private func touch(_ path: String) throws {
        let url = URL(fileURLWithPath: tmp + path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: url)
    }

    private func resolver(_ mounts: [Mount]) -> Resolver {
        Resolver(mappings: [Mapping(remote: "/home/ana", local: tmp + "/home", share: "home")],
                 server: "", currentMounts: { mounts })
    }

    private func resolve(_ path: String, on mount: Mount, mounts: [Mount]? = nil) -> String {
        let target = MountedSystem.group([mount])[0].target
        switch resolver(mounts ?? [nasA, nasB]).resolve(path, on: target).0 {
        case .revealed(let p): return p.replacingOccurrences(of: tmp, with: "")
        case .notOn: return "notOn"
        case .notMounted: return "notMounted"
        case .ambiguous: return "ambiguous"
        default: return "other"
        }
    }

    func testSamePathResolvesOnChosenSystem() {
        XCTAssertEqual(resolve("/home/ana/docs/a.txt", on: nasA), "/home/docs/a.txt")
        XCTAssertEqual(resolve("/home/ana/docs/a.txt", on: nasB), "/home-1/docs/a.txt")
    }

    func testNeverFallsBack() {
        XCTAssertEqual(resolve("/home/ana/only-b.txt", on: nasA), "notOn")
        XCTAssertEqual(resolve("/home/ana/docs/missing.txt", on: nasA), "notOn")
        XCTAssertEqual(resolve("/home/ana/docs/a.txt", on: nasB, mounts: [nasA]), "notMounted")
    }

    func testCleaning() {
        XCTAssertEqual(resolve("'~/docs/a.txt:12:3'\n", on: nasB), "/home-1/docs/a.txt")
        XCTAssertEqual(resolve("/docs/a.txt", on: nasB), "/home-1/docs/a.txt")
        XCTAssertEqual(resolve("/home/ana/../../../home-1/only-b.txt", on: nasA), "notOn")
    }

    func testUnmappedPathOnTwoSharesIsAmbiguous() throws {
        try touch("/media/docs/a.txt")
        let media = Mount(mountPoint: tmp + "/media", isLocal: false, host: nasA.host, share: "media")
        XCTAssertEqual(resolve("/docs/a.txt", on: nasA, mounts: [nasA, media]), "ambiguous")
    }

    func testExportedPathNeedsNoMapping() throws {
        try touch("/srv/film.mkv")
        let nfs = Mount(mountPoint: tmp + "/srv", isLocal: false, host: "gamma", share: "/export/srv")
        XCTAssertEqual(resolve("/export/srv/film.mkv", on: nfs, mounts: [nasA, nfs]), "/srv/film.mkv")
    }

    func testParseSource() {
        let smb = Mount.parseSource("//ana@My%20NAS._smb._tcp.local/My%20Files")!
        XCTAssertEqual([smb.user, smb.host, smb.share], ["ana", "My%20NAS._smb._tcp.local", "My Files"])
        XCTAssertEqual(MountedSystem.displayName(smb.host), "my nas")
        let nfs = Mount.parseSource("nas:/export/a")!
        XCTAssertEqual([nfs.user, nfs.host, nfs.share], ["", "nas", "/export/a"])
        XCTAssertNil(Mount.parseSource("map auto_home"))
    }

    func testSharesAreGroupedByServer() {
        var other = nasA!
        other.share = "media"; other.mountPoint = "/Volumes/media"
        let systems = MountedSystem.group([nasB, nasA, other, Mount(mountPoint: "/", isLocal: true)])
        XCTAssertEqual(systems.map(\.name), ["This Mac", "alpha", "beta"])
        XCTAssertEqual(systems[1].mounts.count, 2)
    }

    func testAutomaticStillUsesMappings() {
        guard case .revealed(let p) = resolver([nasA]).resolve("/home/ana/docs/a.txt", mount: false).0 else {
            return XCTFail()
        }
        XCTAssertEqual(p, tmp + "/home/docs/a.txt")
    }

    // MARK: Frozen shares

    func testFrozenShareTimesOutAndOthersStillWork() {
        let thaw = DispatchSemaphore(value: 0)
        let frozen = nasB.mountPoint + "/"
        let probe = FileProbe(timeout: 0.2) { path in
            if path.hasPrefix(frozen) { thaw.wait(); thaw.signal() }
            return FileProbe.stat(path)
        }
        var r = resolver([nasA, nasB])
        r.probe = probe
        let a = MountedSystem.group([nasA])[0].target, b = MountedSystem.group([nasB])[0].target

        guard case .notResponding(let names) = r.resolve("/home/ana/docs/a.txt", on: b).0 else { return XCTFail() }
        XCTAssertEqual(names, ["beta"])
        guard case .revealed = r.resolve("/home/ana/docs/a.txt", on: a).0 else { return XCTFail() }

        // Known to be frozen: fails at once
        let start = Date()
        guard case .notResponding = r.resolve("/home/ana/docs/a.txt", on: b).0 else { return XCTFail() }
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.15)

        // Works again once the share recovers
        thaw.signal()
        let recovered = expectation(description: "recovered")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { recovered.fulfill() }
        wait(for: [recovered], timeout: 2)
        guard case .revealed = r.resolve("/home/ana/docs/a.txt", on: b).0 else { return XCTFail() }
    }

    func testAutomaticDoesNotOfferParentWhenShareIsFrozen() {
        let probe = FileProbe(timeout: 0.1) { path in
            if path.hasSuffix("/slow.txt") { Thread.sleep(forTimeInterval: 0.5) }
            return FileProbe.stat(path)
        }
        var r = resolver([nasA])
        r.probe = probe
        guard case .notResponding = r.resolve("/home/ana/docs/slow.txt", mount: false).0 else {
            return XCTFail()
        }
    }
}

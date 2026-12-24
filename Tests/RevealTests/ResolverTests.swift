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
}

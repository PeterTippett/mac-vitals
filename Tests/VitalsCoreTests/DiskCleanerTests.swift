import XCTest
@testable import VitalsCore

final class DiskCleanerTests: XCTestCase {
    var root = ""
    var repo: String { root + "/code/app" }
    var cleaner: DiskCleaner {
        var c = DiskCleaner(home: root, projectRoots: [root + "/code"])
        c.minimumBytes = 1
        return c
    }

    override func setUpWithError() throws {
        root = "/private/tmp/vitals-test-\(UUID().uuidString)"
        try write("code/app/.gitignore", "build/\nnode_modules/\ndist/\n")
        try write("code/app/src/main.swift", "source")
        git("init", "-q"); git("add", "."); commit()
        age(repo + "/.git")
    }

    override func tearDown() { try? FileManager.default.removeItem(atPath: root) }

    func write(_ rel: String, _ text: String = String(repeating: "x", count: 9000)) throws {
        let path = root + "/" + rel
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try text.write(toFile: path, atomically: true, encoding: .utf8)
    }
    func git(_ a: String...) { XCTAssertEqual(DiskCleaner.run("/usr/bin/git", ["-C", repo] + a)?.status, 0) }
    func commit() { git("-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", "commit", "-qm", "x") }
    /// Makes everything under a path ten days old.
    func age(_ path: String) {
        _ = DiskCleaner.run("/usr/bin/find", [path, "-exec", "touch", "-h", "-t", stamp, "{}", "+"])
    }
    var stamp: String {
        let f = DateFormatter(); f.dateFormat = "yyyyMMddHHmm"
        return f.string(from: Date().addingTimeInterval(-10 * 86_400))
    }
    func names(_ items: [CleanupItem]) -> [String] { items.map(\.name).sorted() }
    func exists(_ rel: String) -> Bool { FileManager.default.fileExists(atPath: root + "/" + rel) }

    func testFindsAndRemovesOnlyIgnoredOutput() throws {
        try write("code/app/build/out.o"); try write("code/app/node_modules/a/index.js")
        age(repo)
        let found = cleaner.scan()
        XCTAssertEqual(names(found), ["app/build", "app/node_modules"])
        XCTAssertTrue(found.allSatisfy { $0.isIdle(days: 3) && $0.blocked == nil })
        let r = cleaner.clean(found, idleDays: 3)
        XCTAssertEqual(r.cleaned.count, 2, "\(r.skipped)")
        XCTAssertFalse(exists("code/app/build")); XCTAssertFalse(exists("code/app/node_modules"))
        XCTAssertTrue(exists("code/app/src/main.swift"))
    }

    func testLeavesFoldersGitDoesNotIgnore() throws {
        try write("code/app/target/notes.txt")
        XCTAssertEqual(names(cleaner.scan()), [])
    }

    func testLeavesIgnoredFolderWithTrackedFile() throws {
        try write("code/app/dist/kept.js"); git("add", "-f", "dist/kept.js"); commit()
        XCTAssertEqual(names(cleaner.scan()), [])
    }

    func testLeavesFoldersOutsideGit() throws {
        try write("code/loose/build/thesis.txt")
        XCTAssertEqual(names(cleaner.scan()), [])
    }

    func testLeavesIgnoredFolderHoldingAnotherCheckout() throws {
        try write("code/app/build/other/.git/HEAD", "ref: refs/heads/x")
        XCTAssertEqual(names(cleaner.scan()), [])
    }

    func testDoesNotFollowLinks() throws {
        try write("elsewhere/precious.txt")
        try FileManager.default.createSymbolicLink(atPath: repo + "/build", withDestinationPath: root + "/elsewhere")
        XCTAssertEqual(names(cleaner.scan()), [])
        try FileManager.default.removeItem(atPath: repo + "/build")
        try write("code/app/build/out.o")
        try FileManager.default.createSymbolicLink(atPath: repo + "/build/link", withDestinationPath: root + "/elsewhere")
        age(repo)
        XCTAssertEqual(cleaner.clean(cleaner.scan(), idleDays: 3).cleaned.count, 1)
        XCTAssertTrue(exists("elsewhere/precious.txt"))
    }

    func testRecentBuildIsNotIdleAndIsRefused() throws {
        try write("code/app/build/out.o")
        let found = cleaner.scan()
        XCTAssertEqual(found.count, 1)
        XCTAssertFalse(found[0].isIdle(days: 3))
        XCTAssertEqual(cleaner.clean(found, idleDays: 3).cleaned.count, 0)
        XCTAssertTrue(exists("code/app/build/out.o"))
    }

    func testRefusesWhenFilesBecomeTrackedAfterScan() throws {
        try write("code/app/build/out.o"); age(repo)
        let found = cleaner.scan()
        git("add", "-f", "build/out.o"); commit(); age(repo)
        XCTAssertEqual(cleaner.clean(found, idleDays: 3).cleaned.count, 0)
        XCTAssertTrue(exists("code/app/build/out.o"))
    }

    func testRunningProgramInProjectBlocksIt() throws {
        try write("code/app/build/out.o"); age(repo)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sleep"); p.arguments = ["60"]
        p.currentDirectoryURL = URL(fileURLWithPath: repo)
        try p.run(); defer { p.terminate() }
        let found = cleaner.scan()
        XCTAssertNotNil(found.first?.blocked)
        XCTAssertEqual(cleaner.clean(found, idleDays: 3).cleaned.count, 0)
    }

    func testLooseXcodeBuildDataCounts() throws {
        for f in ["info.plist", "Build/a.o", "Logs/l"] { try write("code/dd/" + f) }
        age(root + "/code/dd")
        XCTAssertEqual(names(cleaner.scan()), ["dd"])
    }

    func testToolCacheIsEmptiedButKept() throws {
        try write("Library/Caches/pip/x")
        let found = cleaner.scan()
        XCTAssertEqual(names(found), ["pip cache"])
        XCTAssertEqual(cleaner.clean(found, idleDays: 3).cleaned.count, 1)
        XCTAssertTrue(exists("Library/Caches/pip")); XCTAssertFalse(exists("Library/Caches/pip/x"))
    }

    func testFinishesWhenFilesAppearDuringDelete() throws {
        for i in 0..<300 { try write("code/app/build/d\(i)/out.o") }
        let dir = repo + "/build", stop = Date().addingTimeInterval(0.6)
        let writer = Thread {
            while Date() < stop { FileManager.default.createFile(atPath: dir + "/.DS_Store", contents: Data()) }
        }
        writer.start()
        try DiskCleaner.remove(dir)
        while !writer.isFinished { usleep(10_000) }
        XCTAssertFalse(exists("code/app/build"))
    }

    func testDiskLevels() {
        XCTAssertEqual(DiskSpace(total: 100, free: 50).level, .ok)
        XCTAssertEqual(DiskSpace(total: 100, free: 8).level, .low)
        XCTAssertEqual(DiskSpace(total: 100, free: 2).level, .critical)
    }
}

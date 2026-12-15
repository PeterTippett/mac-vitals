import Foundation

public enum CleanupCategory: String, CaseIterable, Identifiable, Sendable {
    case projectBuilds = "builds"
    case xcode = "xcode"
    case dependencies = "dependencies"
    case toolCaches = "caches"
    case simulators = "simulators"
    case deviceSupport = "device-support"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .projectBuilds: return "Project build output"
        case .xcode: return "Xcode build data"
        case .dependencies: return "Downloaded dependencies (node_modules, Pods)"
        case .toolCaches: return "Developer tool caches"
        case .simulators: return "Simulator contents"
        case .deviceSupport: return "iPhone and iPad debug files"
        }
    }

    public var explanation: String {
        switch self {
        case .projectBuilds: return "Made by building a project. Comes back the next time you build it. Source code is never touched."
        case .xcode: return "Xcode's own build folders. The next build of each project is slower, then back to normal."
        case .dependencies: return "Needs an install (npm, pnpm or pod) before that project runs again."
        case .toolCaches: return "Refills as you work. The next builds and installs are slower."
        case .simulators: return "Resets the simulator: its apps, sign-ins and test data are lost. The simulator itself stays."
        case .deviceSupport: return "Copied again from the device the next time you plug it in to debug. Old crash logs need them to be readable."
        }
    }

    /// Ticked when a scan finishes. The rest lose something a rebuild does not
    /// bring back by itself, so the user picks those.
    public var selectedByDefault: Bool {
        switch self {
        case .projectBuilds, .xcode, .toolCaches: return true
        case .dependencies, .simulators, .deviceSupport: return false
        }
    }
}

public struct CleanupItem: Identifiable, Hashable, Sendable {
    public enum Action: Hashable, Sendable {
        case remove                     // the folder itself
        case empty                      // what is in it; the folder stays
        case eraseSimulator(String)     // by UDID, through simctl
    }

    public let category: CleanupCategory
    public let path: String
    public let name: String
    /// The project (git checkout) it belongs to. Anything running in there blocks it.
    public let scope: String
    public let action: Action
    /// The least that comes back. Copies that share blocks can give back more.
    public var bytes: UInt64 = 0
    public var lastUsed: Date?
    /// Why it cannot be cleaned now, if it cannot.
    public var blocked: String?

    public var id: String { path }

    /// Tool caches are always in recent use, so age says nothing about them.
    public func isIdle(days: Int, now: Date = Date()) -> Bool {
        if category == .toolCaches { return true }
        guard let lastUsed else { return false }
        return now.timeIntervalSince(lastUsed) >= Double(days) * 86_400
    }
}

public struct CleanupResult: Sendable {
    public var cleaned: [CleanupItem] = []
    public var skipped: [(item: CleanupItem, reason: String)] = []
    /// Measured on the disk, not added up.
    public var freed: UInt64 = 0
}

/// Finds and clears files that a build, an install or a tool makes again.
///
/// Inside a git checkout a folder only counts when git ignores it and tracks
/// nothing in it, so source and uncommitted work never qualify. Outside one,
/// only folders laid out like Xcode build data do.
public struct DiskCleaner: Sendable {
    public var home: String
    public var projectRoots: [String]
    public var minimumBytes: UInt64 = 20_000_000

    static let buildNames: Set<String> = ["build", "dist", "target", ".next", ".turbo", ".build", "DerivedData"]
    static let dependencyNames: Set<String> = ["node_modules", "Pods"]

    public init(home: String = NSHomeDirectory(), projectRoots: [String]? = nil) {
        self.home = home
        self.projectRoots = projectRoots ?? Self.defaultRoots(home: home)
    }

    static func defaultRoots(home: String) -> [String] {
        let inHome = ["Documents", "Developer", "Projects", "Code", "src", "repos",
                      ".t3/worktrees", ".codex/worktrees", ".claude/worktrees"]
        return (inHome.map { home + "/" + $0 } + ["/private/tmp/claude-\(getuid())"]).filter(isRealDirectory)
    }

    // MARK: Scan

    public func scan(progress: (@Sendable (String) -> Void)? = nil) -> [CleanupItem] {
        progress?("Looking for build folders…")
        var items = projectItems() + xcodeItems() + cacheItems()
        progress?("Checking simulators…")
        items += simulatorItems()

        progress?("Measuring \(items.count) folders…")
        let lock = NSLock()
        var measured = items
        let work = items
        DispatchQueue.concurrentPerform(iterations: work.count) { i in
            let item = Self.measure(work[i])
            lock.lock(); measured[i] = item; lock.unlock()
        }

        progress?("Checking what is in use…")
        let use = InUse.read()
        return measured
            .filter { $0.bytes >= minimumBytes }
            .map { var i = $0; i.blocked = use.reason(for: i); return i }
            .sorted { $0.bytes > $1.bytes }
    }

    static func measure(_ item: CleanupItem) -> CleanupItem {
        var out = item
        var size = cv_tree_size_t()
        guard cv_tree_size(item.path, &size) == 0 else { return out }
        out.bytes = size.freed
        // Files in node_modules keep the dates they were published with or
        // installed at, so only builds learn anything from the files inside.
        if item.category == .projectBuilds || item.category == .xcode {
            let newest = Date(timeIntervalSince1970: TimeInterval(size.newest_mtime))
            out.lastUsed = max(out.lastUsed ?? .distantPast, newest)
        }
        return out
    }

    private func projectItems() -> [CleanupItem] {
        var found: [String: [String]] = [:]  // checkout → candidate folders
        var loose: [String] = []
        var visited = Set<String>()

        func walk(_ dir: String, checkout: String?, depth: Int) {
            guard depth < 14, visited.insert(dir).inserted,
                  let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return }
            let here = names.contains(".git") ? dir : checkout
            for name in names where name != ".git" {
                let path = dir + "/" + name
                guard Self.isRealDirectory(path) else { continue }
                let known = Self.buildNames.contains(name) || Self.dependencyNames.contains(name)
                if let here, known || Self.looksLikeXcodeBuildData(path) {
                    found[here, default: []].append(path)
                } else if here == nil, Self.looksLikeXcodeBuildData(path) {
                    loose.append(path)
                } else if !Self.dependencyNames.contains(name), !name.hasSuffix(".app"), name != "Library" {
                    walk(path, checkout: here, depth: depth + 1)
                }
            }
        }
        for root in projectRoots { walk(root, checkout: nil, depth: 0) }

        var items: [CleanupItem] = []
        for (checkout, paths) in found {
            let used = Self.lastGitActivity(checkout)
            for path in Self.disposable(paths, in: checkout) {
                let name = (path as NSString).lastPathComponent
                items.append(CleanupItem(
                    category: Self.dependencyNames.contains(name) ? .dependencies : .projectBuilds,
                    path: path, name: label(path), scope: checkout, action: .remove,
                    lastUsed: max(used, Self.modified(path))))
            }
        }
        items += loose.map {
            CleanupItem(category: .projectBuilds, path: $0, name: label($0), scope: $0, action: .remove, lastUsed: Self.modified($0))
        }
        return items
    }

    private func xcodeItems() -> [CleanupItem] {
        let developer = home + "/Library/Developer"
        var items = Self.children(developer + "/Xcode/DerivedData").map {
            CleanupItem(category: .xcode, path: $0, name: ($0 as NSString).lastPathComponent, scope: $0, action: .remove, lastUsed: Self.modified($0))
        }
        items += Self.children(developer).filter(Self.looksLikeXcodeBuildData).map {
            CleanupItem(category: .xcode, path: $0, name: ($0 as NSString).lastPathComponent, scope: $0, action: .remove, lastUsed: Self.modified($0))
        }
        for family in ["iOS", "watchOS", "tvOS", "visionOS"] {
            items += Self.children(developer + "/Xcode/\(family) DeviceSupport").map {
                CleanupItem(category: .deviceSupport, path: $0, name: ($0 as NSString).lastPathComponent, scope: $0, action: .remove, lastUsed: Self.modified($0))
            }
        }
        return items
    }

    private func cacheItems() -> [CleanupItem] {
        let caches = [
            ("Go build cache", "Library/Caches/go-build"),
            ("Go imports cache", "Library/Caches/goimports"),
            ("npm download cache", ".npm/_cacache"),
            ("pnpm cache", "Library/Caches/pnpm"),
            ("Swift package cache", "Library/Caches/org.swift.swiftpm"),
            ("Homebrew downloads", "Library/Caches/Homebrew"),
            ("CocoaPods cache", "Library/Caches/CocoaPods"),
            ("pip cache", "Library/Caches/pip"),
        ]
        return caches.compactMap { name, rel in
            let path = home + "/" + rel
            guard Self.isRealDirectory(path) else { return nil }
            return CleanupItem(category: .toolCaches, path: path, name: name, scope: path, action: .empty, lastUsed: Self.modified(path))
        }
    }

    private struct SimList: Decodable {
        struct Device: Decodable {
            let udid: String, name: String, state: String
            let dataPath: String?, lastBootedAt: String?
        }
        let devices: [String: [Device]]
    }

    private func simulatorItems() -> [CleanupItem] {
        guard home == NSHomeDirectory(),
              let out = Self.run("/usr/bin/xcrun", ["simctl", "list", "devices", "-j"]),
              let list = try? JSONDecoder().decode(SimList.self, from: out.data) else { return [] }
        return list.devices.flatMap { runtime, devices in
            devices.compactMap { d -> CleanupItem? in
                guard let data = d.dataPath, Self.isRealDirectory(data) else { return nil }
                // "com.apple.CoreSimulator.SimRuntime.iOS-27-0" → "iOS 27.0"
                let parts = (runtime.components(separatedBy: ".").last ?? "").split(separator: "-")
                let os = (parts.first.map(String.init) ?? "") + " " + parts.dropFirst().joined(separator: ".")
                let booted = d.lastBootedAt.flatMap { ISO8601DateFormatter().date(from: $0) }
                return CleanupItem(category: .simulators, path: data, name: "\(d.name) (\(os))", scope: data,
                                   action: .eraseSimulator(d.udid), lastUsed: booted ?? Self.modified(data))
            }
        }
    }

    // MARK: Clean

    /// Deletes for good. Every item is checked again first, since a build may
    /// have started after the scan.
    public func clean(_ items: [CleanupItem], idleDays: Int, progress: (@Sendable (Int, CleanupItem) -> Void)? = nil) -> CleanupResult {
        var result = CleanupResult()
        let before = DiskSpace.read(home)
        var use = InUse.read()
        var checked = Date()
        for (n, old) in items.enumerated() {
            progress?(n, old)
            if Date().timeIntervalSince(checked) > 20 { use = InUse.read(); checked = Date() }
            if let reason = refusal(old, use: use, idleDays: idleDays) {
                result.skipped.append((old, reason))
                continue
            }
            do {
                try perform(old)
                result.cleaned.append(old)
            } catch {
                result.skipped.append((old, error.localizedDescription))
            }
        }
        let after = DiskSpace.read(home)
        result.freed = after.free > before.free ? after.free - before.free : 0
        return result
    }

    func refusal(_ item: CleanupItem, use: InUse, idleDays: Int) -> String? {
        guard Self.isRealDirectory(item.path) else { return "It is no longer there." }
        if let reason = use.reason(for: item) { return reason }

        var now = item
        now.lastUsed = Self.modified(item.path)
        if item.scope != item.path { now.lastUsed = max(now.lastUsed!, Self.lastGitActivity(item.scope)) }
        if !now.isIdle(days: idleDays) && item.category != .simulators { return "It was used after the scan." }

        if item.category == .projectBuilds || item.category == .dependencies {
            if item.scope == item.path {
                if !Self.looksLikeXcodeBuildData(item.path) { return "It no longer looks like build data." }
            } else if Self.disposable([item.path], in: item.scope).isEmpty {
                return "Git no longer ignores it."
            }
        }
        return nil
    }

    private func perform(_ item: CleanupItem) throws {
        let fm = FileManager.default
        switch item.action {
        case .remove:
            try Self.remove(item.path)
        case .empty:
            for name in try fm.contentsOfDirectory(atPath: item.path) {
                try Self.remove(item.path + "/" + name)
            }
        case .eraseSimulator(let udid):
            guard let out = Self.run("/usr/bin/xcrun", ["simctl", "erase", udid]), out.status == 0 else {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "The simulator could not be erased."])
            }
        }
    }

    /// Finder can write a .DS_Store into a folder while it is being deleted,
    /// which leaves the folder behind. Going over it again finishes the job.
    static func remove(_ path: String) throws {
        for attempt in 1...6 {
            do {
                try FileManager.default.removeItem(atPath: path)
                return
            } catch {
                var st = stat()
                if lstat(path, &st) != 0 { return }
                if attempt == 6 { throw error }
                Thread.sleep(forTimeInterval: 0.2 * Double(attempt))
            }
        }
    }

    // MARK: Checks

    /// Those of `paths` that git ignores and tracks nothing in. If git cannot
    /// say, none of them.
    static func disposable(_ paths: [String], in checkout: String) -> [String] {
        let prefix = checkout + "/"
        let relative = paths.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
        guard !relative.isEmpty else { return [] }
        let input = relative.map { $0 + "/" }.joined(separator: "\0") + "\0"
        guard let ignored = run("/usr/bin/git", ["-C", checkout, "check-ignore", "-z", "--stdin"], input: Data(input.utf8)),
              ignored.status == 0,
              let tracked = run("/usr/bin/git", ["--literal-pathspecs", "-C", checkout, "ls-files", "-z", "--"] + relative),
              tracked.status == 0 else { return [] }
        func split(_ d: Data) -> [String] { d.split(separator: 0).map { String(decoding: $0, as: UTF8.self) } }
        let ok = Set(split(ignored.data))
        let files = split(tracked.data)
        return relative.filter { rel in
            ok.contains(rel + "/") && !files.contains { $0 == rel || $0.hasPrefix(rel + "/") }
                && !containsCheckout(prefix + rel)
        }.map { prefix + $0 }
    }

    /// Another checkout parked inside an ignored folder holds real work.
    static func containsCheckout(_ path: String, depth: Int = 3) -> Bool {
        if (path as NSString).lastPathComponent == "node_modules" { return false }
        guard depth > 0, let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return false }
        if names.contains(".git") { return true }
        // Xcode keeps clones of packages here; they are downloads.
        return names.contains { $0 != "SourcePackages" && $0 != "checkouts" && isRealDirectory(path + "/" + $0)
            && containsCheckout(path + "/" + $0, depth: depth - 1) }
    }

    static func looksLikeXcodeBuildData(_ path: String) -> Bool {
        let fm = FileManager.default
        guard isRealDirectory(path + "/Build"), fm.fileExists(atPath: path + "/info.plist") else { return false }
        return isRealDirectory(path + "/Logs") || isRealDirectory(path + "/ModuleCache.noindex") || isRealDirectory(path + "/Index.noindex")
    }

    /// Last commit, checkout or staging in this checkout.
    static func lastGitActivity(_ checkout: String) -> Date {
        var git = checkout + "/.git"
        if !isRealDirectory(git), let text = try? String(contentsOfFile: git, encoding: .utf8), text.hasPrefix("gitdir: ") {
            let target = text.dropFirst(8).trimmingCharacters(in: .whitespacesAndNewlines)
            git = target.hasPrefix("/") ? target : checkout + "/" + target
        }
        return ["index", "HEAD", "logs/HEAD"].map { modified(git + "/" + $0) }.max() ?? .distantPast
    }

    static func modified(_ path: String) -> Date {
        var st = stat()
        guard lstat(path, &st) == 0 else { return .distantPast }
        return Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
    }

    static func isRealDirectory(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0 && st.st_mode & S_IFMT == S_IFDIR
    }

    static func children(_ dir: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).map { dir + "/" + $0 }.filter(isRealDirectory)
    }

    private func label(_ path: String) -> String {
        for root in projectRoots where path.hasPrefix(root + "/") { return String(path.dropFirst(root.count + 1)) }
        return path
    }

    static func run(_ tool: String, _ arguments: [String], input: Data? = nil) -> (status: Int32, data: Data)? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = arguments
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        let stdin = input.map { _ in Pipe() }
        if let stdin { p.standardInput = stdin } else { p.standardInput = FileHandle.nullDevice }
        do { try p.run() } catch { return nil }
        if let stdin, let input {
            DispatchQueue.global().async {
                try? stdin.fileHandleForWriting.write(contentsOf: input)
                try? stdin.fileHandleForWriting.close()
            }
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, data)
    }
}

/// What running programs have open, and where they are working.
struct InUse {
    var openPaths: [String] = []      // sorted
    var programs: Set<String> = []
    var bootedSimulators: Set<String> = []
    var known = true

    static func read() -> InUse {
        var use = InUse()
        // lsof exits 1 when it could not see some file, which is normal.
        guard let out = DiskCleaner.run("/usr/sbin/lsof", ["-nP", "-w", "-u", "\(getuid())", "-Fcn"]), !out.data.isEmpty else {
            use.known = false
            return use
        }
        for line in out.data.split(separator: UInt8(ascii: "\n")) {
            let text = String(decoding: line.dropFirst(), as: UTF8.self)
            if line.first == UInt8(ascii: "c") { use.programs.insert(text) }
            if line.first == UInt8(ascii: "n"), text.hasPrefix("/") { use.openPaths.append(text) }
        }
        use.openPaths.sort()
        if let sims = DiskCleaner.run("/usr/bin/xcrun", ["simctl", "list", "devices", "booted"]) {
            let text = String(decoding: sims.data, as: UTF8.self)
            for match in text.matches(of: #/\(([0-9A-F-]{36})\)/#) { use.bootedSimulators.insert(String(match.1)) }
        }
        return use
    }

    func reason(for item: CleanupItem) -> String? {
        guard known else { return "Could not check what is in use." }
        if case .eraseSimulator(let udid) = item.action, bootedSimulators.contains(udid) { return "The simulator is running." }
        if item.path.hasSuffix("/go-build"), !programs.isDisjoint(with: ["go", "compile", "link"]) { return "Go is building." }
        if item.category == .xcode, !programs.isDisjoint(with: ["xcodebuild", "swift-frontend"]) { return "Xcode is building." }
        return hasOpen(under: item.scope) ? "A running program is using it." : nil
    }

    func hasOpen(under dir: String) -> Bool {
        let prefix = dir + "/"
        if contains(dir) { return true }
        let i = lowerBound(prefix)
        return i < openPaths.count && openPaths[i].hasPrefix(prefix)
    }

    private func contains(_ p: String) -> Bool { let i = lowerBound(p); return i < openPaths.count && openPaths[i] == p }

    private func lowerBound(_ p: String) -> Int {
        var lo = 0, hi = openPaths.count
        while lo < hi { let m = (lo + hi) / 2; if openPaths[m] < p { lo = m + 1 } else { hi = m } }
        return lo
    }
}

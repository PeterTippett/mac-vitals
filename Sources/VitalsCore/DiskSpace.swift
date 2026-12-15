import Foundation

/// Room on the disk that holds the user's files.
public struct DiskSpace: Hashable, Sendable {
    public var total: UInt64 = 0
    public var free: UInt64 = 0

    public init(total: UInt64 = 0, free: UInt64 = 0) { self.total = total; self.free = free }

    public var used: UInt64 { total > free ? total - free : 0 }
    public var freeFraction: Double { total > 0 ? Double(free) / Double(total) : 1 }
    public var usedFraction: Double { 1 - freeFraction }

    public enum Level: Int, Sendable { case ok, low, critical }
    public var level: Level {
        guard total > 0 else { return .ok }
        if freeFraction < 0.04 { return .critical }
        return freeFraction < 0.10 ? .low : .ok
    }

    public static func read(_ path: String = NSHomeDirectory()) -> DiskSpace {
        var s = statfs()
        guard statfs(path, &s) == 0 else { return DiskSpace() }
        let block = UInt64(s.f_bsize)
        return DiskSpace(total: UInt64(s.f_blocks) * block, free: UInt64(s.f_bavail) * block)
    }
}

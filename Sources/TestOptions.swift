import Foundation

/// Developer switches, read once from environment variables. None are set in normal play.
enum TestOptions {
    private static func value(_ name: String) -> String? { ProcessInfo.processInfo.environment["WARHOST_" + name] }

    /// WARHOST_BENCH="scenario,seconds": time a battle with sound off, print the result and quit.
    static let bench = value("BENCH")
    /// WARHOST_QUALITY=low|medium|high|ultra: fix the graphics quality.
    static let quality = value("QUALITY")
    /// WARHOST_MAP=<number>: start on this map.
    static let map = value("MAP").flatMap { Int($0) }
    /// WARHOST_AUTOSTART=<scenario number>: load a battle and start it.
    static let autostart = value("AUTOSTART").flatMap { Int($0) }
    /// WARHOST_CAMERA="distance,pitch,x,z,yaw": place the camera.
    static let camera = value("CAMERA")
    /// WARHOST_REPLAYTEST=<seconds>: fight that long, open the replay, jump to the middle, save a screenshot and quit.
    static let replayTest = value("REPLAYTEST").flatMap { Double($0) }
    /// WARHOST_SOUNDDUMP=<folder>: write every synthesised sound there as a WAV file.
    static let soundDump = value("SOUNDDUMP")
    /// WARHOST_LOG: print automatic quality changes.
    static let log = value("LOG") != nil
}

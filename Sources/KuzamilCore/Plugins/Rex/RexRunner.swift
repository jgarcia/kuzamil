import Foundation

/// What one `rex` call printed and how it exited.
public struct RexOutput: Hashable, Sendable {
    public var stdout: String
    /// Where `rex` explains a failure, such as the Rex app refusing an action.
    public var stderr: String
    public var exitCode: Int32

    public init(stdout: String, stderr: String = "", exitCode: Int32 = 0) {
        self.stdout = stdout
        self.stderr = stderr
        self.exitCode = exitCode
    }

    /// Whether the Rex app refused a client action because its Remote Control setting is off. It says
    /// so on stderr: "Rex.app is not accepting actions. Turn on Remote Control in its Settings under General."
    public var isRemoteControlOff: Bool {
        exitCode != 0 && stderr.contains("Turn on Remote Control")
    }
}

/// `rex` couldn't be found in any of the places Kuzamil looks.
public struct RexNotFound: Error, Hashable, Sendable {
    public init() {}
}

/// The Rex Plugin's outside dependency: runs `rex` with an argv (not including `rex` itself).
public protocol RexRunner: Sendable {
    func run(_ arguments: [String]) async throws(RexNotFound) -> RexOutput
}

/// `rex` aimed at a Host: every call goes through `rex -S <host>`.
struct OnHost: RexRunner {
    var runner: any RexRunner
    var host: String

    func run(_ arguments: [String]) async throws(RexNotFound) -> RexOutput {
        try await runner.run(["-S", host] + arguments)
    }
}

/// Where `rex` lives. Kuzamil may be launched at login without the shell's PATH, so it looks in
/// fixed places instead.
public enum RexLocator {
    /// The places looked in, in order: Rex's install location in Application Support, then Homebrew's
    /// bin folders.
    public static func candidates(homeDirectory: String) -> [String] {
        [
            homeDirectory + "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex",
            "/opt/homebrew/bin/rex",
            "/usr/local/bin/rex",
        ]
    }

    public static func find(
        homeDirectory: String = NSHomeDirectory(),
        isExecutableFile: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> String? {
        candidates(homeDirectory: homeDirectory).first(where: isExecutableFile)
    }
}

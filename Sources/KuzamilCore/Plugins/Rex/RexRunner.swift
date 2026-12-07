import Foundation

/// What one `rex` call printed and how it exited.
public struct RexOutput: Hashable, Sendable {
    public var stdout: String
    public var exitCode: Int32

    public init(stdout: String, exitCode: Int32 = 0) {
        self.stdout = stdout
        self.exitCode = exitCode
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

/// Runs the real `rex`, found afresh on every call so installing Rex later just works.
public struct ProcessRexRunner: RexRunner {
    public init() {}

    public func run(_ arguments: [String]) async throws(RexNotFound) -> RexOutput {
        guard let path = RexLocator.find() else { throw RexNotFound() }
        return await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(filePath: path)
            process.arguments = arguments
            let stdout = Pipe()
            process.standardOutput = stdout
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            do {
                try process.run()
            } catch {
                continuation.resume(returning: RexOutput(stdout: "", exitCode: 127))
                return
            }
            // Read on a background queue so a large output can't fill the pipe and stall the process.
            DispatchQueue.global().async {
                let data = stdout.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: RexOutput(
                    stdout: String(decoding: data, as: UTF8.self),
                    exitCode: process.terminationStatus
                ))
            }
        }
    }
}

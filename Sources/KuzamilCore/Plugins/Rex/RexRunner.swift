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
            let stderr = Pipe()
            process.standardOutput = stdout
            process.standardError = stderr
            process.standardInput = FileHandle.nullDevice
            do {
                try process.run()
            } catch {
                continuation.resume(returning: RexOutput(stdout: "", exitCode: 127))
                return
            }
            // Read both pipes on background queues so a large output on either can't fill its pipe and
            // stall the process.
            DispatchQueue.global().async {
                var errorData = Data()
                let readingErrors = DispatchGroup()
                DispatchQueue.global().async(group: readingErrors) {
                    errorData = stderr.fileHandleForReading.readDataToEndOfFile()
                }
                let data = stdout.fileHandleForReading.readDataToEndOfFile()
                readingErrors.wait()
                process.waitUntilExit()
                continuation.resume(returning: RexOutput(
                    stdout: String(decoding: data, as: UTF8.self),
                    stderr: String(decoding: errorData, as: UTF8.self),
                    exitCode: process.terminationStatus
                ))
            }
        }
    }
}

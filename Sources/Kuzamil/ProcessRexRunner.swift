import Foundation
import KuzamilCore

/// Runs the real `rex`, found afresh on every call so installing Rex later just works.
struct ProcessRexRunner: RexRunner {
    func run(_ arguments: [String]) async throws(RexNotFound) -> RexOutput {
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
                // Written only by the stderr read, and read only after waiting for it.
                nonisolated(unsafe) var errorData = Data()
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

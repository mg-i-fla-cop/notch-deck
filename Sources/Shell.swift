import Foundation

/// - input: written to standard input, for values that must not show up in the process list.
/// Runs a tool (10 s timeout by default) and returns exit status and standard output.
func runTool(_ path: String, _ arguments: [String], timeout: TimeInterval = 10,
             input: String? = nil) -> (status: Int32, output: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    let source = input.map { _ in Pipe() }
    if let source { process.standardInput = source }
    do { try process.run() } catch { return (-1, "") }
    if let source, let input {
        source.fileHandleForWriting.write(Data(input.utf8))
        try? source.fileHandleForWriting.close()
    }
    let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    killer.cancel()
    return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
}

let supportFolder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]

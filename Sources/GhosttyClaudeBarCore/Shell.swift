import Foundation

/// Minimal process runner. Used for `ps`, `osascript`, and (from the app target)
/// the headless `claude` CLI — keeps Core free of any AppKit dependency so it
/// stays unit-testable. `public` so the app's `ClaudeCLI` can share the one
/// watchdog-protected path instead of hand-rolling its own (which had neither a
/// timeout nor a drained stderr → a hung/chatty subprocess could block forever).
public enum Shell {
    /// Run a tool with args, optionally feeding stdin. Returns stdout as a string,
    /// or nil on launch failure. Best-effort: errors are swallowed (matches the
    /// Python tool's defensive try/except around osascript).
    ///
    /// - `env`: full environment for the child (defaults to inheriting ours).
    /// - `onLaunch`: called with the child PID right after a successful spawn —
    ///   used to register the transient `claude -p` PID in `IgnoredPIDs` so its
    ///   session file doesn't ghost the UI for the moment it's alive.
    @discardableResult
    public static func run(
        _ launchPath: String,
        _ args: [String],
        stdin: String? = nil,
        timeout: TimeInterval = 8,
        env: [String: String]? = nil,
        onLaunch: ((Int32) -> Void)? = nil
    ) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = args
        if let env { process.environment = env }

        let outPipe = Pipe()
        process.standardOutput = outPipe
        // Drain stderr to /dev/null. We never read it, and an *undrained* Pipe
        // deadlocks the child the moment it writes more than the pipe buffer
        // (~64 KB) — exactly what a chatty `claude -p` can do. The null device
        // discards it at the OS level, so the buffer never fills.
        process.standardError = FileHandle.nullDevice

        let inPipe = Pipe()
        if stdin != nil { process.standardInput = inPipe }

        do {
            try process.run()
        } catch {
            return nil
        }
        onLaunch?(process.processIdentifier)

        if let stdin, let data = stdin.data(using: .utf8) {
            inPipe.fileHandleForWriting.write(data)
            try? inPipe.fileHandleForWriting.close()
        }

        // Watchdog: terminate if it overruns, so a hung osascript / claude can't
        // freeze the refresh loop. Our outputs are tiny (well under the pipe
        // buffer), so polling-then-reading is safe.
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning { process.terminate() }

        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }
}

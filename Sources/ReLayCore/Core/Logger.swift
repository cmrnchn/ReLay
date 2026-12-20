import Foundation
import Cocoa
import Darwin

public enum Logger {
    private static let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()
    private static let queue = DispatchQueue(label: "com.cameroncohen.relay.logger", qos: .utility)
    private static let lock = NSLock()
    private static var pending = Data()
    private static var flushScheduled = false
    private static var logHandle: FileHandle?

    private static var logsDirectory: URL {
        let directory = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static var crashLogURL: URL {
        logsDirectory.appendingPathComponent("ReLay-Crash.log")
    }

    private static var appLogURL: URL {
        logsDirectory.appendingPathComponent("ReLay.log")
    }

    /// Formats on the caller, then writes off the main thread. Scroll rejection
    /// used to open, seek, and close the log on every gesture.
    public static func log(_ message: String, subsystem: String) {
        lock.lock()
        let timestamp = formatter.string(from: Date())
        let line = "[\(timestamp)] [\(subsystem)] \(message)\n"
        let data = Data(line.utf8)
        pending.append(data)
        let burst = pending.count >= 48_000
        let schedule = !flushScheduled
        if schedule { flushScheduled = true }
        lock.unlock()
        if burst {
            queue.async { drain() }
        } else if schedule {
            queue.asyncAfter(deadline: .now() + 0.25) { drain() }
        }
    }

    private static func drain() {
        while true {
            lock.lock()
            let data = pending
            pending.removeAll(keepingCapacity: true)
            if data.isEmpty {
                flushScheduled = false
                lock.unlock()
                return
            }
            lock.unlock()
            // A launcher may have disconnected its stdout pipe. Only mirror
            // to an interactive terminal, never depend on it for file logging.
            if isatty(STDOUT_FILENO) == 1 {
                try? FileHandle.standardOutput.write(contentsOf: data)
            }
            append(data, to: appLogURL, using: &logHandle)
        }
    }

    static func append(_ data: Data, to url: URL, using handle: inout FileHandle?) {
        do {
            if handle == nil {
                if !FileManager.default.fileExists(atPath: url.path) {
                    try Data().write(to: url, options: .withoutOverwriting)
                }
                handle = try FileHandle(forWritingTo: url)
                try handle?.seekToEnd()
            }
            try handle?.write(contentsOf: data)
        } catch {
            // Drop this batch rather than retry a possibly partial write.
            // The next batch will reopen the file.
            try? handle?.close()
            handle = nil
        }
    }

    public static func setupCrashHandling() {
        checkPreviousCrash()
        NSSetUncaughtExceptionHandler(exceptionHandler)

        signal(SIGABRT, signalHandler)
        signal(SIGILL, signalHandler)
        signal(SIGSEGV, signalHandler)
        signal(SIGFPE, signalHandler)
        signal(SIGBUS, signalHandler)
    }

    private static let exceptionHandler: @convention(c) (NSException) -> Void = { exception in
        Logger.handleException(exception)
    }

    static func handleException(_ exception: NSException) {
        let crashInfo = """
        --- UNCAUGHT EXCEPTION ---
        Date: \(Date())
        Name: \(exception.name.rawValue)
        Reason: \(exception.reason ?? "Unknown")
        Symbols:
        \(exception.callStackSymbols.joined(separator: "\n"))
        --------------------------
        \n
        """
        saveCrash(crashInfo)
    }

    static func handleSignal(_ sig: Int32) {
        let crashInfo = """
        --- SIGNAL RECEIVED (\(sig)) ---
        Date: \(Date())
        Symbols:
        \(Thread.callStackSymbols.joined(separator: "\n"))
        --------------------------
        \n
        """
        saveCrash(crashInfo)
        exit(sig)
    }

    private static func saveCrash(_ info: String) {
        var handle: FileHandle?
        append(Data(info.utf8), to: crashLogURL, using: &handle)
        try? handle?.close()
    }

    private static func checkPreviousCrash() {
        guard FileManager.default.fileExists(atPath: crashLogURL.path) else { return }

        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = "ReLay quit unexpectedly"
            alert.informativeText = "ReLay detected a previous crash. Would you like to view the crash log?"
            alert.addButton(withTitle: "View Log")
            alert.addButton(withTitle: "Ignore & Delete")

            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.open(crashLogURL)
            } else {
                try? FileManager.default.removeItem(at: crashLogURL)
            }
        }
    }
}

private func signalHandler(_ sig: Int32) {
    Logger.handleSignal(sig)
}

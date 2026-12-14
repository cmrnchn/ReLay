import Foundation
import Cocoa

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
            FileHandle.standardOutput.write(data)
            if logHandle == nil {
                let url = appLogURL
                if !FileManager.default.fileExists(atPath: url.path) {
                    FileManager.default.createFile(atPath: url.path, contents: nil)
                }
                logHandle = try? FileHandle(forWritingTo: url)
                logHandle?.seekToEndOfFile()
            }
            logHandle?.write(data)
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
        if let data = info.data(using: .utf8) {
            if FileManager.default.fileExists(atPath: crashLogURL.path) {
                if let fileHandle = try? FileHandle(forWritingTo: crashLogURL) {
                    fileHandle.seekToEndOfFile()
                    fileHandle.write(data)
                    fileHandle.closeFile()
                }
            } else {
                try? data.write(to: crashLogURL)
            }
        }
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

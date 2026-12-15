import Foundation
#if canImport(Android)
// Foundation brings in the C library on the Mac and Linux, not on Android.
import Android
#endif

/// Every `print` in the checks: one write to standard output a call, with no buffer to set or flush, so a worker's log
/// has everything up to the moment a check crashes. Swift 6 on Linux refuses to touch C's `stdout` global.
func print(_ items: Any..., separator: String = " ", terminator: String = "\n") {
    try? FileHandle.standardOutput.write(contentsOf: Data((items.map { "\($0)" }.joined(separator: separator) + terminator).utf8))
}

/// Runs the checks in several copies of this program at once, so a full run takes a fraction of the time.
///
/// The first `run(…)` starts the copies (workers) and waits for them. Each worker goes down the same list of `run`
/// lines and takes the next check no other worker has taken, so a slow group is shared out one check at a time.
/// Each check runs in exactly one worker, apart from the globals and files of the checks running beside it. When
/// they're done, this process prints every check's output in the order of the `run` lines, as if it had run them
/// itself, and goes on to the reports and the last line. A check that fails, throws, or whose worker crashes or is
/// killed counts as failed, by name.
///
/// CHECKS_JOBS=<n> sets how many run at once; CHECKS_JOBS=1 runs them all in this process, one after another, as
/// before. Left out, it's half the cores, leaving the rest for whatever else the Mac is doing.
enum Workers {
    /// Set on the copies this program starts: "list" names the checks and runs none; a folder makes it a worker
    /// that takes its checks by creating a file per check there.
    static let roleKey = "ENGINE_CHECKS_WORKER"
    static let countKey = "ENGINE_CHECKS_COUNT"
    /// Starts and ends each check's output in a worker's log, and each name in the list.
    static let mark = "\u{1E}"

    enum Role { case parent, single, lister, worker(folder: String, count: Int), done }

    nonisolated(unsafe) static var role: Role = {
        let env = ProcessInfo.processInfo.environment
        switch env[roleKey] {
        case "list"?: return .lister
        case let folder?:
            return .worker(folder: folder, count: env[countKey].flatMap(Int.init) ?? 0)
        case nil: return jobs > 1 ? .parent : .single
        }
    }()
    /// The place of the current check among those CHECKS lets through, counted the same way in every process.
    nonisolated(unsafe) static var index = -1

    static var jobs: Int {
        if let n = ProcessInfo.processInfo.environment["CHECKS_JOBS"].flatMap(Int.init), n > 0 { return n }
        return max(1, ProcessInfo.processInfo.activeProcessorCount / 2)
    }

    /// Whether this process runs the check called `name` now. Only checks CHECKS lets through come here.
    static func take(_ name: String) -> Bool {
        index += 1
        switch role {
        case .single: return true
        case .done: return false
        case .lister:
            print(mark + name)
            return false
        case .parent:
            runAll()
            if case .single = role { return true }
            return false
        case let .worker(folder, count):
            let fd = open("\(folder)/\(index).taken", O_CREAT | O_EXCL | O_WRONLY, 0o644)
            guard fd >= 0 else {
                if index >= count - 1 { exit(0) }
                return false
            }
            close(fd)
            print("\(mark)start \(index)")
            return true
        }
    }

    /// After a check this worker took, with how many of its expectations failed.
    static func finished(failed: Int) {
        guard case let .worker(_, count) = role else { return }
        print("\(mark)end \(failed)")
        if index >= count - 1 { exit(0) }
    }

    private static func runAll() {
        let names = list()
        let jobs = min(jobs, names.count)
        guard jobs > 1 else { role = .single; return }
        role = .done
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("engine-checks-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        print("Running \(names.count) checks, \(jobs) at a time (CHECKS_JOBS=1 runs them one after another)…")

        let workers = (0..<jobs).map { k -> (Process, URL) in
            let log = folder.appendingPathComponent("worker-\(k).log")
            FileManager.default.createFile(atPath: log.path, contents: nil)
            let handle = try! FileHandle(forWritingTo: log)
            let p = copy([roleKey: folder.path, countKey: "\(names.count)"])
            p.standardOutput = handle
            p.standardError = handle
            try! p.run()
            return (p, log)
        }

        // What each check printed, by its place in the list, and whether it got to its end.
        var output = [Int: (text: [String], failed: Int?, worker: Int)]()
        var stray = [Int: [String]]()
        for (k, (p, log)) in workers.enumerated() {
            p.waitUntilExit()
            var at: Int?
            let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
            for line in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
                if line.hasPrefix(mark + "start "), let i = Int(line.dropFirst(mark.count + 6)) {
                    at = i
                    output[i] = ([], nil, k)
                } else if line.hasPrefix(mark + "end "), let i = at {
                    output[i]?.failed = Int(line.dropFirst(mark.count + 4)) ?? 1
                    at = nil
                } else if let i = at {
                    output[i]?.text.append(line)
                } else if !line.isEmpty {
                    stray[k, default: []].append(line)
                }
            }
        }
        func ending(_ k: Int) -> String {
            let p = workers[k].0
            return p.terminationReason == .uncaughtSignal ? "was stopped by signal \(p.terminationStatus)"
                                                          : "exited with status \(p.terminationStatus)"
        }

        for (i, name) in names.enumerated() {
            guard let o = output[i] else {
                print("  ✘ \(name) never ran: every worker had ended before getting to it")
                print("✘ \(name)")
                failures += 1
                continue
            }
            if let failed = o.failed {
                o.text.forEach { print($0) }
                failures += failed
            } else {
                // Killed between its result and its end, it may have printed ✔ already: one result line a check.
                o.text.filter { $0 != "✔ \(name)" && $0 != "✘ \(name)" }.forEach { print($0) }
                print("  ✘ \(name) didn't finish: the process running it \(ending(o.worker))")
                print("✘ \(name)")
                failures += 1
            }
        }
        // A worker that went wrong outside any check: what it printed, and how it ended.
        for (k, (p, _)) in workers.enumerated() where p.terminationReason != .exit || p.terminationStatus != 0 || stray[k] != nil {
            stray[k]?.forEach { print("  \($0)") }
            if p.terminationReason != .exit || p.terminationStatus != 0,
               !output.values.contains(where: { $0.worker == k && $0.failed == nil }) {
                print("  ✘ worker \(k + 1) of \(jobs) \(ending(k)) outside a check")
                failures += 1
            }
        }
    }

    /// The names of the checks CHECKS lets through, in order, from a copy that runs none of them.
    private static func list() -> [String] {
        let p = copy([roleKey: "list"])
        let pipe = Pipe()
        p.standardOutput = pipe
        try! p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationReason == .exit, p.terminationStatus == 0 else {
            print("✘ Couldn't list the checks: the copy listing them \(p.terminationReason == .exit ? "exited with status" : "was stopped by signal") \(p.terminationStatus)")
            exit(1)
        }
        return String(decoding: data, as: UTF8.self).split(separator: "\n")
            .filter { $0.hasPrefix(mark) }.map { String($0.dropFirst(mark.count)) }
    }

    /// This program, with the same environment and folder but no arguments, so it runs no report.
    private static func copy(_ extra: [String: String]) -> Process {
        let p = Process()
        p.executableURL = Bundle.main.executableURL
        p.arguments = []
        p.environment = ProcessInfo.processInfo.environment.merging(extra) { $1 }
        return p
    }
}

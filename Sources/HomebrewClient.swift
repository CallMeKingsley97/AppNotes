import Foundation

struct HomebrewCaskMapping: Equatable, Hashable, Sendable {
    let token: String
    let installedVersion: String
    let appPath: String
    let caskroomAppPath: String
}

struct HomebrewExecResult: Equatable, Sendable {
    let exitCode: Int32
    let stdout: String
    let stderr: String
    let timedOut: Bool
    let outputTruncated: Bool
}

protocol HomebrewProcessRunning: Sendable {
    func run(executable: String, arguments: [String], timeout: TimeInterval, outputLimit: Int) async -> HomebrewExecResult
}

struct ProcessHomebrewRunner: HomebrewProcessRunning {
    init() {}

    func run(executable: String, arguments: [String], timeout: TimeInterval, outputLimit: Int) async -> HomebrewExecResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice

        var environment = ProcessInfo.processInfo.environment
        environment["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        environment["HOMEBREW_NO_INSTALL_CLEANUP"] = "1"
        environment["HOMEBREW_NO_ENV_HINTS"] = "1"
        environment["HOMEBREW_NO_ANALYTICS"] = "1"
        environment["HOMEBREW_COLOR"] = "0"
        environment["NONINTERACTIVE"] = "1"
        let brewDirectory = (executable as NSString).deletingLastPathComponent
        if !brewDirectory.isEmpty {
            let existingPath = environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
            environment["PATH"] = brewDirectory + ":" + existingPath
        }
        process.environment = environment

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let state = HomebrewRunState()

        return await withCheckedContinuation { (continuation: CheckedContinuation<HomebrewExecResult, Never>) in
            state.setContinuation(continuation)

            stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    if let finished = state.markEOF(isStdout: true) {
                        finished.continuation.resume(returning: finished.result)
                    }
                    return
                }
                if state.append(data, isStdout: true, limit: outputLimit), process.isRunning {
                    process.terminate()
                }
            }

            stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    if let finished = state.markEOF(isStdout: false) {
                        finished.continuation.resume(returning: finished.result)
                    }
                    return
                }
                if state.append(data, isStdout: false, limit: outputLimit), process.isRunning {
                    process.terminate()
                }
            }

            process.terminationHandler = { finishedProcess in
                if let finished = state.markTerminated(exitCode: finishedProcess.terminationStatus) {
                    finished.continuation.resume(returning: finished.result)
                } else {
                    // 进程已退出但管道尚未收到 EOF：短暂等待后兜底结束，避免调用方永久挂起。
                    Task.detached {
                        try? await Task.sleep(for: .seconds(1))
                        if let finished = state.forceFinish() {
                            finished.continuation.resume(returning: finished.result)
                        }
                    }
                }
            }

            do {
                try process.run()
            } catch {
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                if let finished = state.failToLaunch(message: error.localizedDescription) {
                    finished.continuation.resume(returning: finished.result)
                }
                return
            }

            let timeoutTask = Task {
                try? await Task.sleep(for: .seconds(max(0, timeout)))
                if Task.isCancelled { return }
                guard state.markTimedOut() else { return }
                if process.isRunning { process.terminate() }
                try? await Task.sleep(for: .seconds(2))
                if state.hasFinished { return }
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                    try? await Task.sleep(for: .seconds(1))
                    if let finished = state.forceFinish() {
                        finished.continuation.resume(returning: finished.result)
                    }
                } else if let finished = state.forceFinish() {
                    finished.continuation.resume(returning: finished.result)
                }
            }
            state.setTimeoutTask(timeoutTask)
        }
    }
}

private final class HomebrewRunState: @unchecked Sendable {
    struct Finished {
        let continuation: CheckedContinuation<HomebrewExecResult, Never>
        let result: HomebrewExecResult
    }

    private let lock = NSLock()
    private var stdoutData = Data()
    private var stderrData = Data()
    private var stdoutEOF = false
    private var stderrEOF = false
    private var timedOut = false
    private var outputTruncated = false
    private var terminationRequested = false
    private var terminated = false
    private var exitCode: Int32 = -1
    private var finished = false
    private var continuation: CheckedContinuation<HomebrewExecResult, Never>?
    private var timeoutTask: Task<Void, Never>?

    var hasFinished: Bool {
        lock.lock()
        defer { lock.unlock() }
        return finished
    }

    func setContinuation(_ continuation: CheckedContinuation<HomebrewExecResult, Never>) {
        lock.lock()
        self.continuation = continuation
        lock.unlock()
    }

    func setTimeoutTask(_ task: Task<Void, Never>) {
        lock.lock()
        if finished {
            lock.unlock()
            task.cancel()
            return
        }
        timeoutTask = task
        lock.unlock()
    }

    /// 返回 true 表示本次调用首次要求终止进程（输出超过上限）。
    func append(_ data: Data, isStdout: Bool, limit: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if finished { return false }
        let safeLimit = max(0, limit)
        var exceeded = false
        if isStdout {
            if stdoutData.count >= safeLimit {
                exceeded = true
            } else {
                let remaining = safeLimit - stdoutData.count
                if data.count > remaining {
                    stdoutData.append(data.prefix(remaining))
                    exceeded = true
                } else {
                    stdoutData.append(data)
                }
            }
        } else {
            if stderrData.count >= safeLimit {
                exceeded = true
            } else {
                let remaining = safeLimit - stderrData.count
                if data.count > remaining {
                    stderrData.append(data.prefix(remaining))
                    exceeded = true
                } else {
                    stderrData.append(data)
                }
            }
        }
        if exceeded {
            outputTruncated = true
            if !terminationRequested {
                terminationRequested = true
                return true
            }
        }
        return false
    }

    func markEOF(isStdout: Bool) -> Finished? {
        lock.lock()
        defer { lock.unlock() }
        if finished { return nil }
        if isStdout { stdoutEOF = true } else { stderrEOF = true }
        return takeReadyLocked()
    }

    func markTerminated(exitCode: Int32) -> Finished? {
        lock.lock()
        defer { lock.unlock() }
        if finished { return nil }
        terminated = true
        self.exitCode = exitCode
        return takeReadyLocked()
    }

    func markTimedOut() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if finished || timedOut { return false }
        timedOut = true
        return true
    }

    func failToLaunch(message: String) -> Finished? {
        lock.lock()
        defer { lock.unlock() }
        if finished { return nil }
        finished = true
        terminated = true
        stdoutEOF = true
        stderrEOF = true
        exitCode = -1
        stderrData = Data(message.utf8)
        outputTruncated = false
        let payload = makeFinishedLocked()
        continuation = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        return payload
    }

    func forceFinish() -> Finished? {
        lock.lock()
        defer { lock.unlock() }
        if finished { return nil }
        terminated = true
        stdoutEOF = true
        stderrEOF = true
        return takeReadyLocked()
    }

    private func takeReadyLocked() -> Finished? {
        guard !finished, terminated, stdoutEOF, stderrEOF, continuation != nil else { return nil }
        finished = true
        let payload = makeFinishedLocked()
        continuation = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        return payload
    }

    private func makeFinishedLocked() -> Finished? {
        guard let continuation else { return nil }
        let result = HomebrewExecResult(
            exitCode: exitCode,
            stdout: String(decoding: stdoutData, as: UTF8.self),
            stderr: String(decoding: stderrData, as: UTF8.self),
            timedOut: timedOut,
            outputTruncated: outputTruncated)
        return Finished(continuation: continuation, result: result)
    }
}

enum HomebrewCaskScanner {
    /// ^[A-Za-z0-9][A-Za-z0-9._+@-]{0,127}$
    static func isValidToken(_ token: String) -> Bool {
        let bytes = Array(token.utf8)
        guard !bytes.isEmpty, bytes.count <= 128, let first = bytes.first else { return false }
        guard isAlphaNumeric(first) else { return false }
        for byte in bytes.dropFirst() where !isAlphaNumeric(byte) {
            switch byte {
            case 0x2E, 0x5F, 0x2B, 0x40, 0x2D:
                continue
            default:
                return false
            }
        }
        return true
    }

    /// URL(fileURLWithPath:).resolvingSymlinksInPath().standardizedFileURL.path
    static func normalizedPath(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// 遍历 <root>/<token>/<version>/*.app，仅接受合法 token、真实存在的 .app；
    /// 解析符号链接后按 normalizedPath(真实路径) 建键；同路径多版本时取 UpdateVersion.compare 较高者。
    static func scan(roots: [URL]) -> [String: HomebrewCaskMapping] {
        let fileManager = FileManager.default
        var result: [String: HomebrewCaskMapping] = [:]

        for root in roots {
            let tokenNames = (try? fileManager.contentsOfDirectory(atPath: root.path)) ?? []
            for token in tokenNames where !token.hasPrefix(".") && isValidToken(token) {
                let tokenURL = root.appendingPathComponent(token, isDirectory: true)
                var isDirectory: ObjCBool = false
                guard fileManager.fileExists(atPath: tokenURL.path, isDirectory: &isDirectory),
                      isDirectory.boolValue else { continue }

                let versionNames = (try? fileManager.contentsOfDirectory(atPath: tokenURL.path)) ?? []
                for version in versionNames where !version.hasPrefix(".") {
                    let versionURL = tokenURL.appendingPathComponent(version, isDirectory: true)
                    var versionIsDirectory: ObjCBool = false
                    guard fileManager.fileExists(atPath: versionURL.path, isDirectory: &versionIsDirectory),
                          versionIsDirectory.boolValue else { continue }

                    let appNames = (try? fileManager.contentsOfDirectory(atPath: versionURL.path)) ?? []
                    for appName in appNames where appName.hasSuffix(".app") {
                        let caskroomAppURL = versionURL.appendingPathComponent(appName)
                        let realPath = normalizedPath(caskroomAppURL.path)
                        var appIsDirectory: ObjCBool = false
                        guard fileManager.fileExists(atPath: realPath, isDirectory: &appIsDirectory),
                              appIsDirectory.boolValue else { continue }

                        let mapping = HomebrewCaskMapping(token: token,
                                                          installedVersion: version,
                                                          appPath: realPath,
                                                          caskroomAppPath: caskroomAppURL.path)
                        if let existing = result[realPath] {
                            if UpdateVersion.compare(version, existing.installedVersion) == .orderedDescending {
                                result[realPath] = mapping
                            }
                        } else {
                            result[realPath] = mapping
                        }
                    }
                }
            }
        }
        return result
    }

    private static func isAlphaNumeric(_ byte: UInt8) -> Bool {
        (byte >= 0x30 && byte <= 0x39)
            || (byte >= 0x41 && byte <= 0x5A)
            || (byte >= 0x61 && byte <= 0x7A)
    }
}

struct HomebrewCaskInfo: Equatable, Sendable {
    let token: String
    let version: String?
    let homepage: URL?
    let autoUpdates: Bool
}

struct HomebrewOutdatedCask: Equatable, Sendable {
    let token: String
    let currentVersion: String?
}

enum HomebrewUpgradeOutcome: Equatable, Sendable {
    case succeeded
    case needsPermission(command: String)
    case failed(detail: String?)
    case timedOut
    case invalidToken
}

protocol HomebrewProviding: Sendable {
    func caskMappings() async -> [String: HomebrewCaskMapping]
    func caskInfo(for token: String) async -> HomebrewCaskInfo?
    func outdatedCasks() async -> [String: HomebrewOutdatedCask]
    func upgrade(token: String) async -> HomebrewExecResult
}

actor HomebrewClient: HomebrewProviding {
    static let defaultBrewPaths = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
    static let defaultCaskroomRoots = ["/opt/homebrew/Caskroom", "/usr/local/Caskroom"]

    private let brewPathCandidates: [String]
    private let caskroomRoots: [URL]
    private let runner: any HomebrewProcessRunning
    private let isExecutable: (String) -> Bool

    init(brewPathCandidates: [String] = defaultBrewPaths,
         caskroomRoots: [URL]? = nil,
         runner: any HomebrewProcessRunning = ProcessHomebrewRunner(),
         isExecutable: @escaping (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) {
        self.brewPathCandidates = brewPathCandidates
        self.caskroomRoots = caskroomRoots ?? Self.defaultCaskroomRoots.map { URL(fileURLWithPath: $0) }
        self.runner = runner
        self.isExecutable = isExecutable
    }

    /// 判定顺序：timedOut → .timedOut；非法 token → .invalidToken；exitCode == 0 → .succeeded；
    /// 输出含权限标记 → .needsPermission(command: "brew upgrade --cask <token>")；
    /// 否则 .failed(detail: 合并输出中最后一行非空错误截断 ≤240 字符)。
    static func classifyUpgradeResult(_ result: HomebrewExecResult, token: String) -> HomebrewUpgradeOutcome {
        if result.timedOut { return .timedOut }
        guard HomebrewCaskScanner.isValidToken(token) else { return .invalidToken }
        if result.exitCode == 0 { return .succeeded }

        let combined = [result.stdout, result.stderr]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        let lowercased = combined.lowercased()
        let permissionMarkers = [
            "sudo", "password", "permission denied", "operation not permitted", "eacces",
            "administrator", "not writable", "requires admin", "must be run",
        ]
        if permissionMarkers.contains(where: { lowercased.contains($0) }) {
            return .needsPermission(command: "brew upgrade --cask \(token)")
        }

        let lines = combined
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let detail = lines.last.map { String($0.prefix(240)) }
        return .failed(detail: detail)
    }

    func caskMappings() async -> [String: HomebrewCaskMapping] {
        HomebrewCaskScanner.scan(roots: caskroomRoots)
    }

    func caskInfo(for token: String) async -> HomebrewCaskInfo? {
        guard HomebrewCaskScanner.isValidToken(token), let brew = resolvedBrewPath() else { return nil }
        let result = await runner.run(executable: brew,
                                      arguments: ["info", "--cask", "--json=v2", token],
                                      timeout: 20,
                                      outputLimit: 4_000_000)
        guard result.exitCode == 0, !result.timedOut, !result.outputTruncated else { return nil }
        guard let root = jsonObject(from: result.stdout),
              let casks = root["casks"] as? [[String: Any]],
              let first = casks.first else { return nil }
        let version = trimmedNonEmpty(first["version"] as? String)
        let homepage = UpdateURL.web(string: first["homepage"] as? String)
        let autoUpdates = first["auto_updates"] as? Bool ?? false
        return HomebrewCaskInfo(token: token, version: version, homepage: homepage, autoUpdates: autoUpdates)
    }

    func outdatedCasks() async -> [String: HomebrewOutdatedCask] {
        guard let brew = resolvedBrewPath() else { return [:] }
        let result = await runner.run(executable: brew,
                                      arguments: ["outdated", "--cask", "--json=v2"],
                                      timeout: 25,
                                      outputLimit: 4_000_000)
        guard result.exitCode == 0, !result.timedOut, !result.outputTruncated else { return [:] }
        guard let root = jsonObject(from: result.stdout),
              let casks = root["casks"] as? [[String: Any]] else { return [:] }
        var output: [String: HomebrewOutdatedCask] = [:]
        for cask in casks {
            guard let name = cask["name"] as? String,
                  HomebrewCaskScanner.isValidToken(name) else { continue }
            output[name] = HomebrewOutdatedCask(token: name,
                                                 currentVersion: trimmedNonEmpty(cask["current_version"] as? String))
        }
        return output
    }

    func upgrade(token: String) async -> HomebrewExecResult {
        guard HomebrewCaskScanner.isValidToken(token) else {
            return HomebrewExecResult(exitCode: -1, stdout: "", stderr: "invalid token",
                                      timedOut: false, outputTruncated: false)
        }
        guard let brew = resolvedBrewPath() else {
            return HomebrewExecResult(exitCode: 127, stdout: "", stderr: "brew not found",
                                      timedOut: false, outputTruncated: false)
        }
        return await runner.run(executable: brew,
                                arguments: ["upgrade", "--cask", token],
                                timeout: 600,
                                outputLimit: 2_000_000)
    }

    private func resolvedBrewPath() -> String? {
        brewPathCandidates.first { isExecutable($0) }
    }

    private func jsonObject(from text: String) -> [String: Any]? {
        guard let data = text.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data),
              let object = raw as? [String: Any] else { return nil }
        return object
    }

    private func trimmedNonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

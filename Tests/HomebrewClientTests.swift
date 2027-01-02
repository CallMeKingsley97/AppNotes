import Foundation

private actor StubHomebrewRunner: HomebrewProcessRunning {
    struct Call: Equatable, Sendable {
        let executable: String
        let arguments: [String]
        let timeout: TimeInterval
        let outputLimit: Int
    }

    private var calls: [Call] = []
    private var result = HomebrewExecResult(exitCode: 0, stdout: "", stderr: "", timedOut: false, outputTruncated: false)
    private var delayNanoseconds: UInt64 = 0

    func setResult(_ value: HomebrewExecResult) { result = value }
    func setDelay(_ value: UInt64) { delayNanoseconds = value }
    func snapshotCalls() -> [Call] { calls }

    func run(executable: String, arguments: [String], timeout: TimeInterval, outputLimit: Int) async -> HomebrewExecResult {
        calls.append(Call(executable: executable, arguments: arguments, timeout: timeout, outputLimit: outputLimit))
        if delayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: delayNanoseconds)
        }
        return result
    }
}

private enum HomebrewFixtures {
    static func makeTempDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("appnotes-homebrew-tests-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func createDirectory(_ url: URL) {
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    static func writeJSON(_ object: Any, to url: URL? = nil) -> String {
        let data = try! JSONSerialization.data(withJSONObject: object, options: [])
        return String(decoding: data, as: UTF8.self)
    }

    static func result(exitCode: Int32 = 0, stdout: String = "", stderr: String = "",
                       timedOut: Bool = false, outputTruncated: Bool = false) -> HomebrewExecResult {
        HomebrewExecResult(exitCode: exitCode, stdout: stdout, stderr: stderr,
                           timedOut: timedOut, outputTruncated: outputTruncated)
    }

    static func script(in directory: URL, name: String, body: String, executable: Bool = true) -> URL {
        let url = directory.appendingPathComponent(name)
        try! body.write(to: url, atomically: true, encoding: .utf8)
        let permissions = executable ? 0o755 : 0o644
        try! FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
        return url
    }
}

@main
struct HomebrewClientTests {
    static func main() async {
        testTokenValidation()
        testNormalizedPath()
        testCaskroomScan()
        testClassifyUpgradeResult()
        await testClientJSONAndArguments()
        await testProcessRunnerContracts()
        print("Passed: cask token/path validation, Caskroom mapping scan, upgrade outcome classification, brew JSON parsing/argument arrays, and safe Process runner env/stdin/timeout/output limits.")
    }

    private static func testTokenValidation() {
        let valid = [
            "a", "A0", "jordanbaird-ice", "abc.def_ghi+jkl@mno-pqr",
            "a" + String(repeating: "-", count: 127),
            String(repeating: "a", count: 128),
        ]
        for token in valid {
            precondition(HomebrewCaskScanner.isValidToken(token), "Expected valid token: \(token)")
        }
        let invalid = [
            "", "-abc", ".abc", "_abc", "@abc", "+abc",
            "abc/def", "abc def", "abc:def", "abc;rm", "abc$def", "abc&def", "abc\\def",
            "应用", "abc\n", "abc\t", "abc?def", "abc=def", "abc*def", "abc%def",
            String(repeating: "a", count: 129),
        ]
        for token in invalid {
            precondition(!HomebrewCaskScanner.isValidToken(token), "Expected invalid token: \(token)")
        }
    }

    private static func testNormalizedPath() {
        let root = HomebrewFixtures.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let real = root.appendingPathComponent("real/App.app", isDirectory: true)
        HomebrewFixtures.createDirectory(real)
        let link = root.appendingPathComponent("link.app")
        try! FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: real.path)

        let expected = real.resolvingSymlinksInPath().standardizedFileURL.path
        precondition(HomebrewCaskScanner.normalizedPath(real.path) == expected)
        precondition(HomebrewCaskScanner.normalizedPath(link.path) == expected)
        precondition(HomebrewCaskScanner.normalizedPath(root.appendingPathComponent("real/../real/App.app").path) == expected)
    }

    private static func testCaskroomScan() {
        let root = HomebrewFixtures.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let caskroom = root.appendingPathComponent("Caskroom", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        HomebrewFixtures.createDirectory(caskroom)
        HomebrewFixtures.createDirectory(apps)

        let appOne = apps.appendingPathComponent("App One.app", isDirectory: true)
        let appTwo = apps.appendingPathComponent("App Two.app", isDirectory: true)
        HomebrewFixtures.createDirectory(appOne)
        HomebrewFixtures.createDirectory(appTwo)

        let one19 = caskroom.appendingPathComponent("cask-one/1.9/App One.app")
        let one110 = caskroom.appendingPathComponent("cask-one/1.10/App One.app")
        for url in [one19, one110] {
            HomebrewFixtures.createDirectory(url.deletingLastPathComponent())
            try! FileManager.default.createSymbolicLink(atPath: url.path, withDestinationPath: appOne.path)
        }
        let two30 = caskroom.appendingPathComponent("cask-two/3.0/App Two.app")
        HomebrewFixtures.createDirectory(two30.deletingLastPathComponent())
        try! FileManager.default.createSymbolicLink(atPath: two30.path, withDestinationPath: appTwo.path)

        // Entries that must be ignored.
        let invalidTokenApp = caskroom.appendingPathComponent("invalid token/1.0/Bad.app", isDirectory: true)
        HomebrewFixtures.createDirectory(invalidTokenApp)
        let leadingDash = caskroom.appendingPathComponent("-bad/1.0/Bad.app", isDirectory: true)
        HomebrewFixtures.createDirectory(leadingDash)
        let hidden = caskroom.appendingPathComponent(".hidden/1.0/Hidden.app", isDirectory: true)
        HomebrewFixtures.createDirectory(hidden)
        try! "plain file".write(to: caskroom.appendingPathComponent("plainfile"), atomically: true, encoding: .utf8)
        try! "version file".write(to: caskroom.appendingPathComponent("cask-one/not-a-directory"), atomically: true, encoding: .utf8)
        try! "notes".write(to: caskroom.appendingPathComponent("cask-one/1.10/notes.txt"), atomically: true, encoding: .utf8)
        let broken = caskroom.appendingPathComponent("cask-one/1.10/Broken.app")
        try! FileManager.default.createSymbolicLink(atPath: broken.path, withDestinationPath: apps.appendingPathComponent("Missing.app").path)
        let fileTarget = root.appendingPathComponent("not-an-app.txt")
        try! "x".write(to: fileTarget, atomically: true, encoding: .utf8)
        let fileApp = caskroom.appendingPathComponent("cask-one/1.10/File.app")
        try! FileManager.default.createSymbolicLink(atPath: fileApp.path, withDestinationPath: fileTarget.path)

        let mappings = HomebrewCaskScanner.scan(roots: [caskroom])
        precondition(mappings.count == 2, "Expected two valid cask mappings, got \(mappings.count)")
        let keyOne = HomebrewCaskScanner.normalizedPath(appOne.path)
        let keyTwo = HomebrewCaskScanner.normalizedPath(appTwo.path)
        guard let first = mappings[keyOne], let second = mappings[keyTwo] else {
            preconditionFailure("Missing expected mappings")
        }
        precondition(first.token == "cask-one")
        precondition(first.installedVersion == "1.10")
        precondition(first.appPath == keyOne)
        precondition(first.caskroomAppPath == one110.path)
        precondition(second.token == "cask-two")
        precondition(second.installedVersion == "3.0")
        precondition(second.appPath == keyTwo)
        precondition(second.caskroomAppPath == two30.path)

        precondition(HomebrewCaskScanner.scan(roots: []).isEmpty)
        precondition(HomebrewCaskScanner.scan(roots: [root.appendingPathComponent("Missing")]).isEmpty)
        precondition(HomebrewCaskScanner.scan(roots: [root.appendingPathComponent("Missing"), caskroom]).count == 2)
    }

    private static func testClassifyUpgradeResult() {
        let token = "demo-cask"
        let permission = HomebrewUpgradeOutcome.needsPermission(command: "brew upgrade --cask \(token)")

        precondition(HomebrewClient.classifyUpgradeResult(
            HomebrewFixtures.result(exitCode: 0, timedOut: true), token: token) == .timedOut)
        precondition(HomebrewClient.classifyUpgradeResult(
            HomebrewFixtures.result(exitCode: 1, stderr: "sudo required", timedOut: true), token: token) == .timedOut)
        precondition(HomebrewClient.classifyUpgradeResult(
            HomebrewFixtures.result(exitCode: 0), token: "bad token") == .invalidToken)
        precondition(HomebrewClient.classifyUpgradeResult(
            HomebrewFixtures.result(exitCode: 1, stderr: "sudo required"), token: "bad token") == .invalidToken)
        precondition(HomebrewClient.classifyUpgradeResult(
            HomebrewFixtures.result(exitCode: 0, stdout: "sudo password ignored", stderr: "warning"), token: token) == .succeeded)

        let markers = ["sudo", "Password:", "Permission denied", "Operation not permitted", "EACCES",
                       "administrator", "not writable", "requires admin", "must be run"]
        for marker in markers {
            let fromStderr = HomebrewFixtures.result(exitCode: 1, stderr: "Error: \(marker) while writing")
            precondition(HomebrewClient.classifyUpgradeResult(fromStderr, token: token) == permission,
                         "Marker from stderr not detected: \(marker)")
            let fromStdout = HomebrewFixtures.result(exitCode: 1, stdout: "error: \(marker.uppercased())")
            precondition(HomebrewClient.classifyUpgradeResult(fromStdout, token: token) == permission,
                         "Marker from stdout not detected: \(marker)")
        }

        let ordinaryFailure = HomebrewFixtures.result(
            exitCode: 1, stdout: "out first\nout last\n", stderr: "Warning: w\nError: boom\n\n")
        precondition(HomebrewClient.classifyUpgradeResult(ordinaryFailure, token: token) == .failed(detail: "Error: boom"))
        let stdoutOnly = HomebrewFixtures.result(exitCode: 2, stdout: "line one\n  line two  \n\n", stderr: "")
        precondition(HomebrewClient.classifyUpgradeResult(stdoutOnly, token: token) == .failed(detail: "line two"))
        let empty = HomebrewFixtures.result(exitCode: 1)
        precondition(HomebrewClient.classifyUpgradeResult(empty, token: token) == .failed(detail: nil))
        let longLine = String(repeating: "x", count: 300)
        let longResult = HomebrewFixtures.result(exitCode: 1, stderr: longLine)
        guard case .failed(let detail?) = HomebrewClient.classifyUpgradeResult(longResult, token: token) else {
            preconditionFailure("Long error must classify as failed")
        }
        precondition(detail.count == 240)
        precondition(detail == String(longLine.prefix(240)))
    }

    private static func testClientJSONAndArguments() async {
        let root = HomebrewFixtures.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let stub = StubHomebrewRunner()
        let brew = "/fake/brew2"
        let client = HomebrewClient(
            brewPathCandidates: ["/fake/brew1", brew],
            caskroomRoots: [root.appendingPathComponent("Caskroom")],
            runner: stub,
            isExecutable: { $0 == brew })
        precondition(HomebrewClient.defaultBrewPaths == ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"])
        precondition(HomebrewClient.defaultCaskroomRoots == ["/opt/homebrew/Caskroom", "/usr/local/Caskroom"])

        // caskInfo success: parses trimmed version, valid homepage, auto_updates bool.
        let caskJSON = HomebrewFixtures.writeJSON([
            "casks": [[
                "token": "demo-cask",
                "version": " 1.2.3 ",
                "homepage": "https://cask.example.com/download",
                "auto_updates": true,
            ]],
        ])
        await stub.setResult(HomebrewFixtures.result(exitCode: 0, stdout: caskJSON))
        let info = await client.caskInfo(for: "demo-cask")
        precondition(info == HomebrewCaskInfo(token: "demo-cask", version: "1.2.3",
                                              homepage: URL(string: "https://cask.example.com/download"),
                                              autoUpdates: true))
        var calls = await stub.snapshotCalls()
        precondition(calls.count == 1)
        precondition(calls[0].executable == brew)
        precondition(calls[0].arguments == ["info", "--cask", "--json=v2", "demo-cask"])
        precondition(calls[0].timeout == 20)
        precondition(calls[0].outputLimit == 4_000_000)

        // caskInfo fallback field handling and invalid homepage/auto_updates types.
        let partialJSON = HomebrewFixtures.writeJSON([
            "casks": [["version": "   ", "homepage": "ftp://cask.example.com/", "auto_updates": "yes"]],
        ])
        await stub.setResult(HomebrewFixtures.result(exitCode: 0, stdout: partialJSON))
        let partial = await client.caskInfo(for: "demo-cask")
        precondition(partial == HomebrewCaskInfo(token: "demo-cask", version: nil, homepage: nil, autoUpdates: false))
        await stub.setResult(HomebrewFixtures.result(exitCode: 0, stdout: HomebrewFixtures.writeJSON(["casks": [["homepage": "http://plain.example.com/"]]])))
        let defaultFields = await client.caskInfo(for: "demo-cask")
        precondition(defaultFields?.version == nil)
        precondition(defaultFields?.homepage == URL(string: "http://plain.example.com/"))
        precondition(defaultFields?.autoUpdates == false)

        // Invalid JSON shapes and failed invocations return nil without throwing.
        let invalidOutputs = [
            "not json",
            "{}",
            HomebrewFixtures.writeJSON(["casks": []]),
            HomebrewFixtures.writeJSON(["casks": [1]]),
            HomebrewFixtures.writeJSON(["casks": ["bad"]]),
            HomebrewFixtures.writeJSON([["casks": []]]),
        ]
        for output in invalidOutputs {
            await stub.setResult(HomebrewFixtures.result(exitCode: 0, stdout: output))
            let parsed = await client.caskInfo(for: "demo-cask")
            precondition(parsed == nil, "Expected nil for output: \(output)")
        }
        for result in [
            HomebrewFixtures.result(exitCode: 1, stdout: caskJSON),
            HomebrewFixtures.result(exitCode: 0, stdout: caskJSON, timedOut: true),
            HomebrewFixtures.result(exitCode: 0, stdout: caskJSON, outputTruncated: true),
        ] {
            await stub.setResult(result)
            let parsed = await client.caskInfo(for: "demo-cask")
            precondition(parsed == nil)
        }

        // Invalid tokens and missing executable never start a process.
        let callsBeforeInvalid = await stub.snapshotCalls().count
        await stub.setResult(HomebrewFixtures.result(exitCode: 0, stdout: caskJSON))
        let invalidTokenInfo = await client.caskInfo(for: "bad token")
        let emptyTokenInfo = await client.caskInfo(for: "")
        precondition(invalidTokenInfo == nil)
        precondition(emptyTokenInfo == nil)
        let callsAfterInvalid = await stub.snapshotCalls().count
        precondition(callsAfterInvalid == callsBeforeInvalid)

        let missingStub = StubHomebrewRunner()
        let missingClient = HomebrewClient(brewPathCandidates: [brew], caskroomRoots: [root],
                                           runner: missingStub, isExecutable: { _ in false })
        let missingInfo = await missingClient.caskInfo(for: "demo-cask")
        let missingOutdated = await missingClient.outdatedCasks()
        precondition(missingInfo == nil)
        precondition(missingOutdated.isEmpty)
        let missingUpgrade = await missingClient.upgrade(token: "demo-cask")
        precondition(missingUpgrade.exitCode == 127 && missingUpgrade.stderr == "brew not found")
        let missingCalls = await missingStub.snapshotCalls()
        precondition(missingCalls.isEmpty)

        // outdatedCasks parsing and filtering.
        let outdatedJSON = HomebrewFixtures.writeJSON([
            "casks": [
                ["name": "demo-cask", "current_version": " 2.0 "],
                ["name": "maccy", "current_version": "   "],
                ["name": "no-version"],
                ["name": "bad token", "current_version": "9.9"],
                ["name": 42, "current_version": "1.0"],
            ],
        ])
        await stub.setResult(HomebrewFixtures.result(exitCode: 0, stdout: outdatedJSON))
        let outdated = await client.outdatedCasks()
        precondition(outdated == [
            "demo-cask": HomebrewOutdatedCask(token: "demo-cask", currentVersion: "2.0"),
            "maccy": HomebrewOutdatedCask(token: "maccy", currentVersion: nil),
            "no-version": HomebrewOutdatedCask(token: "no-version", currentVersion: nil),
        ])
        calls = await stub.snapshotCalls()
        guard let outdatedCall = calls.last else { preconditionFailure("Missing outdated call") }
        precondition(outdatedCall.arguments == ["outdated", "--cask", "--json=v2"])
        precondition(outdatedCall.timeout == 25)
        precondition(outdatedCall.outputLimit == 4_000_000)
        for result in [
            HomebrewFixtures.result(exitCode: 1, stdout: outdatedJSON),
            HomebrewFixtures.result(exitCode: 0, stdout: outdatedJSON, timedOut: true),
            HomebrewFixtures.result(exitCode: 0, stdout: outdatedJSON, outputTruncated: true),
            HomebrewFixtures.result(exitCode: 0, stdout: "not json"),
            HomebrewFixtures.result(exitCode: 0, stdout: HomebrewFixtures.writeJSON(["casks": "bad"])),
        ] {
            await stub.setResult(result)
            let emptyOutdated = await client.outdatedCasks()
            precondition(emptyOutdated.isEmpty)
        }

        // upgrade argument array, timeout and output limit.
        let upgradeResult = HomebrewFixtures.result(exitCode: 0, stdout: "upgraded", stderr: "")
        await stub.setResult(upgradeResult)
        let upgrade = await client.upgrade(token: "demo-cask")
        precondition(upgrade == upgradeResult)
        calls = await stub.snapshotCalls()
        guard let upgradeCall = calls.last else { preconditionFailure("Missing upgrade call") }
        precondition(upgradeCall.executable == brew)
        precondition(upgradeCall.arguments == ["upgrade", "--cask", "demo-cask"])
        precondition(upgradeCall.timeout == 600)
        precondition(upgradeCall.outputLimit == 2_000_000)

        let callsBeforeBadTokens = await stub.snapshotCalls().count
        for bad in ["bad token", "demo-cask; rm -rf /", "-x", "", "a/b"] {
            let invalid = await client.upgrade(token: bad)
            precondition(invalid.exitCode == -1)
            precondition(invalid.stderr == "invalid token")
            precondition(!invalid.timedOut && !invalid.outputTruncated)
        }
        let callsAfterBadTokens = await stub.snapshotCalls().count
        precondition(callsAfterBadTokens == callsBeforeBadTokens)

        // caskMappings delegates to the Caskroom scanner without invoking brew.
        let caskroom = root.appendingPathComponent("Caskroom")
        let realApp = root.appendingPathComponent("Applications/Scan.app", isDirectory: true)
        HomebrewFixtures.createDirectory(realApp)
        let link = caskroom.appendingPathComponent("scan-cask/1.0/Scan.app")
        HomebrewFixtures.createDirectory(link.deletingLastPathComponent())
        try! FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: realApp.path)
        let callsBeforeMappings = await stub.snapshotCalls().count
        let mappings = await client.caskMappings()
        precondition(mappings[HomebrewCaskScanner.normalizedPath(realApp.path)]?.token == "scan-cask")
        let callsAfterMappings = await stub.snapshotCalls().count
        precondition(callsAfterMappings == callsBeforeMappings)
    }

    private static func testProcessRunnerContracts() async {
        let root = HomebrewFixtures.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let runner = ProcessHomebrewRunner()

        // Args are passed verbatim (no shell), stdin is /dev/null, and non-interactive env is injected.
        let probe = HomebrewFixtures.script(in: root, name: "probe.sh", body: """
        #!/bin/sh
        printf 'argc:%s\\n' "$#"
        for arg in "$@"; do printf 'arg:%s\\n' "$arg"; done
        printf 'stdin:%s\\n' "$(cat)"
        printf 'env:HOMEBREW_NO_AUTO_UPDATE=%s\\n' "${HOMEBREW_NO_AUTO_UPDATE:-}"
        printf 'env:HOMEBREW_NO_INSTALL_CLEANUP=%s\\n' "${HOMEBREW_NO_INSTALL_CLEANUP:-}"
        printf 'env:HOMEBREW_NO_ENV_HINTS=%s\\n' "${HOMEBREW_NO_ENV_HINTS:-}"
        printf 'env:HOMEBREW_NO_ANALYTICS=%s\\n' "${HOMEBREW_NO_ANALYTICS:-}"
        printf 'env:HOMEBREW_COLOR=%s\\n' "${HOMEBREW_COLOR:-}"
        printf 'env:NONINTERACTIVE=%s\\n' "${NONINTERACTIVE:-}"
        printf 'env:PATH_FIRST=%s\\n' "${PATH%%:*}"
        printf 'stderr-line\\n' >&2
        """)
        let probeResult = await runner.run(
            executable: probe.path,
            arguments: ["upgrade", "--cask", "demo-cask", "x; echo injected", "$HOME", "--json=v2"],
            timeout: 10,
            outputLimit: 10_000)
        precondition(probeResult.exitCode == 0, "Probe failed: \(probeResult)")
        precondition(!probeResult.timedOut)
        precondition(!probeResult.outputTruncated)
        let lines = probeResult.stdout.components(separatedBy: "\n")
        precondition(lines.contains("argc:6"))
        precondition(lines.contains("arg:upgrade"))
        precondition(lines.contains("arg:--cask"))
        precondition(lines.contains("arg:demo-cask"))
        precondition(lines.contains("arg:x; echo injected"))
        precondition(lines.contains("arg:$HOME"))
        precondition(lines.contains("arg:--json=v2"))
        precondition(!lines.contains("injected"))
        precondition(!lines.contains("arg:"))
        precondition(lines.contains("stdin:"))
        precondition(lines.contains("env:HOMEBREW_NO_AUTO_UPDATE=1"))
        precondition(lines.contains("env:HOMEBREW_NO_INSTALL_CLEANUP=1"))
        precondition(lines.contains("env:HOMEBREW_NO_ENV_HINTS=1"))
        precondition(lines.contains("env:HOMEBREW_NO_ANALYTICS=1"))
        precondition(lines.contains("env:HOMEBREW_COLOR=0"))
        precondition(lines.contains("env:NONINTERACTIVE=1"))
        precondition(lines.contains("env:PATH_FIRST=\(root.path)"))
        precondition(probeResult.stderr.contains("stderr-line"))

        // Small output and non-zero exit code.
        let failing = HomebrewFixtures.script(in: root, name: "failing.sh", body: """
        #!/bin/sh
        printf 'out-ok\\n'
        printf 'err-line\\n' >&2
        exit 7
        """)
        let failingResult = await runner.run(executable: failing.path, arguments: ["a"], timeout: 5, outputLimit: 10_000)
        precondition(failingResult.exitCode == 7)
        precondition(failingResult.stdout.contains("out-ok"))
        precondition(failingResult.stderr.contains("err-line"))
        precondition(!failingResult.timedOut && !failingResult.outputTruncated)

        // Timeout terminates the child process and reports timedOut.
        let timeoutStart = Date()
        let timedOut = await runner.run(executable: "/bin/sleep", arguments: ["5"], timeout: 0.3, outputLimit: 1_000)
        let timeoutElapsed = Date().timeIntervalSince(timeoutStart)
        precondition(timedOut.timedOut, "Expected timedOut result, got \(timedOut)")
        precondition(timeoutElapsed < 5.0, "Timeout took too long: \(timeoutElapsed)s")

        // Output beyond the limit truncates and terminates the process.
        let noisy = HomebrewFixtures.script(in: root, name: "noisy.sh", body: """
        #!/bin/sh
        i=0
        while [ $i -lt 500 ]; do
          printf '01234567890123456789012345678901234567890123456789\\n'
          i=$((i + 1))
        done
        """)
        let noisyStart = Date()
        let noisyResult = await runner.run(executable: noisy.path, arguments: [], timeout: 10, outputLimit: 120)
        let noisyElapsed = Date().timeIntervalSince(noisyStart)
        precondition(noisyResult.outputTruncated, "Expected output truncation")
        precondition(noisyResult.stdout.utf8.count <= 120, "Output exceeded limit: \(noisyResult.stdout.utf8.count)")
        precondition(!noisyResult.timedOut)
        precondition(noisyElapsed < 5.0, "Truncation took too long: \(noisyElapsed)s")

        // Launch failure returns exitCode -1 with the error detail and does not hang.
        let missing = root.appendingPathComponent("does-not-exist-\(UUID().uuidString)")
        let launchFailure = await runner.run(executable: missing.path, arguments: ["info"], timeout: 5, outputLimit: 1_000)
        precondition(launchFailure.exitCode == -1)
        precondition(!launchFailure.timedOut)
        precondition(!launchFailure.outputTruncated)
        precondition(!launchFailure.stderr.isEmpty)

        let nonExecutable = HomebrewFixtures.script(in: root, name: "plain.sh", body: "#!/bin/sh\necho nope\n", executable: false)
        let permissionFailure = await runner.run(executable: nonExecutable.path, arguments: [], timeout: 5, outputLimit: 1_000)
        precondition(permissionFailure.exitCode == -1)
        precondition(!permissionFailure.stderr.isEmpty)
    }
}

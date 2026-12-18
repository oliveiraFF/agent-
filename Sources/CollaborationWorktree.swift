import Foundation
import CryptoKit

// Orca-inspired git worktree isolation (with macOS APFS copy-on-write shared caches)
// and Orchestration vs Handoff lean-receipt context protocol.
extension CollaborationStore {
    static let defaultSharedDirs = ["node_modules", ".cache", ".venv", ".build", "Pods"]
    static let defaultIncludeFiles = [".env", ".env.local"]

    static func runGitOrTool(_ executable: String, _ args: [String], environment: [String: String] = [:], timeout: TimeInterval = 45) -> (code: Int32, stdout: String, stderr: String, stdoutData: Data) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        if !environment.isEmpty {
            proc.environment = ProcessInfo.processInfo.environment.merging(environment) { _, value in value }
        }
        let out = Pipe(), err = Pipe()
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = out
        proc.standardError = err
        do {
            try proc.run()
        } catch {
            return (-1, "", error.localizedDescription, Data())
        }
        let timer = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        // Drain both pipes so verbose Git diagnostics cannot stall patch generation.
        let stderrRead = DispatchGroup()
        let stderrBuffer = NSMutableData()
        stderrRead.enter()
        DispatchQueue.global().async {
            stderrBuffer.append(err.fileHandleForReading.readDataToEndOfFile())
            stderrRead.leave()
        }
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        stderrRead.wait()
        proc.waitUntilExit()
        timer.cancel()
        return (
            proc.terminationStatus,
            String(decoding: outData, as: UTF8.self).trimmed,
            String(decoding: stderrBuffer as Data, as: UTF8.self).trimmed,
            outData
        )
    }

    private static func safeRelativeEntry(_ raw: String) -> String? {
        let cleaned = raw.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleaned.isEmpty, !cleaned.hasPrefix("."), cleaned != "..",
              !cleaned.contains(".."), !cleaned.contains("\0") else {
            // Allow dotfiles like ".cache", ".venv", ".env", ".env.local", ".build"
            let c = raw.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !c.isEmpty, c != ".", c != "..", !c.contains(".."), !c.contains("\0"),
                  !c.hasPrefix("/"), c != ".git", !c.hasPrefix(".git/") else { return nil }
            return c
        }
        guard cleaned != ".git", !cleaned.hasPrefix(".git/") else { return nil }
        return cleaned
    }

    private static func sanitizeBranchSegment(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let mapped = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let text = String(mapped).trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
        return text.isEmpty ? "card" : String(text.prefix(32))
    }

    static func isGitRepository(_ path: String) -> Bool {
        let trimmed = path.trimmed
        guard !trimmed.isEmpty else { return false }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: trimmed, isDirectory: &isDir), isDir.boolValue else { return false }
        let res = runGitOrTool("/usr/bin/git", ["-C", trimmed, "rev-parse", "--is-inside-work-tree"], timeout: 10)
        return res.code == 0 && res.stdout == "true"
    }

    static func hasOriginalBranch(_ worktree: CollabWorktree) -> Bool {
        let branch = runGitOrTool("/usr/bin/git", ["-C", worktree.path, "symbolic-ref", "--quiet", "--short", "HEAD"], timeout: 10)
        return branch.code == 0 && branch.stdout == worktree.branch
    }

    static func repositoryRoot(_ path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        let result = runGitOrTool("/usr/bin/git", ["-C", path, "rev-parse", "--show-toplevel"], timeout: 10)
        guard result.code == 0, result.stdout.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: result.stdout).resolvingSymlinksInPath().path
    }

    func worktreeHooks(for run: CollabRun) -> WorktreeHooks {
        guard let path = run.repoPath else { return WorktreeHooks() }
        let canonical = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        return preferences.repositories?[canonical] ?? WorktreeHooks()
    }

    func configureWorktreeHooks(_ id: String, values: Object) throws {
        guard let run = runs.first(where: { $0.id == id }), let repo = run.repoPath,
              let root = Self.repositoryRoot(repo), root == URL(fileURLWithPath: repo).resolvingSymlinksInPath().path else {
            throw CoordinationError("请绑定 Git 仓库根目录后再配置 Hook。")
        }
        func field(_ key: String, limit: Int = 2000) throws -> String? {
            let value = (values[key] as? String ?? "").trimmed
            guard value.utf8.count <= limit, !value.contains("\0") else { throw CoordinationError("Hook 配置格式或长度无效。") }
            return value.isEmpty ? nil : value
        }
        let path = try field("previewPath", limit: 500) ?? "/"
        guard path.hasPrefix("/"), !path.hasPrefix("//"), !path.contains("\\"), !path.contains(where: \.isWhitespace) else {
            throw CoordinationError("截图页面需填写本地路径，例如 /orders。")
        }
        let hooks = try WorktreeHooks(setupCmd: field("setupCmd"), verifyCmd: field("verifyCmd"),
                                     previewCmd: field("previewCmd"), previewPath: path)
        var next = preferences
        if next.repositories == nil { next.repositories = [:] }
        next.repositories?[root] = hooks
        try savePreferences(next)
    }

    static func hookEnvironment() -> [String: String] {
        var environment = codexEnvironment(ProcessInfo.processInfo.environment)
        environment["PATH"] = NSHomeDirectory() + "/.local/bin:/opt/homebrew/bin:/usr/local/bin:" +
            (environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        return environment
    }

    static func stopLocalProcess(_ process: Process) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        let target = getpgid(pid) == pid ? -pid : pid
        kill(target, SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
            if target < 0 || process.isRunning { kill(target, SIGKILL) }
        }
    }

    static func logTail(_ file: URL, limit: Int = 26) -> String {
        guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              info.isRegularFile == true, info.isSymbolicLink != true,
              let handle = try? FileHandle(forReadingFrom: file) else { return "" }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd() else { return "" }
        let start = end > 16_384 ? end - 16_384 : 0
        do {
            try handle.seek(toOffset: start)
            let data = try handle.read(upToCount: 16_384) ?? Data()
            var lines = String(decoding: data, as: UTF8.self).components(separatedBy: .newlines)
            if start > 0 && lines.count > 1 { lines.removeFirst() }
            return lines.filter { !$0.trimmed.isEmpty }.suffix(limit).map { String($0.prefix(700)) }.joined(separator: "\n")
        } catch { return "" }
    }

    func taskLog(_ id: String, attempt: String, name: String = "stream.log") throws -> URL {
        guard UUID(uuidString: attempt) != nil else { throw CoordinationError("无效的执行编号。") }
        let parent = try workspaceDirectory(id).appendingPathComponent("日志", isDirectory: true)
        try ensureDirectory(parent)
        let folder = parent.appendingPathComponent(attempt, isDirectory: true)
        try ensureDirectory(folder)
        return folder.appendingPathComponent(name)
    }

    static func runWorktreeHook(_ command: String, in directory: URL, log: URL) -> (Int32, String) {
        do {
            try Data().write(to: log, options: .withoutOverwriting)
            let handle = try FileHandle(forWritingTo: log)
            defer { try? handle.close() }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/sh")
            proc.arguments = ["-c", command]
            proc.currentDirectoryURL = directory
            proc.environment = hookEnvironment()
            proc.standardInput = FileHandle.nullDevice
            proc.standardOutput = handle
            proc.standardError = handle
            try proc.run()
            let timeout = DispatchWorkItem { stopLocalProcess(proc) }
            DispatchQueue.global().asyncAfter(deadline: .now() + 180, execute: timeout)
            proc.waitUntilExit()
            timeout.cancel()
            let status = proc.terminationReason == .uncaughtSignal ? 128 + proc.terminationStatus : proc.terminationStatus
            return (status, logTail(log))
        } catch { return (-1, error.localizedDescription) }
    }

    @discardableResult
    func ensureWorktreeSetup(_ id: String, cardID: String, done: @escaping (String?) -> Void) throws -> Bool {
        guard let run = runs.first(where: { $0.id == id }), let command = worktreeHooks(for: run).setupCmd else { return false }
        let wt = try prepareWorktree(runID: id, cardID: cardID)
        let key = digest(Data(command.utf8))
        guard wt.setupKey != key else { return false }
        guard !worktreeSetups.contains(wt.path) else { throw CoordinationError("此 Worktree 正在执行 setup。") }
        let log = try taskLog(id, attempt: UUID().uuidString, name: "setup.log")
        try update(id) { draft in draft.cards[try draft.index(cardID)].note = "正在执行 Worktree setup…" }
        worktreeSetups.insert(wt.path)
        DispatchQueue.global(qos: .utility).async {
            let (code, output) = Self.runWorktreeHook(command, in: URL(fileURLWithPath: wt.path), log: log)
            DispatchQueue.main.async {
                self.worktreeSetups.remove(wt.path)
                do {
                    guard let latest = self.runs.first(where: { $0.id == id }), !["done", "cancelled"].contains(latest.state),
                          let current = self.worktreeHooks(for: latest).setupCmd, self.digest(Data(current.utf8)) == key else {
                        throw CoordinationError("任务或 setup 配置已更新，请重试。")
                    }
                    let message = code == 0 ? nil : "Worktree setup 退出码 \(code) · \(String(output.suffix(500)))"
                    try self.update(id) { draft in
                        let index = try draft.index(cardID)
                        guard draft.cards[index].worktree?.path == wt.path else { throw CoordinationError("Worktree 已更新。") }
                        if code == 0 { draft.cards[index].worktree?.setupKey = key }
                        draft.cards[index].note = message ?? ""
                        draft.log(draft.cards[index].title + " · " + (message ?? "Worktree setup 通过"))
                        if code != 0 { draft.autopilot = false; draft.autopilotNote = message }
                    }
                    done(message)
                } catch { done(error.localizedDescription) }
            }
        }
        return true
    }

    struct ReviewCheckout {
        let repo: String
        let directory: URL
        let base: String
        let tree: String

        func unchanged() -> Bool {
            CollaborationStore.runGitOrTool("/usr/bin/git", ["-C", directory.path, "diff", "--quiet", tree, "--"]).code == 0
        }

        func remove() {
            _ = CollaborationStore.runGitOrTool("/usr/bin/git", ["-C", repo, "worktree", "remove", "--force", directory.path])
        }
    }

    static func repoHead(_ repo: String) -> String? {
        let result = runGitOrTool("/usr/bin/git", ["-C", repo, "rev-parse", "--verify", "HEAD"], timeout: 10)
        return result.code == 0 ? result.stdout : nil
    }

    static func prepareReviewCheckout(repo: String, base: String, directory: URL, patch: URL) throws -> ReviewCheckout {
        func git(_ path: String, _ args: [String]) throws -> String {
            let result = runGitOrTool("/usr/bin/git", ["-C", path, "-c", "core.hooksPath=/dev/null"] + args)
            guard result.code == 0 else { throw CoordinationError(result.stderr.isEmpty ? "无法准备待验收 Worktree。" : result.stderr) }
            return result.stdout
        }
        _ = try git(repo, ["worktree", "add", "--detach", directory.path, base])
        let checkout = ReviewCheckout(repo: repo, directory: directory, base: base, tree: "")
        do {
            _ = try git(directory.path, ["apply", "--index", patch.path])
            let tree = try git(directory.path, ["write-tree"])
            return ReviewCheckout(repo: repo, directory: directory, base: base, tree: tree)
        } catch {
            checkout.remove()
            throw error
        }
    }

    func verifyConfiguration(_ hooks: WorktreeHooks) -> String {
        digest(Data((hooks.setupCmd ?? "").utf8) + Data([0]) + Data((hooks.verifyCmd ?? "").utf8))
    }

    func currentWorktreeVerification(_ run: CollabRun, hooks: WorktreeHooks) -> WorktreeVerification? {
        guard let result = run.worktreeVerification, let repo = run.repoPath,
              result.patchDigest == run.patchDigest, result.configuration == verifyConfiguration(hooks),
              result.baseCommit == Self.repoHead(repo) else { return nil }
        return result
    }

    func startWorktreeVerification(_ id: String, done: @escaping (String?) -> Void) throws {
        try checkReview(id)
        guard let run = runs.first(where: { $0.id == id }), let repo = run.repoPath, let hash = run.patchDigest,
              let base = Self.repoHead(repo) else { throw CoordinationError("请先收集并绑定待验收的 Git 差异。") }
        let hooks = worktreeHooks(for: run)
        guard let verify = hooks.verifyCmd else { throw CoordinationError("此仓库未配置 verify。") }
        guard !reviewChecks.contains(id) else { return }
        let configuration = verifyConfiguration(hooks)
        let attempt = UUID().uuidString
        let log = try taskLog(id, attempt: attempt, name: "verify.log")
        let folder = log.deletingLastPathComponent()
        let patch = folder.appendingPathComponent("待验收.patch")
        try publishCopy(boundPatch(hash), to: patch)
        let directory = try workspaceDirectory(id).appendingPathComponent("工作/verify-\(attempt)", isDirectory: true)
        reviewChecks.insert(id)
        DispatchQueue.global(qos: .utility).async {
            let outcome: (Int32, String)
            do {
                let checkout = try Self.prepareReviewCheckout(repo: repo, base: base, directory: directory, patch: patch)
                defer { checkout.remove() }
                let setup = hooks.setupCmd.map { Self.runWorktreeHook($0, in: directory, log: folder.appendingPathComponent("setup.log")) }
                if let setup, setup.0 != 0 {
                    outcome = (setup.0, "setup · " + setup.1)
                } else if !checkout.unchanged() {
                    outcome = (-1, "setup 修改了待验收文件。")
                } else {
                    let verification = Self.runWorktreeHook(verify, in: directory, log: log)
                    outcome = checkout.unchanged() ? verification : (-1, "verify 修改了待验收文件。\n" + verification.1)
                }
            } catch { outcome = (-1, error.localizedDescription) }
            DispatchQueue.main.async {
                self.reviewChecks.remove(id)
                do {
                    try self.update(id) { draft in
                        guard draft.state == "active", draft.patchDigest == hash,
                              self.verifyConfiguration(self.worktreeHooks(for: draft)) == configuration else {
                            throw CoordinationError("待验收差异或 Hook 配置已更新，请重新验证。")
                        }
                        draft.worktreeVerification = WorktreeVerification(patchDigest: hash, baseCommit: base,
                            configuration: configuration, exitCode: outcome.0, output: outcome.1,
                            finishedAt: ISO8601DateFormatter().string(from: Date()))
                        draft.log("Worktree verify · 退出码 \(outcome.0) · SHA-256 " + hash)
                    }
                    done(nil)
                } catch { done(error.localizedDescription) }
            }
        }
    }

    func bindRepoPath(_ id: String, repoPath: String, sharedDirs: [String]? = nil, includeFiles: [String]? = nil) throws {
        var trimmed = repoPath.trimmed
        if !trimmed.isEmpty {
            guard let root = Self.repositoryRoot(trimmed) else {
                throw CoordinationError("所选目录不是有效的 Git 仓库，无法创建独立 worktree。")
            }
            trimmed = root
        }
        try update(id) { run in
            guard !["done", "cancelled"].contains(run.state) else {
                throw CoordinationError("已结束的任务不能再修改绑定仓库。")
            }
            if run.repoPath != trimmed && run.cards.contains(where: { $0.worktree != nil }) {
                throw CoordinationError("已创建 Worktree 的任务须保留原仓库绑定。")
            }
            run.repoPath = trimmed.isEmpty ? nil : trimmed
            if let sharedDirs { run.sharedDirs = sharedDirs }
            if let includeFiles { run.includeFiles = includeFiles }
            if trimmed.isEmpty {
                run.log("已解除目标 Git 仓库绑定")
            } else {
                run.log("已绑定目标 Git 仓库 · \(URL(fileURLWithPath: trimmed).lastPathComponent)")
            }
        }
    }

    @discardableResult
    func prepareWorktree(runID: String, cardID: String) throws -> CollabWorktree {
        guard let run = runs.first(where: { $0.id == runID }),
              let card = run.cards.first(where: { $0.id == cardID }) else {
            throw CoordinationError("找不到目标任务或卡片。")
        }
        guard !["done", "cancelled"].contains(run.state) else { throw CoordinationError("归档任务无法新建 Worktree。") }
        guard let repo = run.repoPath?.trimmed, !repo.isEmpty else {
            throw CoordinationError("该任务尚未绑定 Git 仓库，请先选择目标仓库目录。")
        }
        guard Self.isGitRepository(repo) else {
            throw CoordinationError("绑定的目录不是有效的 Git 仓库：\(repo)")
        }

        let fm = FileManager.default
        if let existing = card.worktree, existing.state != "cleaned",
           fm.fileExists(atPath: existing.path) {
            return existing
        }

        let headRes = Self.runGitOrTool("/usr/bin/git", ["-C", repo, "rev-parse", "HEAD"], timeout: 10)
        guard headRes.code == 0, !headRes.stdout.isEmpty else {
            throw CoordinationError("目标 Git 仓库尚无提交记录（HEAD 不存在），请先至少提交一次。")
        }
        let baseCommit = headRes.stdout

        let workspace = try workspaceFolder(runID)
        let workDir = workspace.appendingPathComponent("工作", isDirectory: true)
        let safeCard = Self.sanitizeBranchSegment(cardID)
        let wtURL = workDir.appendingPathComponent("wt-\(safeCard)", isDirectory: true)

        if fm.fileExists(atPath: wtURL.path) {
            throw CoordinationError("Worktree 路径已有文件，请核对后重试：\(wtURL.path)")
        }

        let runShort = String(runID.prefix(8)).lowercased()
        var branch = "collab/\(runShort)-\(safeCard)"
        let branchCheck = Self.runGitOrTool("/usr/bin/git", ["-C", repo, "show-ref", "--verify", "--quiet", "refs/heads/\(branch)"], timeout: 10)
        if branchCheck.code == 0 {
            let suffix = String(UUID().uuidString.prefix(4)).lowercased()
            branch = "collab/\(runShort)-\(safeCard)-\(suffix)"
        }

        let addRes = Self.runGitOrTool("/usr/bin/git", ["-C", repo, "worktree", "add", "-b", branch, wtURL.path, baseCommit], timeout: 45)
        guard addRes.code == 0 else {
            throw CoordinationError("创建 git worktree 失败：\(addRes.stderr.isEmpty ? addRes.stdout : addRes.stderr)")
        }

        // APFS zero-copy clone (cp -cR) for shared cache directories (node_modules, .cache, .venv, etc.)
        let repoURL = URL(fileURLWithPath: repo, isDirectory: true)
        let sharedCandidates = (run.sharedDirs?.isEmpty == false ? run.sharedDirs! : Self.defaultSharedDirs)
        var clonedDirs: [String] = []
        for raw in sharedCandidates {
            guard let rel = Self.safeRelativeEntry(raw) else { continue }
            let src = repoURL.appendingPathComponent(rel)
            let dst = wtURL.appendingPathComponent(rel)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: src.path, isDirectory: &isDir), isDir.boolValue,
                  !fm.fileExists(atPath: dst.path) else { continue }
            let parent = dst.deletingLastPathComponent()
            if !fm.fileExists(atPath: parent.path) {
                try? fm.createDirectory(at: parent, withIntermediateDirectories: true)
            }
            // macOS APFS copy-on-write clone: instant & zero extra disk blocks
            let cloneRes = Self.runGitOrTool("/bin/cp", ["-cR", src.path, dst.path], timeout: 60)
            if cloneRes.code == 0 {
                clonedDirs.append(rel)
            } else {
                // Fallback for non-APFS volumes
                let fallback = Self.runGitOrTool("/bin/cp", ["-R", src.path, dst.path], timeout: 60)
                if fallback.code == 0 { clonedDirs.append(rel) }
            }
        }

        // Copy .worktreeinclude local config files (.env, .env.local, etc.)
        let includeCandidates = (run.includeFiles?.isEmpty == false ? run.includeFiles! : Self.defaultIncludeFiles)
        var copiedFiles: [String] = []
        for raw in includeCandidates {
            guard let rel = Self.safeRelativeEntry(raw) else { continue }
            let src = repoURL.appendingPathComponent(rel)
            let dst = wtURL.appendingPathComponent(rel)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: src.path, isDirectory: &isDir), !isDir.boolValue,
                  !fm.fileExists(atPath: dst.path) else { continue }
            let parent = dst.deletingLastPathComponent()
            if !fm.fileExists(atPath: parent.path) {
                try? fm.createDirectory(at: parent, withIntermediateDirectories: true)
            }
            let cpRes = Self.runGitOrTool("/bin/cp", ["-p", src.path, dst.path], timeout: 15)
            if cpRes.code == 0 { copiedFiles.append(rel) }
        }

        let wt = CollabWorktree(
            path: wtURL.path,
            branch: branch,
            baseCommit: baseCommit,
            sharedLinked: clonedDirs,
            includedFiles: copiedFiles,
            state: "active",
            patchPath: nil,
            patchSHA256: nil
        )
        try update(runID) { draft in
            let idx = try draft.index(cardID)
            draft.cards[idx].worktree = wt
            let cacheNote = clonedDirs.isEmpty ? "无命中共享缓存" : "APFS 零拷贝克隆 \(clonedDirs.joined(separator: "、"))"
            let envNote = copiedFiles.isEmpty ? "" : " · 注入配置 \(copiedFiles.joined(separator: "、"))"
            draft.log("\(draft.cards[idx].title) · 已创建独立 worktree（\(branch) · \(cacheNote)\(envNote)）")
        }
        return wt
    }

    @discardableResult
    func extractWorktreePatch(runID: String, cardID: String, bindToRun: Bool = true) throws -> (patchURL: URL, sha256: String, size: Int) {
        guard let patch = try exportWorktreePatch(runID: runID, cardID: cardID) else {
            throw CoordinationError("worktree 中暂无代码改动，无法生成补丁。")
        }
        if bindToRun {
            try? attachPatch(runID, path: patch.patchURL)
        }
        return patch
    }

    func exportWorktreePatch(runID: String, cardID: String) throws -> (patchURL: URL, sha256: String, size: Int)? {
        guard let run = runs.first(where: { $0.id == runID }),
              let card = run.cards.first(where: { $0.id == cardID }),
              let wt = card.worktree, wt.state != "cleaned" else {
            throw CoordinationError("该卡片尚未创建可用的独立 worktree。")
        }
        guard FileManager.default.fileExists(atPath: wt.path) else {
            throw CoordinationError("worktree 目录不存在：\(wt.path)")
        }

        let patchData = try Self.worktreeDiff(wt)
        guard !patchData.isEmpty else { return nil }
        let patchName = "\(Self.sanitizeBranchSegment(cardID)).patch"
        let workspace = try workspaceFolder(runID)
        let deliveryDir = workspace.appendingPathComponent("交付", isDirectory: true)
        let patchURL = deliveryDir.appendingPathComponent(patchName)
        try patchData.write(to: patchURL, options: .atomic)

        let sha = SHA256.hash(data: patchData).map { String(format: "%02x", $0) }.joined()
        let relPatch = "交付/\(patchName)"

        try update(runID) { draft in
            let idx = try draft.index(cardID)
            draft.cards[idx].worktree?.state = "extracted"
            draft.cards[idx].worktree?.patchPath = relPatch
            draft.cards[idx].worktree?.patchSHA256 = sha
            draft.cards[idx].briefReceipt?.patch = relPatch
            draft.cards[idx].briefReceipt?.patchSHA256 = sha
            draft.log("\(draft.cards[idx].title) · 已从 worktree 自动导出补丁 \(relPatch)（SHA-256 \(sha.prefix(8))…）")
        }

        return (patchURL, sha, patchData.count)
    }

    static func worktreeDiff(_ wt: CollabWorktree) throws -> Data {
        let exclusions = (wt.sharedLinked + wt.includedFiles).map { ":(top,literal,exclude)" + $0 }
        let paths = ["--", "."] + exclusions
        let prefix = ["-C", wt.path, "-c", "core.splitIndex=false"]

        func git(_ args: [String], environment: [String: String] = [:]) throws -> (String, Data) {
            let result = runGitOrTool("/usr/bin/git", prefix + args, environment: environment)
            guard result.code == 0 else { throw CoordinationError("导出 worktree 差异失败：\(result.stderr)") }
            return (result.stdout, result.stdoutData)
        }

        // Keep the worker's staging intact while giving new files intent-to-add entries.
        let scratch = try makePatchScratchDirectory()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let index = scratch.appendingPathComponent("index")
        let (indexPath, _) = try git(["rev-parse", "--path-format=absolute", "--git-path", "index"])
        try FileManager.default.copyItem(at: URL(fileURLWithPath: indexPath), to: index)
        let environment = ["GIT_INDEX_FILE": index.path]
        let (_, untracked) = try git(["ls-files", "--others", "--exclude-standard", "-z"] + paths, environment: environment)
        if !untracked.isEmpty {
            let pathList = scratch.appendingPathComponent("paths")
            try untracked.write(to: pathList)
            _ = try git(["--literal-pathspecs", "add", "-N", "--pathspec-from-file=\(pathList.path)", "--pathspec-file-nul"], environment: environment)
        }
        let (_, patch) = try git(["diff"] + patchDiffOptions + [wt.baseCommit] + paths, environment: environment)
        return patch
    }

    private static let patchDiffOptions = ["--binary", "--no-color", "--no-ext-diff", "--no-textconv", "--src-prefix=a/", "--dst-prefix=b/"]

    private static func makePatchScratchDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("collab-patch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return directory
    }

    func combineWorktreePatches(_ patches: [Data], repoPath: String) throws -> Data {
        let scratch = try Self.makePatchScratchDirectory()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let objects = scratch.appendingPathComponent("objects", isDirectory: true)
        let info = objects.appendingPathComponent("info", isDirectory: true)
        try FileManager.default.createDirectory(at: info, withIntermediateDirectories: true)
        let environment = ["GIT_INDEX_FILE": scratch.appendingPathComponent("index").path,
                           "GIT_OBJECT_DIRECTORY": objects.path]
        let prefix = ["-C", repoPath, "-c", "core.splitIndex=false"]

        func git(_ args: [String], environment: [String: String] = [:]) throws -> (String, Data) {
            let result = Self.runGitOrTool("/usr/bin/git", prefix + args, environment: environment)
            guard result.code == 0 else { throw CoordinationError("无法合成 Worktree 补丁：\(result.stderr)") }
            return (result.stdout, result.stdoutData)
        }

        // Reuse existing Git objects while keeping the combined patch's objects and index in scratch space.
        let (repoObjects, _) = try git(["rev-parse", "--path-format=absolute", "--git-path", "objects"])
        try Data((repoObjects + "\n").utf8).write(to: info.appendingPathComponent("alternates"))
        let (base, _) = try git(["rev-parse", "HEAD"])
        _ = try git(["read-tree", base], environment: environment)
        let input = scratch.appendingPathComponent("input.patch")
        for patch in patches {
            try patch.write(to: input)
            _ = try git(["apply", "--cached", "--whitespace=nowarn", input.path], environment: environment)
        }
        let (_, combined) = try git(["diff", "--cached"] + Self.patchDiffOptions + [base, "--"], environment: environment)
        return combined
    }

    @discardableResult
    func cleanupWorktrees(runID: String, cardID: String? = nil) throws -> Int {
        guard let run = runs.first(where: { $0.id == runID }) else {
            throw CoordinationError("找不到目标任务。")
        }
        let repo = run.repoPath?.trimmed ?? ""
        var cleaned = 0
        try update(runID) { draft in
            for idx in draft.cards.indices {
                if let cardID, draft.cards[idx].id != cardID { continue }
                guard let wt = draft.cards[idx].worktree, wt.state != "cleaned" else { continue }
                guard !["running", "dispatched", "awaitingDecision"].contains(draft.cards[idx].status),
                      !worktreeSetups.contains(wt.path), !repo.isEmpty else {
                    throw CoordinationError("执行中的 Worktree 无法清理。")
                }
                let removed = Self.runGitOrTool("/usr/bin/git", ["-C", repo, "worktree", "remove", "--force", wt.path], timeout: 30)
                guard removed.code == 0 else { throw CoordinationError("Git 未能清理 Worktree：" + removed.stderr) }
                draft.cards[idx].worktree?.state = "cleaned"
                cleaned += 1
            }
            if cleaned > 0 {
                draft.log("已清理 \(cleaned) 个独立 worktree（原仓库与分支记录不受影响）")
            }
        }
        return cleaned
    }

    func cleanupArchivedWorktrees() -> Object {
        var trees = 0, branches = 0, kept = [String]()
        let currentDirectories = Self.runGitOrTool("/usr/sbin/lsof", ["-nP", "-d", "cwd", "-Fn"], timeout: 10)
        guard currentDirectories.code == 0 else {
            return ["worktrees": 0, "branches": 0, "kept": ["无法核对进程的工作目录。本次保留所有 Worktree。"]]
        }
        let busy = currentDirectories.stdout.split(separator: "\n").compactMap { line -> String? in
            guard line.hasPrefix("n/") else { return nil }
            return URL(fileURLWithPath: String(line.dropFirst())).resolvingSymlinksInPath().path
        }
        for run in runs where ["done", "cancelled"].contains(run.state) {
            guard let repo = run.repoPath, !reviewChecks.contains(run.id), !screenshotChecks.contains(run.id) else { continue }
            for card in run.cards {
                guard let wt = card.worktree, wt.branch.hasPrefix("collab/"),
                      UUID(uuidString: run.id) != nil, !worktreeSetups.contains(wt.path) else { continue }
                let expected = try? workspaceFolder(run.id).appendingPathComponent("工作/wt-\(Self.sanitizeBranchSegment(card.id))").standardizedFileURL.path
                guard expected == URL(fileURLWithPath: wt.path).standardizedFileURL.path else {
                    kept.append("\(wt.branch) · 路径与任务记录不符"); continue
                }
                let canonical = URL(fileURLWithPath: wt.path).resolvingSymlinksInPath().path
                guard !busy.contains(where: { $0 == canonical || $0.hasPrefix(canonical + "/") }) else {
                    kept.append("\(wt.branch) · 有进程正在使用此目录"); continue
                }
                func git(_ args: [String]) -> (code: Int32, stdout: String, stderr: String, stdoutData: Data) {
                    Self.runGitOrTool("/usr/bin/git", ["-C", repo] + args, timeout: 20)
                }
                let branchRef = "refs/heads/" + wt.branch
                let branchExists = git(["show-ref", "--verify", "--quiet", branchRef]).code == 0
                let headMerged = !branchExists || git(["merge-base", "--is-ancestor", branchRef, "HEAD"]).code == 0
                if wt.state != "cleaned" {
                    do {
                        let listing = git(["worktree", "list", "--porcelain", "-z"])
                        guard listing.code == 0 else { throw CoordinationError(listing.stderr) }
                        let registered = String(decoding: listing.stdoutData, as: UTF8.self).split(separator: "\0")
                            .contains { entry in
                                guard entry.hasPrefix("worktree ") else { return false }
                                let path = URL(fileURLWithPath: String(entry.dropFirst(9))).resolvingSymlinksInPath().path
                                return path == canonical
                            }
                        if FileManager.default.fileExists(atPath: wt.path) {
                            guard registered else { throw CoordinationError("目录未登记在此 Git 仓库") }
                            let changes = try Self.worktreeDiff(wt)
                            if !changes.isEmpty {
                                let hash = digest(changes)
                                let latest = card.dispatches?.last
                                let delivered = latest?.worktreePatch.map {
                                    $0.digest == hash && (try? verifiedArtifact($0)) != nil
                                } ?? false
                                let bound = wt.patchSHA256 == hash && run.patchDigest == hash && (try? boundPatch(hash)) != nil
                                guard latest?.status == "delivered", delivered || bound else {
                                    throw CoordinationError("发现尚未交付的改动或缺少可核验的补丁")
                                }
                            }
                            let head = Self.repoHead(wt.path)
                            guard head != nil, head == Self.repoHead(repo) ||
                                    (branchExists && head == git(["rev-parse", "--verify", branchRef]).stdout) else {
                                throw CoordinationError("发现游离提交")
                            }
                            for relative in wt.includedFiles {
                                let copy = URL(fileURLWithPath: wt.path).appendingPathComponent(relative).path
                                let source = URL(fileURLWithPath: repo).appendingPathComponent(relative).path
                                if !FileManager.default.fileExists(atPath: copy) ||
                                    FileManager.default.contentsEqual(atPath: source, andPath: copy) { continue }
                                let tracked = Self.runGitOrTool("/usr/bin/git", ["-C", wt.path, "ls-files", "--error-unmatch", "--", relative])
                                let clean = Self.runGitOrTool("/usr/bin/git", ["-C", wt.path, "diff", "--quiet", "HEAD", "--", relative])
                                guard tracked.code == 0, clean.code == 0, !headMerged else {
                                    throw CoordinationError("本地注入文件已修改：\(relative)")
                                }
                            }
                            let removed = git(["worktree", "remove", "--force", "--", wt.path])
                            guard removed.code == 0 else { throw CoordinationError(removed.stderr) }
                        } else if registered {
                            let removed = git(["worktree", "remove", "--force", wt.path])
                            guard removed.code == 0 else { throw CoordinationError(removed.stderr) }
                        }
                        try update(run.id) { draft in
                            draft.cards[try draft.index(card.id)].worktree?.state = "cleaned"
                            draft.log("已清理归档 Worktree · " + wt.branch)
                        }
                        trees += 1
                    } catch {
                        kept.append("\(wt.branch) · \(error.localizedDescription)")
                        continue
                    }
                }
                guard branchExists else { continue }
                guard headMerged else { kept.append("\(wt.branch) · 分支仍有未合入的提交"); continue }
                let deleted = git(["branch", "-d", "--", wt.branch])
                if deleted.code == 0 { branches += 1 }
                else { kept.append("\(wt.branch) · \(deleted.stderr.trimmed)") }
            }
        }
        return ["worktrees": trees, "branches": branches, "kept": kept]
    }

    // MARK: - Orchestration vs Handoff & Lean Structured Receipt Protocol

    func setCardHandoffMode(_ runID: String, card cardID: String, mode: String) throws {
        guard ["orchestrate", "handoff"].contains(mode) else {
            throw CoordinationError("派发模式仅支持 orchestrate（编排回传）或 handoff（彻底交接）。")
        }
        try update(runID) { draft in
            let idx = try draft.index(cardID)
            draft.cards[idx].handoffMode = mode
            let label = mode == "handoff" ? "彻底交接（不回流总管上下文）" : "编排回传（落盘 + 瘦身 JSON 摘要）"
            draft.log("\(draft.cards[idx].title) · 切换模式为 \(label)")
        }
    }

    @discardableResult
    func handoffWithWorktreeSetup(_ id: String, card: String, owner: String, done: @escaping (String?) -> Void) throws -> Bool {
        if try ensureWorktreeSetup(id, cardID: card, done: { error in
            if let error { done(error); return }
            do { try self.handoffCard(id, card: card, owner: owner); done(nil) }
            catch { done(error.localizedDescription) }
        }) { return true }
        try handoffCard(id, card: card, owner: owner)
        return false
    }

    func handoffCard(_ runID: String, card cardID: String, owner: String) throws {
        let who = owner.trimmed.isEmpty ? "独立执行人" : owner.trimmed
        guard let run = runs.first(where: { $0.id == runID }),
              let card = run.cards.first(where: { $0.id == cardID }) else {
            throw CoordinationError("找不到目标任务或卡片。")
        }
        guard run.state == "active", ["ready", "dispatched"].contains(card.status) else {
            throw CoordinationError("仅支持对「可开始」或「待回执」的卡片执行彻底交接。")
        }

        // If a Git repo is bound, automatically spin up an isolated worktree (--no-parent style)
        var wt = card.worktree
        if let repo = run.repoPath?.trimmed, !repo.isEmpty, Self.isGitRepository(repo) {
            wt = try prepareWorktree(runID: runID, cardID: cardID)
        }

        let brief = CollabBriefReceipt(
            card: cardID,
            status: "handed_off",
            summary: "已彻底交接给 \(who) 独立执行（--no-parent 模式，过程与产物不回流总管上下文）。",
            branch: wt?.branch,
            patch: wt?.patchPath,
            patchSHA256: wt?.patchSHA256,
            checks: nil,
            risks: nil,
            fullReport: wt?.path
        )
        let summaryText = brief.summary + (wt.map { " 分支：\($0.branch)" } ?? "")
        let evidenceText = wt.map { "独立 worktree：\($0.path)" } ?? "彻底交接（不回流总管上下文）"

        try update(runID) { draft in
            let idx = try draft.index(cardID)
            draft.cards[idx].handoffMode = "handoff"
            draft.cards[idx].briefReceipt = brief
            if let active = draft.cards[idx].activeDispatch {
                try draft.finish(cardID, owner: who, result: summaryText, evidence: evidenceText, dispatch: active.id)
            } else {
                try draft.finish(cardID, owner: who, result: summaryText, evidence: evidenceText, dispatch: nil)
            }
            draft.log("\(draft.cards[idx].title) · 已彻底交接给 \(who)（不回流总管上下文）")
        }
    }

    func buildBriefReceipt(cardID: String, status: String = "done", rawOutput: String, evidence: String,
                           worktree: CollabWorktree?, fullReportRelPath: String?) -> CollabBriefReceipt {
        let lines = rawOutput.components(separatedBy: .newlines)
            .map { $0.trimmed }
            .filter { !$0.isEmpty }

        // Extract concise summary (prefer explicit conclusion section or first non-heading line)
        var summary = ""
        if let idx = lines.firstIndex(where: { $0.contains("简要结论") || $0.contains("审核结论") || $0.contains("结论") }),
           idx + 1 < lines.count {
            summary = lines[idx + 1]
        }
        if summary.isEmpty {
            summary = lines.first(where: { !$0.hasPrefix("#") && !$0.hasPrefix("```") && !$0.hasPrefix("---") }) ?? lines.first ?? evidence
        }
        summary = summary.replacingOccurrences(of: "**", with: "")
        if summary.count > 220 { summary = String(summary.prefix(220)) + "…" }

        // Extract checks line if present
        let checkLine = lines.first(where: {
            let l = $0.lowercased()
            return l.contains("pass") || l.contains("通过") || l.contains("0 错") || l.contains("0 运行时错误")
        }).map { String($0.prefix(120)) }

        // Extract up to 3 risk / unverified items
        let riskLines = lines.filter {
            let l = $0.lowercased()
            return (l.contains("风险") || l.contains("未验证") || l.contains("未核验") || l.contains("p2") || l.contains("注意"))
                && !$0.hasPrefix("#")
        }.prefix(3).map { String($0.prefix(100)) }

        return CollabBriefReceipt(
            card: cardID,
            status: status,
            summary: summary.isEmpty ? "已交付，详见完整报告。" : summary,
            branch: worktree?.branch,
            patch: worktree?.patchPath,
            patchSHA256: worktree?.patchSHA256,
            checks: checkLine,
            risks: riskLines.isEmpty ? nil : Array(riskLines),
            fullReport: fullReportRelPath
        )
    }

    func persistFullReportAndBrief(runID: String, cardID: String, rawOutput: String,
                                   evidence: String, status: String = "done") -> CollabBriefReceipt {
        let run = runs.first(where: { $0.id == runID })
        let wt = run?.cards.first(where: { $0.id == cardID })?.worktree
        var fullRelPath: String? = nil

        if let workspace = try? workspaceFolder(runID) {
            let deliveryDir = workspace.appendingPathComponent("交付", isDirectory: true)
            let safeCard = Self.sanitizeBranchSegment(cardID)
            let fullName = "\(safeCard)-full.md"
            let fullURL = deliveryDir.appendingPathComponent(fullName)
            if !rawOutput.trimmed.isEmpty {
                try? Data(rawOutput.utf8).write(to: fullURL, options: .atomic)
                fullRelPath = "交付/\(fullName)"
            }
            let brief = buildBriefReceipt(cardID: cardID, status: status, rawOutput: rawOutput,
                                          evidence: evidence, worktree: wt, fullReportRelPath: fullRelPath)
            let briefURL = deliveryDir.appendingPathComponent("\(safeCard)-brief.json")
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            if let data = try? enc.encode(brief) {
                try? data.write(to: briefURL, options: .atomic)
            }
            return brief
        }

        return buildBriefReceipt(cardID: cardID, status: status, rawOutput: rawOutput,
                                 evidence: evidence, worktree: wt, fullReportRelPath: nil)
    }

    /// Formats upstream dependencies into a strict, lean JSON digest (<= 10 lines per card)
    /// so coordinator and downstream agents never bloat their context with raw prose dumps.
    /// Cards in `handoff` mode are strictly isolated and never flow back into parent/downstream context.
    func leanDependencyContext(for run: CollabRun, needs: [String]) -> String {
        let deps = run.cards.filter { needs.contains($0.id) && $0.status == "done" }
        guard !deps.isEmpty else { return "（无）" }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var blocks: [String] = []
        for dep in deps {
            if dep.isHandoffOnly {
                blocks.append("""
                {"card": "\(dep.id)", "title": "\(dep.title)", "status": "handed_off", "note": "已彻底交接（独立执行，不回流总管上下文）"}
                """)
                continue
            }
            if let brief = dep.briefReceipt, let data = try? enc.encode(brief),
               let json = String(data: data, encoding: .utf8) {
                blocks.append(json)
            } else {
                let fallback = CollabBriefReceipt(
                    card: dep.id,
                    status: dep.status,
                    summary: String(dep.result.trimmed.prefix(240)),
                    branch: dep.worktree?.branch,
                    patch: dep.worktree?.patchPath,
                    patchSHA256: dep.worktree?.patchSHA256,
                    checks: nil,
                    risks: nil,
                    fullReport: nil
                )
                if let data = try? enc.encode(fallback), let json = String(data: data, encoding: .utf8) {
                    blocks.append(json)
                }
            }
        }
        return blocks.joined(separator: "\n")
    }

    // MARK: - Safe Post-Acceptance Patch Apply to Original Repo (git apply --check + confirmation)

    func checkPatchAppliesToRepo(repoPath: String, patchData: Data) -> (ok: Bool, stat: String, dirtyCount: Int, error: String) {
        let trimmed = repoPath.trimmed
        guard Self.isGitRepository(trimmed) else {
            return (false, "", 0, "所选目录不是有效的 Git 仓库。")
        }
        let tmpFile = FileManager.default.temporaryDirectory.appendingPathComponent("collab-apply-\(UUID().uuidString).patch")
        do {
            try patchData.write(to: tmpFile, options: .atomic)
        } catch {
            return (false, "", 0, "无法写入临时补丁预检文件。")
        }
        defer { try? FileManager.default.removeItem(at: tmpFile) }

        let statusRes = Self.runGitOrTool("/usr/bin/git", ["-C", trimmed, "status", "--porcelain"], timeout: 15)
        let dirtyCount = statusRes.code == 0
            ? statusRes.stdout.components(separatedBy: .newlines).filter { !$0.trimmed.isEmpty }.count
            : 0

        let statRes = Self.runGitOrTool("/usr/bin/git", ["-C", trimmed, "apply", "--stat", tmpFile.path], timeout: 15)
        let checkRes = Self.runGitOrTool("/usr/bin/git", ["-C", trimmed, "apply", "--check", tmpFile.path], timeout: 20)
        if checkRes.code == 0 {
            return (true, statRes.stdout, dirtyCount, "")
        }
        let msg = checkRes.stderr.isEmpty ? checkRes.stdout : checkRes.stderr
        return (false, statRes.stdout, dirtyCount, msg.isEmpty ? "git apply --check 未通过，可能存在代码冲突。" : msg)
    }

    func previewApplyPatchToRepo(_ runID: String) -> Object {
        guard let run = runs.first(where: { $0.id == runID }) else {
            return ["ok": false, "canApply": false, "message": "找不到目标任务。"]
        }
        guard run.state == "done" else {
            return ["ok": false, "canApply": false, "message": "安全红线：仅允许在任务「已验收（done）」后将补丁合入原仓库。"]
        }
        guard let repo = run.repoPath?.trimmed, !repo.isEmpty else {
            return ["ok": false, "canApply": false, "message": "当前任务未绑定原 Git 仓库路径。"]
        }
        guard let bound = run.patchDigest, !bound.isEmpty,
              let patchData = try? boundPatch(bound) else {
            return ["ok": false, "canApply": false, "message": "找不到已审核通过的绑定补丁文件。"]
        }
        let alreadyApplied = (run.appliedPatchDigest == bound)
        let check = checkPatchAppliesToRepo(repoPath: repo, patchData: patchData)
        return [
            "ok": true,
            "runId": run.id,
            "canApply": check.ok && !alreadyApplied,
            "alreadyApplied": alreadyApplied,
            "appliedAt": run.appliedAt ?? "",
            "repoPath": repo,
            "patchLabel": run.patchLabel ?? "交付补丁.patch",
            "patchSHA256": bound,
            "stat": check.stat,
            "rows": Self.reviewDiffRows(patchData).map { row -> Object in
                var entry: Object = ["text": row.text]
                entry["old"] = row.oldLine
                entry["new"] = row.newLine
                return entry
            },
            "dirtyFilesCount": check.dirtyCount,
            "message": alreadyApplied
                ? "该终版补丁已于 \(run.appliedAt ?? "") 合入原仓库，无需重复应用。"
                : (check.ok ? "git apply --check 预检通过，可安全合入原仓库。" : "预检未通过：\(check.error)")
        ]
    }

    @discardableResult
    func applyPatchToRepo(_ runID: String, confirmed: Bool) throws -> Object {
        guard confirmed else {
            throw CoordinationError("必须经过人工二次确认才能将补丁合入原仓库。")
        }
        guard let run = runs.first(where: { $0.id == runID }) else {
            throw CoordinationError("找不到目标任务。")
        }
        guard run.state == "done" else {
            throw CoordinationError("安全红线：任务尚未最终验收，禁止修改原仓库。")
        }
        guard let repo = run.repoPath?.trimmed, !repo.isEmpty, Self.isGitRepository(repo) else {
            throw CoordinationError("目标原仓库无效或未绑定。")
        }
        guard let bound = run.patchDigest, !bound.isEmpty,
              let patchData = try? boundPatch(bound) else {
            throw CoordinationError("无法读取已验收的绑定补丁。")
        }
        guard run.appliedPatchDigest != bound else {
            throw CoordinationError("该补丁已合入过原仓库，已拦截重复应用。")
        }

        let tmpFile = FileManager.default.temporaryDirectory.appendingPathComponent("collab-apply-exec-\(UUID().uuidString).patch")
        try patchData.write(to: tmpFile, options: .atomic)
        defer { try? FileManager.default.removeItem(at: tmpFile) }

        let checkRes = Self.runGitOrTool("/usr/bin/git", ["-C", repo, "apply", "--check", tmpFile.path], timeout: 20)
        guard checkRes.code == 0 else {
            let reason = checkRes.stderr.isEmpty ? checkRes.stdout : checkRes.stderr
            throw CoordinationError("git apply --check 预检失败，已中止合入（原仓库未改动）：\(reason)")
        }

        let applyRes = Self.runGitOrTool("/usr/bin/git", ["-C", repo, "apply", tmpFile.path], timeout: 30)
        guard applyRes.code == 0 else {
            let reason = applyRes.stderr.isEmpty ? applyRes.stdout : applyRes.stderr
            throw CoordinationError("git apply 执行失败：\(reason)")
        }

        let nowISO = ISO8601DateFormatter().string(from: Date())
        try update(runID) { draft in
            draft.appliedPatchDigest = bound
            draft.appliedAt = nowISO
            draft.log("已通过 git apply --check 并安全合入原仓库 · SHA-256 \(bound.prefix(8))…")
        }
        return [
            "ok": true,
            "repoPath": repo,
            "patchSHA256": bound,
            "appliedAt": nowISO
        ]
    }

    // MARK: - Prompt Cache TTL Health & Expiration Reminder

    func cacheHealth(for run: CollabRun, now: Date = Date(), ttlSeconds: Int = 300) -> Object {
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        isoPlain.formatOptions = [.withInternetDateTime]

        func parseDate(_ raw: String?) -> Date? {
            guard let s = raw?.trimmed, !s.isEmpty else { return nil }
            return isoFrac.date(from: s) ?? isoPlain.date(from: s)
        }

        var latestDate = parseDate(run.created) ?? now
        var latestStr = run.created
        var ttlSource = "event_fallback"

        // Prefer real measured dispatch tokenUsage.recordedAt timestamps first
        for card in run.cards {
            for d in card.dispatches ?? [] {
                if let u = d.tokenUsage, u.isMeasured, let dt = parseDate(u.recordedAt), dt >= latestDate {
                    latestDate = dt
                    latestStr = u.recordedAt
                    ttlSource = "usage_timestamp"
                }
            }
        }
        if ttlSource == "event_fallback" {
            for ev in run.events {
                if let d = parseDate(ev.at), d > latestDate {
                    latestDate = d
                    latestStr = ev.at
                }
            }
            for card in run.cards {
                for d in card.dispatches ?? [] {
                    if let dt = parseDate(d.finishedAt), dt > latestDate {
                        latestDate = dt
                        latestStr = d.finishedAt
                    } else if let dt = parseDate(d.startedAt), dt > latestDate {
                        latestDate = dt
                        latestStr = d.startedAt
                    }
                }
            }
        }

        let idleSeconds = max(0, Int(now.timeIntervalSince(latestDate)))
        let remaining = max(0, ttlSeconds - idleSeconds)
        let expired = idleSeconds >= ttlSeconds

        let level: String
        let advice: String
        if ["done", "cancelled"].contains(run.state) {
            level = "idle"
            advice = "任务已结束。"
        } else if expired {
            let mins = max(1, idleSeconds / 60)
            level = "expired"
            advice = "按 \(ttlSeconds / 60) 分钟窗口估算，可能已过期（距参考时间 \(mins) 分钟）。"
        } else if remaining <= 60 {
            level = "expiring"
            advice = "按 \(ttlSeconds / 60) 分钟窗口估算，约剩 \(remaining) 秒。"
        } else {
            level = "fresh"
            advice = "按 \(ttlSeconds / 60) 分钟窗口估算，约剩 \(remaining / 60) 分 \(remaining % 60) 秒。"
        }

        return [
            "lastActiveAt": latestStr,
            "ttlSource": ttlSource,
            "idleSeconds": idleSeconds,
            "ttlSeconds": ttlSeconds,
            "remainingSeconds": remaining,
            "expired": expired,
            "level": level,
            "advice": advice
        ]
    }

    // MARK: - Recover usage from logs named for an individual dispatch

    @discardableResult
    func syncRealTokenUsage(for runID: String) throws -> Int {
        guard let run = runs.first(where: { $0.id == runID }) else {
            throw CoordinationError("找不到目标任务。")
        }
        let directory = try workspaceDirectory(runID)
        var recovered: [(card: Int, dispatch: Int, usage: CollabTokenUsage)] = []
        for (cardIndex, card) in run.cards.enumerated() {
            for (dispatchIndex, attempt) in (card.dispatches ?? []).enumerated() {
                guard attempt.status != "active", attempt.tokenUsage?.isMeasured != true,
                      var usage = folderDispatchUsage(in: directory, attempt: attempt) else { continue }
                usage.recordedAt = attempt.finishedAt.isEmpty ? attempt.startedAt : attempt.finishedAt
                recovered.append((cardIndex, dispatchIndex, usage))
            }
        }
        if !recovered.isEmpty {
            try update(runID) { draft in
                for item in recovered {
                    draft.cards[item.card].dispatches?[item.dispatch].tokenUsage = item.usage
                }
                draft.log("已从本机派发日志补录 \(recovered.count) 次实测 Token")
            }
        }
        return recovered.count
    }
}

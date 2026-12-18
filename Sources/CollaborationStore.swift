import Cocoa
import CryptoKit

struct DeepSeekDispatchResult: Decodable {
    let result: String
    let delivery: String
}

struct MiniMaxFolderOrder: Decodable {
    let runId, taskId, dispatchId, coordinator, worker, mode: String
    let inputs: [String]
    let patch: String?
    let patchSHA256: String?
}

struct CustomAgentDispatchConfig {
    let id: String
    let name: String
    let chatEndpoint: URL
    let model: String
    let authType: String
    let headerName: String
    let extraHeaders: [(String, String)]
    let secret: String?
}

final class CollaborationStore {
    let guide: CollaborationGuide?
    let file: URL
    let deepSeekSession: URLSession
    var runs: [CollabRun]
    var processor: Process?
    var coordinatorProcesses=[String:Process]()
    var coordinatorErrors=[String:String]()
    static let coordinatorChannel="antigravity-folder"
    static let miniMaxChannel="minimax-folder"
    static let miniMaxTimeout=300
    var deepSeekRequests=[String:URLSessionDataTask]()
    private var loadError = false
    private var lastFileStamp: (Date, Int)?
    var lastAutopilotTick = [String: Date]()
    var worktreeSetups = Set<String>()
    var reviewChecks = Set<String>()
    var screenshotChecks = Set<String>()
    private(set) var preferences = CollabPreferences()
    private var preferencesFile: URL {
        file.deletingLastPathComponent().appendingPathComponent("collab-preferences.json")
    }

    struct CollabExecutor {
        let id: String
        let name: String
        let kind: String // "cli" | "api" | "manual"
        let ready: Bool
        let canAutoRun: Bool
        let cliPath: String?
        let apiConfig: CustomAgentDispatchConfig?
        let strengths: [String]
        let statusText: String
    }

    static func resolveCLI(_ names: [String], extraPaths: [String] = []) -> String? {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        for p in extraPaths where fm.isExecutableFile(atPath: p) { return p }
        let searchDirs = [
            home + "/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            home + "/.npm-global/bin",
            home + "/.bun/bin",
            "/usr/bin"
        ] + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        for name in names {
            for dir in searchDirs {
                let full = (dir as NSString).appendingPathComponent(name)
                if fm.isExecutableFile(atPath: full) { return full }
            }
        }
        return nil
    }

    func savePreferences(_ next: CollabPreferences) throws {
        let data = try JSONEncoder().encode(next)
        try data.write(to: preferencesFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: preferencesFile.path)
        preferences = next
    }

    private func currentFileStamp() -> (Date, Int)? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
              let date = attrs[.modificationDate] as? Date,
              let size = (attrs[.size] as? NSNumber)?.intValue else { return nil }
        return (date, size)
    }

    @discardableResult
    func reloadIfChangedOnDisk() -> Bool {
        guard processor == nil, deepSeekRequests.isEmpty else { return false }
        guard let stamp = currentFileStamp() else { return false }
        if let last = lastFileStamp, last.0 == stamp.0, last.1 == stamp.1 { return false }
        guard let content = try? Data(contentsOf: file),
              let records = try? JSONDecoder().decode([CollabRun].self, from: content) else { return false }
        runs = records
        loadError = false
        lastFileStamp = stamp
        return true
    }

    init(directory: URL, guide path: URL, deepSeekSession: URLSession = .shared) {
        self.guide = try? CollaborationGuide.read(path)
        self.deepSeekSession=deepSeekSession
        file = directory.appendingPathComponent("collaboration.json")
        if FileManager.default.fileExists(atPath:file.path) {
            if let content = try? Data(contentsOf:file),
               let records = try? JSONDecoder().decode([CollabRun].self, from:content) {
                runs = records
            } else { runs=[]; loadError=true }
        } else { runs=[] }
        var recovered=false
        for i in runs.indices {
            for j in runs[i].cards.indices where runs[i].cards[j].status=="running" {
                if let attempt=runs[i].cards[j].activeDispatch {
                    try? runs[i].cards[j].editDispatch(attempt.id){$0.settle("interrupted",note:"应用重启前审核未回执。")}
                }
                runs[i].cards[j].status = "ready"
                runs[i].cards[j].note = "上次执行中断，请重新开始。"
                recovered=true
            }
            for j in runs[i].cards.indices where runs[i].cards[j].activeDispatch?.channel=="deepseek" || (runs[i].cards[j].activeDispatch?.channel.hasPrefix("api:") == true) || (runs[i].cards[j].activeDispatch?.channel.hasPrefix("cli:") == true) {
                if let attempt=runs[i].cards[j].activeDispatch {
                    try? runs[i].cards[j].editDispatch(attempt.id){$0.settle("interrupted",note:"应用重启前未收到执行回执。")}
                    runs[i].cards[j].status="ready"
                runs[i].cards[j].note="上次派发未收到回执，已有交付仍可查看。"
                    recovered=true
                }
            }
        }
        if recovered { try? save(runs) }
        if let prefBytes = try? Data(contentsOf: preferencesFile),
           let decoded = try? JSONDecoder().decode(CollabPreferences.self, from: prefBytes) {
            preferences = decoded
        }
        lastFileStamp = currentFileStamp()
    }
    var payload: Object {
        let rules=guide.flatMap {try? objectOf($0)} ?? [:]
        let prefs=(try? objectOf(preferences)) ?? ["coordinatorId":"auto","reviewerId":"auto","defaultAutopilot":true]
        return ["rules":rules,"preferences":prefs,"runs":runs.compactMap{run -> Object? in
                    guard var record=try? objectOf(run) else {return nil}
                    record["workspace"]=workspaceRoot.appendingPathComponent(run.id,isDirectory:true).path
                    record["cacheHealth"]=cacheHealth(for: run)
                    record["tokenUsage"]=run.aggregatedTokenUsage()
                    record["repoHooks"] = try? objectOf(worktreeHooks(for: run))
                    record["isFrontend"] = isFrontendRun(run)
                    record["verifyRunning"] = reviewChecks.contains(run.id)
                    record["screenshotRunning"] = screenshotChecks.contains(run.id)
                    if var cards = record["cards"] as? [Object] {
                        for (index, card) in run.cards.enumerated() {
                            let dispatches = card.dispatches ?? []
                            cards[index]["tokenUsage"] = CollabTokenUsage.summary(dispatches)
                            if var entries = cards[index]["dispatches"] as? [Object] {
                                for (position, dispatch) in dispatches.enumerated() {
                                    let usage = dispatch.tokenUsage
                                    entries[position]["tokenUsage"] = usage?.isMeasured == true ? usage?.display : nil
                                }
                                cards[index]["dispatches"] = entries
                            }
                        }
                        record["cards"] = cards
                    }
                    if run.cards.contains(where:{$0.kind=="codex"}) {
                        record["preflight"]=preflightReview(run)
                    }
                    return record
                },
                "reviewRunning":processor != nil,"loadError":loadError]
    }
    private var workspaceRoot: URL {
        file.deletingLastPathComponent().appendingPathComponent("任务文件夹",isDirectory:true)
    }
    func ensureDirectory(_ url: URL) throws {
        let fm=FileManager.default
        if !fm.fileExists(atPath:url.path) {
            do {
                try fm.createDirectory(at:url,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            } catch where fm.fileExists(atPath:url.path) {
                // An independent window may have created the same folder.
            }
        }
        let info=try url.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
        guard info.isDirectory==true,info.isSymbolicLink != true else {
            throw CoordinationError("任务文件夹须为本机目录，不能使用符号链接。")
        }
    }
    func workspaceDirectory(_ id: String) throws -> URL {
        guard UUID(uuidString:id) != nil else {throw CoordinationError("无效的任务编号。")}
        try ensureDirectory(workspaceRoot)
        let location=workspaceRoot.appendingPathComponent(id,isDirectory:true)
        try ensureDirectory(location)
        for section in ["资料","工作","交付"] {
            try ensureDirectory(location.appendingPathComponent(section,isDirectory:true))
        }
        return location
    }
    private func publishWorkspaceRecord(_ run: CollabRun, at location: URL) throws {
        let records=location.appendingPathComponent("任务记录",isDirectory:true)
        try ensureDirectory(records)
        let encoder=JSONEncoder()
        encoder.outputFormatting=[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
        let data=try encoder.encode(run)
        try publishCopy(data,to:records.appendingPathComponent(digest(data)+".json"),limit:8_000_000)
    }
    func workspaceFolder(_ id: String) throws -> URL {
        guard runs.contains(where:{$0.id==id}) else {throw CoordinationError("找不到这项任务。")}
        return try workspaceDirectory(id)
    }
    func openWorkspace(_ id: String) throws -> URL {
        guard let run=runs.first(where:{$0.id==id}) else {throw CoordinationError("找不到这项任务。")}
        let location=try workspaceDirectory(id)
        try syncWorkspaceDeliveries(run)
        try publishWorkspaceRecord(run,at:location)
        return location
    }
    static let knowledgeFileName = "知识库规范与参考.md"

    func attachKnowledgeReference(_ id: String, markdown: String, refs: [String], skillCount: Int, rootPath: String) throws {
        guard runs.contains(where: { $0.id == id }) else { throw CoordinationError("找不到这项任务。") }
        let directory = try workspaceDirectory(id)
        let target = directory.appendingPathComponent("资料").appendingPathComponent(Self.knowledgeFileName)
        if !markdown.trimmed.isEmpty {
            try Data(markdown.utf8).write(to: target, options: .atomic)
        }
        try update(id) { run in
            run.knowledgeRefs = refs
            run.knowledgeSkillCount = skillCount
            run.knowledgeRoot = rootPath
            if refs.isEmpty {
                run.log("知识库检索完成 · 未命中与当前任务相关的笔记")
            } else {
                run.log("已自动挂载知识库 · 命中 \(refs.count) 篇（含 \(skillCount) 篇 Skill/规范）")
            }
        }
    }

    func openKnowledgeReference(_ id: String) throws -> URL {
        let target = try workspaceDirectory(id).appendingPathComponent("资料").appendingPathComponent(Self.knowledgeFileName)
        guard FileManager.default.fileExists(atPath: target.path) else {
            throw CoordinationError("当前任务尚未生成知识库参考文件，请点击「刷新知识库摘录」。")
        }
        return target
    }

    func knowledgeReferenceText(for id: String, maxChars: Int = 6000) -> String {
        guard let run = runs.first(where: { $0.id == id }), run.useKnowledgeBase != false,
              let dir = try? workspaceDirectory(id) else { return "" }
        let target = dir.appendingPathComponent("资料").appendingPathComponent(Self.knowledgeFileName)
        guard let data = try? Data(contentsOf: target), let text = String(data: data, encoding: .utf8), !text.trimmed.isEmpty else {
            return ""
        }
        return text.count > maxChars ? String(text.prefix(maxChars)) + "\n…（完整内容见 资料/\(Self.knowledgeFileName)）" : text
    }

    func prepareHandoff(_ id:String, card:String, dispatch:String) throws {
        guard let run=runs.first(where:{$0.id==id}),
              let attempt=run.cards.first(where:{$0.id==card})?.activeDispatch,
              attempt.id==dispatch,attempt.channel=="handoff" else {throw CoordinationError("请重新打开当前派发。")}
        _ = try openWorkspace(id)
    }

    func syncWorkspaceDeliveries(_ run:CollabRun) throws {
        for card in run.cards {
            guard let attempt=card.dispatches?.last,attempt.status=="delivered" || attempt.status=="active" else {continue}
            for item in attempt.artifacts {
                try publishWorkspaceArtifact(verifiedArtifact(item),item:item,run:run.id,card:card.id,dispatch:attempt.id)
            }
        }
        if let hash=run.patchDigest,let label=run.patchLabel,label != "派发交付集合" {
            try publishWorkspacePatch(boundPatch(hash),run:run.id,hash:hash)
        }
    }
    private func save(_ draft: [CollabRun]) throws {
        guard !loadError else {throw CoordinationError("任务记录读不出，已保留原文件。")}
        let bytes=try JSONEncoder().encode(draft)
        guard bytes.count<8_000_000 else {throw CoordinationError("协同记录已达到本机保存上限。")}
        try bytes.write(to:file, options:.atomic)
        try? FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
        runs=draft
        lastFileStamp = currentFileStamp()
    }
    func update(_ id:String, _ body:(inout CollabRun)throws->Void) throws {
        guard let index=runs.firstIndex(where:{$0.id==id}) else {throw CoordinationError("找不到这项任务。")}
        let reviewWasReady = runs[index].cards.contains { $0.kind == "codex" && $0.status == "ready" }
        var changed=runs
        try body(&changed[index])
        if !reviewWasReady,
           let reviewIndex = changed[index].cards.firstIndex(where: { $0.kind == "codex" && $0.status == "ready" }) {
            do {
                try bindDeliveredWorktreePatches(to: &changed[index])
            } catch {
                let message = "无法自动绑定 Worktree 审核补丁：\(error.localizedDescription)"
                changed[index].cards[reviewIndex].note = message
                changed[index].log(message)
            }
        }
        try save(changed)
    }

    func recordReturnedUsage(_ usage: CollabTokenUsage?, runID: String, cardID: String, dispatchID: String) throws {
        guard let usage, let run = runs.first(where: { $0.id == runID }),
              let cardIndex = try? run.index(cardID),
              let attempts = run.cards[cardIndex].dispatches,
              let attemptIndex = attempts.firstIndex(where: { $0.id == dispatchID }),
              attempts[attemptIndex].tokenUsage?.isMeasured != true else { return }
        try update(runID) { $0.cards[cardIndex].dispatches?[attemptIndex].tokenUsage = usage }
    }

    @discardableResult
    func planTask(_ request: Object, id: String? = nil) throws -> String {
        guard let guide else { throw CoordinationError("协同说明书暂不可用。") }
        if let id, runs.contains(where: { $0.id == id }) { return id }
        var run = try guide.plan(TaskRequest(request))
        if let id { run.id = id }
        if let repo = run.repoPath {
            let absolute = (repo as NSString).expandingTildeInPath
            guard let root = Self.repositoryRoot(absolute) else { throw CoordinationError("请选择有效的 Git 仓库路径。") }
            run.repoPath = root
        }
        _ = try workspaceDirectory(run.id)
        try save([run] + runs)
        return run.id
    }

    @discardableResult
    func consumeCLITasks(_ prepare: (String, Object) throws -> Void) -> Bool {
        let base = file.deletingLastPathComponent().appendingPathComponent("cli", isDirectory: true)
        let inbox = base.appendingPathComponent("inbox", isDirectory: true)
        let receipts = base.appendingPathComponent("receipts", isDirectory: true)
        guard FileManager.default.fileExists(atPath: inbox.path),
              (try? ensureDirectory(base)) != nil, (try? ensureDirectory(inbox)) != nil,
              (try? ensureDirectory(receipts)) != nil,
              let entries = try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil) else { return false }
        var changed = false
        let requests = entries.filter { $0.pathExtension == "json" }
        for entry in requests.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).prefix(25) {
            let id = entry.deletingPathExtension().lastPathComponent
            guard entry.pathExtension == "json", UUID(uuidString: id)?.uuidString == id else { continue }
            let receipt = receipts.appendingPathComponent(entry.lastPathComponent)
            do {
                if !FileManager.default.fileExists(atPath: receipt.path) {
                    var answer: Object = ["id": id]
                    do {
                        let bytes = try attachmentData(entry, limit: 32_000)
                        guard var request = try JSONSerialization.jsonObject(with: bytes) as? Object,
                              request["op"] as? String == "plan", request["id"] as? String == id else {
                            throw CoordinationError("无法识别 CLI 任务单。")
                        }
                        request["source"] = "custom"
                        request["origin"] = "console-cli"
                        request["autopilot"] = false
                        request["handoffMode"] = "orchestrate"
                        _ = try planTask(request, id: id)
                        try prepare(id, request)
                        answer["ok"] = true
                        changed = true
                    } catch {
                        answer["ok"] = false
                        answer["message"] = error.localizedDescription
                    }
                    try publishCopy(JSONSerialization.data(withJSONObject: answer, options: [.sortedKeys]), to: receipt)
                }
                try FileManager.default.removeItem(at: entry)
            } catch {
                // A receipt that could not be published leaves the request available for the next tick.
            }
        }
        return changed
    }

    func operate(_ request:Object) throws {
        let action=request["op"] as? String ?? "", id=request["id"] as? String ?? ""
        let card=request["card"] as? String ?? ""
        func input(_ key:String)->String {(request[key] as? String ?? "").trimmed}
        if action=="plan" {
            try planTask(request)
            return
        }
        try update(id) {run in
            if run.cards.contains(where:{$0.status=="running"}) {
                throw CoordinationError("请等待 Codex 审核结束。")
            }
            switch action {
            case "confirm":try run.confirm("manual")
            case "dispatch":
                guard input("owner").count<=100 else {throw CoordinationError("执行人名称过长。")}
                try syncWorkspaceDeliveries(run)
                _ = try run.dispatch(card,worker:input("owner"),channel:"handoff")
            case "finish":
                let item=run.cards[try run.index(card)]
                guard !["codex","snapshot"].contains(item.kind) else {throw CoordinationError("此项需要通过对应的审核或核对入口完成。")}
                if let active=item.activeDispatch,active.channel != "handoff" {
                    throw CoordinationError("此派发需要等待对应执行方的回执。")
                }
                if item.review && input("verdict") != "pass" { throw CoordinationError("审查未通过时，请用退回操作记录问题。") }
                guard input("owner").count<=100,input("result").count<=8000,input("evidence").count<=2000
                else {throw CoordinationError("交付内容过长。")}
                let attempt=input("dispatch")
                if let active=item.activeDispatch { try validateArtifacts(active.artifacts) }
                if Self.looksLikeCode(input("result")) {run.requireCodeReview()}
                let brief=self.persistFullReportAndBrief(runID:id,cardID:card,rawOutput:input("result"),evidence:input("evidence"),status:"done")
                run.cards[try run.index(card)].briefReceipt=brief
                try run.finish(card,owner:item.activeDispatch?.worker ?? input("owner"),result:input("result"),
                               evidence:input("evidence"),dispatch:attempt.isEmpty ? nil:attempt)
            case "receipt":
                let item=run.cards[try run.index(card)]
                let payload=input("receipt")
                guard item.canDispatch,let active=item.activeDispatch,payload.utf8.count<=65_536,
                      let data=payload.data(using:.utf8),
                      active.channel=="handoff",let receipt=(try? JSONSerialization.jsonObject(with:data)) as? Object,
                      receipt["runId"] as? String==id, receipt["taskId"] as? String==card,
                      receipt["dispatchId"] as? String==active.id, input("dispatch")==active.id,
                      let status=receipt["outcome"] as? String,
                      let result=receipt["result"] as? String,result.count<=8000,
                      let evidence=receipt["evidence"] as? String,evidence.count<=2000 else {
                    throw CoordinationError("回执格式不符，或任务及派发编号已变更。")
                }
                let usage = Self.parseOpenAIUsage(receipt, model: active.worker, source: "receipt_usage")
                if let usage {
                    let index = try run.index(card)
                    try run.cards[index].editDispatch(active.id) { $0.tokenUsage = usage }
                }
                switch status {
                case "succeeded":
                    try validateArtifacts(active.artifacts)
                    if Self.looksLikeCode(result) {run.requireCodeReview()}
                    let brief=self.persistFullReportAndBrief(runID:id,cardID:card,rawOutput:result,evidence:evidence,status:"done")
                    run.cards[try run.index(card)].briefReceipt=brief
                    try run.finish(card,owner:active.worker,result:result,evidence:evidence,dispatch:active.id)
                case "failed":
                    try run.failDispatch(card,attempt:active.id,reason:result)
                case "needs_input":
                    try run.askDecision(card,attempt:active.id,question:result)
                default:throw CoordinationError("回执 outcome 应为 succeeded、failed 或 needs_input。")
                }
            case "endDispatch":
                guard input("evidence").count<=2000 else {throw CoordinationError("结束依据过长。")}
                try run.failDispatch(card,attempt:input("dispatch"),reason:input("evidence"))
            case "decision":
                guard input("evidence").count<=2000 else {throw CoordinationError("答复内容过长。")}
                try run.respond(card,attempt:input("dispatch"),answer:input("evidence"))
            case "return":
                guard input("evidence").count<=2000 else {throw CoordinationError("退回理由过长。")}
                try run.returnWork(card,reason:input("evidence"))
                if run.cards.contains(where:{$0.kind=="codex" && $0.status != "done"}) {
                    run.patchDigest=nil;run.patchLabel=nil;run.reviewArtifactBinding=nil
                }
            case "accept":
                guard input("evidence").count<=2000 else {throw CoordinationError("验收依据过长。")}
                try syncWorkspaceDeliveries(run)
                for item in run.cards {
                    if let delivery=item.dispatches?.last,delivery.status=="delivered" {
                        try validateArtifacts(delivery.artifacts)
                    }
                }
                let review=run.cards.first(where:{$0.kind=="codex"})
                let inputs=try reviewInputs(run)
                if !inputs.code.isEmpty && review==nil {throw CoordinationError("检测到代码交付，必须先通过 Codex 审核。")}
                if let review {
                    guard let bound=run.patchDigest,review.fingerprint==bound,(try? boundPatch(bound)) != nil else {
                        throw CoordinationError("已审核的差异无法核对，请退回交付并重新登记。")
                    }
                    guard run.reviewArtifactBinding==inputs.binding ||
                        (run.reviewArtifactBinding==nil && inputs.code.isEmpty) else {
                        throw CoordinationError("待验收的交付集合与 Codex 审核时不一致。")
                    }
                }
                try run.accept(input("evidence"))
            case "cancel":try run.stop()
            default:throw CoordinationError("无效的协同操作。")
            }
        }
        let active=Set(runs.flatMap(\.cards).compactMap{$0.activeDispatch?.id})
        for key in Array(deepSeekRequests.keys) where !active.contains(key) {
            deepSeekRequests.removeValue(forKey:key)?.cancel()
        }
        for key in Array(coordinatorProcesses.keys) where !active.contains(key) {
            if let process=coordinatorProcesses.removeValue(forKey:key),process.isRunning {process.terminate()}
        }
    }

    func snapshot(_ id:String, card:String, source:Object) throws {
        guard source["available"] as? Bool==true,source["fresh"] as? String=="live",
              let taken=source["at"] as? String else {throw CoordinationError("需要一份有效的新快照。")}
        try update(id) { run in
            let i=try run.index(card)
            guard run.cards[i].kind=="snapshot" else {throw CoordinationError("此项需要单独提交证据。")}
            let resources=dict(source["resources"])
            let result:String
            switch card {
            case "host":
                let memory=dict(resources["memory"]),disk=dict(resources["disk"])
                guard let m=memory["percent"] as? NSNumber,let d=disk["percent"] as? NSNumber else {throw CoordinationError("快照缺少主机资源数据。")}
                result="采样时根磁盘使用率 \(d)%，内存使用率 \(m)%。"
            case "services":
                let units=rows(source["services"]),failed=rows(source["failed"]),containers=rows(source["containers"])
                guard !units.isEmpty else {throw CoordinationError("快照缺少系统单元列表。")}
                let active=units.filter{$0["ActiveState"] as? String=="active"}.count
                let running=containers.filter{$0["State"] as? String=="running"}.count
                result="系统单元 \(units.count) 项，active \(active) 项（包含等待触发的定时器），全局失败 \(failed.count) 项。容器运行 \(running)/\(containers.count)。"
            case "backups":
                let backups=rows(source["backups"])
                guard !backups.isEmpty else {throw CoordinationError("快照缺少备份清单。")}
                result=backups.map { item in
                    let id=item["id"] as? String ?? "备份组",verify=dict(item["verification"])
                    let checked=verify["file"] as? String,next=rows(item["files"]).first?["name"] as? String
                    let matching=checked != nil && checked == next
                    let report=matching ? (verify["ok"] as? Bool==true ? "最新文件归档检查通过":"最新文件归档检查待核实"):"最新文件未有匹配的校验记录"
                    return id+" · "+report
                }.joined(separator:"\n")+"\n云端副本与恢复演练需要分别核验。"
            default:throw CoordinationError("未知的快照核对项。")
            }
            try run.finish(card, owner:"本机快照核对", result:result, evidence:"快照采集时间 "+taken)
            run.snapshotAt=taken
        }
    }


    func digest(_ bytes:Data)->String {
        SHA256.hash(data:bytes).map{String(format:"%02x",$0)}.joined()
    }
    func artifact(_ hash:String)->URL {
        file.deletingLastPathComponent().appendingPathComponent("review-"+hash+".patch")
    }

    private var attachments: URL {
        file.deletingLastPathComponent().appendingPathComponent("dispatch-artifacts",isDirectory:true)
    }
    func attachmentData(_ path: URL,limit: Int=5_000_000) throws -> Data {
        let info=try path.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard info.isRegularFile==true,info.isSymbolicLink != true,
              let size=info.fileSize,size<=limit else {
            throw CoordinationError("请选择大小符合要求的普通文件。")
        }
        let data=try Data(contentsOf:path)
        guard data.count<=limit else {throw CoordinationError("文件超过大小上限。")}
        return data
    }
    func verifiedArtifact(_ item:CollabArtifact) throws -> Data {
        guard item.digest.range(of:"^[a-f0-9]{64}$",options:.regularExpression) != nil,
              let data=try? attachmentData(attachments.appendingPathComponent(item.digest)),
              data.count==item.size,digest(data)==item.digest else {
            throw CoordinationError("证据文件「"+item.name+"」无法核验。")
        }
        try Self.validateTextAttachment(data,item:item)
        return data
    }
    static func validateTextAttachment(_ data:Data, item:CollabArtifact) throws {
        if item.declaresText && (data.contains(0) || String(data:data,encoding:.utf8)==nil) {
            throw CoordinationError("文本证据「"+item.name+"」须保存为 UTF-8。")
        }
    }
    func validateArtifacts(_ files:[CollabArtifact]) throws {
        for item in files { _ = try verifiedArtifact(item) }
    }
    static func looksLikeCode(_ source:String) -> Bool {
        let pattern=#"(?im)^\s*(?:diff --git |@@ -\d|--- a/|\x60{3}(?:diff|patch|swift|html|css|javascript|typescript|js|text|python|py|go|rust|sh|bash)\b|<!doctype\s+html|<(?:html|script|style)\b|#![ \t]*/|#include\s*[<"]|(?:func|function|def|class|struct|fn|export\s+(?:const|function))\s+[A-Za-z_]\w*)"#
        return source.range(of:pattern,options:.regularExpression) != nil
    }
    static let imageExtensions: Set<String> = ["png","jpg","jpeg","webp"]
    static func isImageExtension(_ name: String) -> Bool {
        imageExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    func storeArtifact(_ bytes:Data, name:String) throws -> CollabArtifact {
        try ensureDirectory(attachments)
        let hash=digest(bytes), path=attachments.appendingPathComponent(hash)
        try publishCopy(bytes,to:path)
        return CollabArtifact(name:name,digest:hash,size:bytes.count)
    }
    func publishCopy(_ data:Data,to destination:URL,limit:Int=5_000_000) throws {
        if !FileManager.default.fileExists(atPath:destination.path) {
            try data.write(to:destination,options:.withoutOverwriting)
            return
        }
        guard try attachmentData(destination,limit:limit)==data else {
            throw CoordinationError("文件「"+destination.lastPathComponent+"」与登记版本不一致，请将改过的副本移到「工作」，再重试。")
        }
    }
    func publishWorkspaceArtifact(_ data:Data,item:CollabArtifact,run:String,card:String,dispatch:String) throws {
        guard card.range(of:"^[a-zA-Z0-9_-]+$",options:.regularExpression) != nil,
              UUID(uuidString:dispatch) != nil,
              item.digest.range(of:"^[a-f0-9]{64}$",options:.regularExpression) != nil,
              !item.name.isEmpty,item.name != ".",item.name != "..",!item.name.contains("/") else {
            throw CoordinationError("交付文件路径无效。")
        }
        var location=try workspaceDirectory(run).appendingPathComponent("交付",isDirectory:true)
        for component in [card,dispatch,item.digest] {
            location=location.appendingPathComponent(component,isDirectory:true)
            try ensureDirectory(location)
        }
        try publishCopy(data,to:location.appendingPathComponent(item.name))
    }
    func publishWorkspacePatch(_ data:Data,run:String,hash:String) throws {
        let folder=try workspaceDirectory(run).appendingPathComponent("交付/审核差异",isDirectory:true)
        try ensureDirectory(folder)
        try publishCopy(data,to:folder.appendingPathComponent(hash+".patch"))
    }
    func exportEvidence(_ id:String, card:String, dispatch:String, index:Int) throws -> (CollabArtifact,Data) {
        guard let run=runs.first(where:{$0.id==id}),
              let attempt=run.cards.first(where:{$0.id==card})?.dispatches?.first(where:{$0.id==dispatch}),
              attempt.artifacts.indices.contains(index) else {throw CoordinationError("未找到这份派发证据。")}
        let item=attempt.artifacts[index]
        return (item,try verifiedArtifact(item))
    }
    func attachEvidence(_ id:String, card:String, dispatch:String, paths:[URL]) throws {
        guard !paths.isEmpty,paths.count<=10 else {throw CoordinationError("一次最多登记 10 份证据。")}
        guard let run=runs.first(where:{$0.id==id}),run.state=="active",
              let item=run.cards.first(where:{$0.id==card}),item.status=="dispatched",
              item.activeDispatch?.id==dispatch else {throw CoordinationError("证据需要绑定到当前派发。")}
        let content=try paths.map { path -> (Data,CollabArtifact) in
            let bytes=try attachmentData(path)
            let item=CollabArtifact(name:path.lastPathComponent,digest:digest(bytes),size:bytes.count)
            try Self.validateTextAttachment(bytes,item:item)
            return (bytes,item)
        }
        var merged=item.activeDispatch?.artifacts ?? []
        for (_,record) in content where !merged.contains(record) { merged.append(record) }
        guard merged.count<=10 else {throw CoordinationError("每次派发最多登记 10 份证据。")}
        for (bytes,record) in content {
            _ = try storeArtifact(bytes,name:record.name)
            try publishWorkspaceArtifact(bytes,item:record,run:id,card:card,dispatch:dispatch)
        }
        try update(id){ run in
            let j=try run.index(card)
            try run.cards[j].editDispatch(dispatch){$0.artifacts=merged}
            run.log(run.cards[j].title+" · 已登记派发证据")
            if content.contains(where:{ bytes,record in
                record.containsCode || (String(data:bytes,encoding:.utf8).map{item.kind=="work" || Self.looksLikeCode($0)} ?? false)
            }) {run.requireCodeReview()}
        }
    }

    static func codexEnvironment(_ environment:[String:String]) -> [String:String] {
        let names:Set<String>=["HOME","PATH","TMPDIR","LANG","LC_ALL","LC_CTYPE","USER","LOGNAME","SHELL","CODEX_HOME"]
        return environment.filter{names.contains($0.key)}
    }
    static func validateOutgoing(_ text:String, credential:String?=nil) throws {
        try validateOutgoing(text,credentials:credential.map{[$0]} ?? [])
    }
    static func validateOutgoing(_ text:String, credentials:[String]) throws {
        let patterns=[
            #"(?i)-----BEGIN [A-Z ]*PRIVATE KEY-----"#,
            #"(?:sk-|gh[pousr]_|github_pat_)[A-Za-z0-9_-]{23,}"#,
            #"(?i)Bearer[ \t]+[A-Za-z0-9._~-]{24,}"#
        ]
        let includesCredential=credentials.contains{!$0.isEmpty && text.contains($0)}
        if includesCredential || patterns.contains(where:{text.range(of:$0,options:.regularExpression) != nil}) {
            throw CoordinationError("派发材料或差异中发现疑似凭据。移除后再提交。")
        }
    }


    func stop() {
        if processor?.isRunning==true {processor?.terminate()}
        for request in deepSeekRequests.values { request.cancel() }
        for process in coordinatorProcesses.values where process.isRunning { process.terminate() }
    }
}

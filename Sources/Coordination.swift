import Foundation

// A single, versioned handbook drives both the plan and its explanation in the window.
struct CollaborationGuide: Codable {
    struct Tier: Codable {
        let name, badge, detail, sample: String
        let review, split, security: Bool
    }
    struct Signal: Codable { let name: String; let match: [String] }
    struct Area: Codable { let name: String; let match: [String]; let brief: String }
    struct Phase: Codable { let name, time, rule: String }
    let title, version, principle, forbidden: String
    let simple, limits: [String]
    let levels: [Tier]
    let steps: [Phase]
    let signals: [Signal]
    let areas: [Area]
    let quotaFloor, maxRepairs: Int
    static func read(_ url: URL) throws -> Self {
        let g = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        guard g.levels.count == 3, g.steps.count == 6, !g.signals.isEmpty, g.levels[2].security,
              g.levels[1].review, g.levels[2].review, (0...100).contains(g.quotaFloor),
              (0...5).contains(g.maxRepairs) else { throw CoordinationError("协同说明书不完整，已暂停派单。") }
        return g
    }
    func plan(_ request: TaskRequest) throws -> CollabRun {
        let text = request.goal + " " + request.acceptance + " " + request.scope
        guard !request.goal.trimmed.isEmpty, request.goal.count <= 3000, request.acceptance.count <= 2000,
              request.scope.count <= 1500 else { throw CoordinationError("请检查目标、验收条件和工作范围。") }
        let lower = text.lowercased()
        func matched(_ terms: [String]) -> String? { terms.first { lower.contains($0.lowercased()) } }
        var reasons = signals.compactMap { signal in matched(signal.match).map { signal.name + " · " + $0 } }
        let affected = areas.filter { matched($0.match) != nil }
        let multi = affected.filter { $0.name != "文档" }.count >= 2
        if multi { reasons.append("涉及" + affected.map(\.name).joined(separator: "、")) }
        if request.sensitive { reasons.append("已标注高风险操作") }
        if request.source == "full" { reasons.append("同时核对主机、服务、容器和备份") }
        if request.research { reasons.append("有待查证的问题") }
        let simpleMatch = matched(simple)
        let minimum = !reasons.isEmpty ? 2 : (simpleMatch != nil && request.source != "services" && request.source != "backups" && text.count < 140 && !["实现","开发","新增","修复","重构","新功能","添加功能","批量","同时","并且"].contains(where:lower.contains) ? 0 : 1)
        if minimum == 0 { reasons.append("单一可直接核对的结果 · " + (simpleMatch ?? "只读")) }
        if minimum == 1 { reasons.append("单项功能或分析，需要独立复核") }
        let rank: Int
        if let fixed = request.fixedLevel, (0...2).contains(fixed) {
            rank = fixed
            reasons.append("用户指定定档 · " + levels[fixed].name)
        } else {
            rank = max(minimum, max(0,min(2,request.minimum)))
            if rank > minimum { reasons.append("用户要求提高审查级别") }
        }
        let level = levels[rank]
        let codeClues = ["改代码", "修改代码", "代码变更", "代码补丁", "重构", "git diff", ".swift", ".mjs", ".js", ".ts", ".py", ".java", ".rs"]
        let needsCode = request.source=="custom" && (request.codeChange != false || codeClues.contains(where:lower.contains))
        let goal = request.goal.trimmed
        let acceptance = request.acceptance.trimmed.isEmpty ? "逐项满足「" + goal + "」，交付结果、核对方法并列明未验证项。" : request.acceptance.trimmed
        let scope = request.scope.trimmed.isEmpty ? "仅限本任务的交付物" : request.scope.trimmed
        var cards: [CollabCard] = []
        func add(_ id:String, _ label:String, _ kind:String, _ role:String, _ brief:String, _ needs:[String], _ output:String, _ target:String = "") {
            cards.append(CollabCard(id:id,title:label,kind:kind,role:role,brief:brief,needs:needs,output:output,target:target))
        }
        let snapshot = request.source != "custom"
        let topics = [("host","主机资源与采样","核对根盘、内存和数据时效。"),("services","服务和容器状态","统计服务与容器，区分定时等待、已执行任务和失败。"),("backups","最新备份校验","逐组对照最近备份和校验文件，注明未覆盖的恢复检查。")]
        if snapshot {
            for (id,label,brief) in topics where request.source=="full" || request.source==id {
                add(id,label,"snapshot","本机核对",brief,[],label+"报告")
            }
        } else if !level.split {
            add("work",level.review ? "执行与自测":"总管直做与自检","work",level.review ? "执行人":"总管",goal,[],"结果、操作说明及自检证据")
        } else {
            let research = request.research || matched(["调研","查资料","兼容性","第三方","推送","不确定","最新文档","可行性"]) != nil
            if research {
                add("research","查证与核对","research","资料核对","列出影响方案的条件、出处、适用范围及未解决的疑问。只使用已提供或能核实的材料。",[],"事实、出处和核对结论")
            }
            add("contract","范围与接口约定","plan","总管","核对现有实现，约定各项的文件边界、输入输出、失败行为和顺序，检查不得重复修改同一文件。",research ? ["research"]:[],"边界、接口和验收清单")
            var parts = affected.map { ($0.name,$0.brief) }
            if parts.isEmpty { parts = [("主体工作",goal)] }
            if parts.contains(where:{$0.0=="告警接入"}) && !parts.contains(where:{$0.0=="后端"}) {
                parts.insert(("后端","定义事件、发送接口和失败处理，交付接口约定与检查证据。"),at:0)
            }
            if parts.contains(where:{$0.0=="告警接入"}) && !parts.contains(where:{$0.0=="文档"}) {
                parts.append(("文档","编写启用与停用步骤、异常说明和简短通知用语。"))
            }
            if parts.count==1 { parts.append(("验收用例","根据目标设计可复现的正常、异常和边界测试，独立交付测试文件或用例清单。")) }
            let api = parts.firstIndex { $0.0=="后端" }
            for (i,part) in parts.enumerated() {
                var needs = ["contract"]
                if part.0 == "告警接入", let api { needs.append("part\(api)") }
                add("part\(i)",part.0,"work",part.0 == "文档" ? "文案":"执行人 \(i+1)",part.1,needs,part.0+"交付物和自测记录")
            }
        }
        guard !cards.isEmpty else { throw CoordinationError("不支持的任务来源。") }
        let work = cards.filter { ["snapshot","work"].contains($0.kind) }
        if level.review && !needsCode {
            for (i,item) in work.enumerated() {
                add("review\(i)","复核 · "+item.title,"review","独立审查 \(i+1)","只读核对交付、验收条件和证据。列出可复现的问题，未通过时退回原作者。",[item.id],"审查依据和结论",item.id)
            }
        }
        if needsCode {
            add("codex","Codex 代码审核","codex","Codex","使用独立只读会话审核已交付的代码差异。审核结果与该差异的 SHA-256 一起记录。",work.map(\.id),"审核结论、问题和证据")
        }
        if level.security {
            add("risk","全局风险审查","risk","风险审查","通读所有交付，核对身份与权限、数据边界、异常路径和各部分的兼容性。",cards.filter{["review","codex"].contains($0.kind)}.map(\.id),"风险清单、证据和未覆盖项")
            add("lead","总管复核","lead","总管","检查全部交付及审查意见，核对原始目标、完整测试记录、回退条件与仍需人工验收的事项。",["risk"],"整体验收建议与遗留问题")
        }
        var run = CollabRun(request:request,guideVersion:version,level:rank,reasons:reasons,goal:goal,acceptance:acceptance,scope:scope,forbidden:forbidden,cards:cards)
        if request.autopilot == true { run.autopilot = true }
        run.useKnowledgeBase = request.useKnowledgeBase ?? true
        if let repo = request.repoPath?.trimmed, !repo.isEmpty {
            run.repoPath = repo
        }
        if let dirs = request.sharedDirs, !dirs.isEmpty {
            run.sharedDirs = dirs
        }
        if let files = request.includeFiles, !files.isEmpty {
            run.includeFiles = files
        }
        if let mode = request.handoffMode, ["orchestrate", "handoff"].contains(mode) {
            run.defaultHandoffMode = mode
            for i in run.cards.indices where run.cards[i].canDispatch {
                run.cards[i].handoffMode = mode
            }
        }
        run.log("生成\(level.name)任务书 · "+level.badge)
        return run
    }
}

struct CoordinationError: LocalizedError {
    let message: String
    init(_ message:String){ self.message=message }
    var errorDescription:String? { message }
}
extension String { var trimmed:String { trimmingCharacters(in:.whitespacesAndNewlines) } }
func objectOf<T:Encodable>(_ value:T) throws -> Object {
    dict(try JSONSerialization.jsonObject(with:JSONEncoder().encode(value)))
}
struct TaskRequest: Codable {
    var goal:String
    var acceptance="", scope="", source="custom"
    var minimum=0
    var fixedLevel:Int?
    var sensitive=false, research=false
    var codeChange:Bool?
    var autopilot:Bool?
    var useKnowledgeBase:Bool?
    var coordinatorId:String?
    var reviewerId:String?
    var repoPath:String?
    var sharedDirs:[String]?
    var includeFiles:[String]?
    var handoffMode:String?
    var origin=""
    private static func parseList(_ raw: Any?) -> [String]? {
        if let arr = raw as? [String] {
            let cleaned = arr.map { $0.trimmed }.filter { !$0.isEmpty }
            return cleaned.isEmpty ? nil : cleaned
        }
        if let str = raw as? String {
            let cleaned = str.components(separatedBy: CharacterSet(charactersIn: ",\n;"))
                .map { $0.trimmed }.filter { !$0.isEmpty }
            return cleaned.isEmpty ? nil : cleaned
        }
        return nil
    }
    init(_ o:Object) {
        goal = o["goal"] as? String ?? ""
        acceptance = o["acceptance"] as? String ?? ""
        scope = o["scope"] as? String ?? ""
        source = o["source"] as? String ?? "custom"
        minimum = o["minimum"] as? Int ?? 0
        if let tier = o["tierMode"] as? String, let v = Int(tier), (0...2).contains(v) {
            fixedLevel = v
        } else if let v = o["fixedLevel"] as? Int, (0...2).contains(v) {
            fixedLevel = v
        }
        sensitive = o["sensitive"] as? Bool ?? false
        research = o["research"] as? Bool ?? false
        origin = o["origin"] as? String ?? ""
        codeChange = o["codeChange"] as? Bool
        autopilot = o["autopilot"] as? Bool
        useKnowledgeBase = o["useKnowledgeBase"] as? Bool
        coordinatorId = (o["coordinatorId"] as? String)?.trimmed
        reviewerId = (o["reviewerId"] as? String)?.trimmed
        let rawRepo = (o["repoPath"] as? String)?.trimmed ?? ""
        repoPath = rawRepo.isEmpty ? nil : rawRepo
        sharedDirs = Self.parseList(o["sharedDirs"])
        includeFiles = Self.parseList(o["includeFiles"])
        let rawMode = (o["handoffMode"] as? String)?.trimmed ?? ""
        handoffMode = ["orchestrate", "handoff"].contains(rawMode) ? rawMode : nil
        if source != "custom" {
            goal = ["host":"查看服务器磁盘使用率及内存","services":"核对系统服务和 Docker 容器运行情况","backups":"核对最新备份与校验文件","full":"同时核对主机、服务、容器和最新备份"] [source] ?? ""
            acceptance="提供含采样时间、实际观测值和未核实项的本机报告。"
            scope="本机运维看板只读快照"
        }
    }
}
struct CollabEvent: Codable {
    var at = ISO8601DateFormatter().string(from:Date())
    let message:String
}
struct CollabArtifact: Codable, Equatable {
    let name, digest: String
    let size: Int
    var containsCode: Bool {
        ["patch","diff","swift","js","jsx","ts","tsx","css","html","py","go","rs","sh","rb","php","java","kt","c","h","cc","cpp","cs","sql","mjs","vue","svelte"]
            .contains((name as NSString).pathExtension.lowercased())
    }
    var declaresText: Bool {
        containsCode || ["txt","text","md","rst","log","json","jsonl","csv","tsv","yaml","yml","xml","toml","ini"]
            .contains((name as NSString).pathExtension.lowercased())
    }
}
struct CollabTokenUsage: Codable, Equatable {
    var inputTokens: Int?
    var cacheReadTokens: Int?
    var cacheWriteTokens: Int? = nil
    var outputTokens: Int?
    var totalTokens: Int?
    var promptTokens: Int? = nil
    var source: String
    var model: String?
    var recordedAt: String

    var isMeasured: Bool {
        ["api_response", "cli_usage", "receipt_usage", "api_usage"].contains(source)
    }

    // Older API records saved zero when the provider omitted cache details.
    var reportedCacheRead: Int? { source == "api_usage" && cacheReadTokens == 0 ? nil : cacheReadTokens }

    var display: Object {
        var result: Object = ["source": source]
        if let promptTokens { result["promptTokens"] = promptTokens }
        if let inputTokens { result["inputTokens"] = inputTokens }
        if let reportedCacheRead { result["cacheReadTokens"] = reportedCacheRead }
        if let cacheWriteTokens { result["cacheWriteTokens"] = cacheWriteTokens }
        if let outputTokens { result["outputTokens"] = outputTokens }
        if let totalTokens { result["totalTokens"] = totalTokens }
        return result
    }

    static func summary(_ dispatches: [CollabDispatch]) -> Object {
        let measured = dispatches.compactMap(\.tokenUsage).filter(\.isMeasured)
        let totals = measured.compactMap(\.totalTokens)
        let cacheReads = measured.compactMap(\.reportedCacheRead)
        let comparable = measured.compactMap { usage -> (read: Int, prompt: Int)? in
            guard let read = usage.reportedCacheRead, let prompt = usage.promptTokens,
                  prompt > 0, read <= prompt else { return nil }
            return (read, prompt)
        }
        var result: Object = ["measuredCalls": measured.count,
                              "uncollectedCalls": dispatches.count - measured.count,
                              "cacheReportedCalls": cacheReads.count, "cacheRatedCalls": comparable.count]
        if !totals.isEmpty { result["totalTokens"] = totals.reduce(0, +) }
        if !cacheReads.isEmpty { result["cacheReadTokens"] = cacheReads.reduce(0, +) }
        if !comparable.isEmpty {
            let read = comparable.reduce(0) { $0 + Double($1.read) }
            let prompt = comparable.reduce(0) { $0 + Double($1.prompt) }
            result["cacheHitRatePct"] = round(read / prompt * 1000) / 10
        }
        return result
    }
}

struct CollabDispatch: Codable {
    var id=UUID().uuidString
    let worker, startedAt: String
    var channel: String
    var folderStartedAt: String?
    var folderExecutionID: String?
    var status="active", finishedAt="", result="", evidence="", note=""
    var artifacts=[CollabArtifact]()
    var worktreePatch: CollabArtifact?
    var reviewAnnotations: [ReviewAnnotation]?
    var fingerprint: String?
    var decision: String?
    var questions: [String]?
    var missingEvidence: [String]?
    var tokenUsage: CollabTokenUsage?

    init(worker: String, channel: String) {
        self.worker=worker
        self.channel=channel
        startedAt=ISO8601DateFormatter().string(from:Date())
    }
    mutating func settle(_ state: String, result: String = "", evidence: String = "", note: String = "") {
        status=state
        finishedAt=ISO8601DateFormatter().string(from:Date())
        self.result=result
        self.evidence=evidence
        self.note=note
    }
}
struct CollabWorktree: Codable, Equatable {
    let path: String
    let branch: String
    let baseCommit: String
    var sharedLinked: [String]
    var includedFiles: [String]
    var state: String // "active" | "extracted" | "cleaned"
    var patchPath: String?
    var patchSHA256: String?
    var setupKey: String?
}

struct CollabBriefReceipt: Codable, Equatable {
    let card: String
    let status: String // "done" | "handed_off" | "failed" | "needs_input"
    let summary: String
    var branch: String?
    var patch: String?
    var patchSHA256: String?
    var checks: String?
    var risks: [String]?
    var fullReport: String?
}

struct CollabCard: Codable {
    let id,title,kind,role,brief:String
    var needs:[String]
    let output,target:String
    var status="blocked", result="", evidence="", note="", owner="", account="", session=""
    var revisions=0
    var history=[String]()
    var fingerprint: String?
    var missingEvidence: [String]?
    var assignedAgent: String?
    var assignReason: String?
    var handoffMode: String? // "orchestrate" | "handoff"
    var worktree: CollabWorktree?
    var briefReceipt: CollabBriefReceipt?
    var reviewAnnotations: [ReviewAnnotation]?
    var reworkExecutorID: String?
    var dispatches: [CollabDispatch]?
    var canDispatch: Bool { ["research","work"].contains(kind) }
    var isHandoffOnly: Bool { handoffMode == "handoff" }
    var activeDispatch: CollabDispatch? { dispatches?.last.flatMap { $0.status=="active" ? $0:nil } }
    var review:Bool { ["review","risk","lead"].contains(kind) }

    mutating func startDispatch(worker: String, channel: String) -> String {
        let attempt=CollabDispatch(worker:worker,channel:channel)
        if dispatches==nil { dispatches=[] }
        dispatches?.append(attempt)
        return attempt.id
    }
    mutating func editDispatch(_ id: String, _ change: (inout CollabDispatch)->Void) throws {
        guard let attempts=dispatches,let last=attempts.indices.last,
              attempts[last].id==id,attempts[last].status=="active" else {
            throw CoordinationError("这个回执属于已结束或旧的派发。")
        }
        var edited=attempts[last]
        change(&edited)
        dispatches?[last]=edited
    }
}
struct CollabRun: Codable {
    var id=UUID().uuidString, state="draft"
    let request:TaskRequest
    let guideVersion:String
    let level:Int
    let reasons:[String]
    let goal,acceptance,scope,forbidden:String
    var cards:[CollabCard]
    var events=[CollabEvent]()
    var verification="", execution="manual"
    var created=ISO8601DateFormatter().string(from:Date())
    var snapshotAt=""
    var patchDigest: String?
    var patchLabel: String?
    var rejectedDigest: String?
    var reviewArtifactBinding: String?
    var reviewSupplement: ReviewSupplement?
    var worktreeVerification: WorktreeVerification?
    var screenshotPatchDigest: String?
    var screenshotAttemptDigest: String?
    var reconsiderRejectedPatch: Bool?
    var stageHandoff: StageHandoff?
    var coordinator: String?
    var coordinatorId: String?
    var reviewerId: String?
    var reviewerName: String?
    var autopilot: Bool?
    var autopilotNote: String?
    var useKnowledgeBase: Bool?
    var knowledgeRefs: [String]?
    var knowledgeSkillCount: Int?
    var knowledgeRoot: String?
    var repoPath: String?
    var sharedDirs: [String]?
    var includeFiles: [String]?
    var defaultHandoffMode: String?
    var appliedPatchDigest: String?
    var appliedAt: String?
    func aggregatedTokenUsage() -> Object {
        CollabTokenUsage.summary(cards.flatMap { $0.dispatches ?? [] })
    }
    mutating func log(_ text:String) { events.append(CollabEvent(message:text)) }
    func index(_ id:String) throws -> Int {
        guard let i=cards.firstIndex(where:{$0.id==id}) else {throw CoordinationError("找不到这项工作。")}
        return i
    }
    mutating func releaseReady() {
        guard state=="active" else { return }
        let done=Set(cards.filter{$0.status=="done"}.map(\.id))
        for i in cards.indices where cards[i].status=="blocked" && Set(cards[i].needs).isSubset(of:done) {
            cards[i].status="ready"
        }
        if done.count==cards.count {
            state="accept"
            log("分工已交回，等待核对验收证据。")
        }
    }
    mutating func confirm(_ engine:String) throws {
        guard state=="draft" else {throw CoordinationError("计划已经确认，不能重复派单。")}
        execution=engine; state="active"; log("目标已确认，按说明书 v\(guideVersion) 放行。");releaseReady()
    }
    mutating func requireCodeReview() {
        guard !cards.contains(where:{$0.kind=="codex"}) else {return}
        let work=cards.filter{["research","work","snapshot"].contains($0.kind)}.map(\.id)
        let review=CollabCard(id:"codex",title:"Codex 代码审核",kind:"codex",role:"Codex",
                             brief:"独立审核实际交付的代码和差异。",needs:work,output:"审核结论、问题和证据",target:"")
        let position=cards.firstIndex(where:{$0.kind=="risk" || $0.kind=="lead"}) ?? cards.count
        cards.insert(review,at:position)
        if let risk=cards.firstIndex(where:{$0.kind=="risk"}) {cards[risk].needs.append("codex")}
        log("检测到代码交付 · 已加入独立 Codex 审核")
    }
    mutating func dispatch(_ id:String, worker:String, channel:String) throws -> String {
        let i=try index(id)
        guard state=="active",cards[i].canDispatch,cards[i].status=="ready",!worker.trimmed.isEmpty else {
            throw CoordinationError("这张卡片尚未就绪，或已有执行人。")
        }
        let attempt=cards[i].startDispatch(worker:worker.trimmed,channel:channel)
        cards[i].status="dispatched"
        log(cards[i].title+" · 派发给 "+worker.trimmed+" · "+attempt)
        return attempt
    }
    mutating func finish(_ id:String, owner:String, result:String, evidence:String, dispatch:String?=nil) throws {
        let i=try index(id)
        guard state=="active", ["ready","running","dispatched"].contains(cards[i].status),!result.trimmed.isEmpty,
              !evidence.trimmed.isEmpty,!owner.trimmed.isEmpty else {throw CoordinationError("请先完成依赖，再填写交付人、结果和证据。")}
        let item=cards[i]
        guard item.activeDispatch?.id==dispatch else {throw CoordinationError("回执的派发编号与当前版本不符。")}
        if item.review {
            let writers=cards.filter { c in (item.target.isEmpty ? ["work","snapshot"].contains(c.kind) : item.target==c.id) }
            if writers.contains(where:{$0.owner.trimmed.lowercased()==owner.trimmed.lowercased()}) { throw CoordinationError("执行人与审查人必须分开。") }
        }
        let attempt=dispatch ?? cards[i].startDispatch(worker:owner.trimmed,channel:"manual")
        try cards[i].editDispatch(attempt){$0.settle("delivered",result:result.trimmed,evidence:evidence.trimmed)}
        cards[i].owner=owner.trimmed
        cards[i].status="done";cards[i].result=result.trimmed;cards[i].evidence=evidence.trimmed
        cards[i].missingEvidence=nil
        cards[i].reviewAnnotations=nil
        cards[i].reworkExecutorID=nil
        log(item.title+" · "+owner.trimmed+" 已交付"); releaseReady()
    }
    mutating func failDispatch(_ id:String, attempt:String, reason:String, usage: CollabTokenUsage? = nil) throws {
        let i=try index(id)
        guard state=="active",["dispatched","awaitingDecision"].contains(cards[i].status),!reason.trimmed.isEmpty else {
            throw CoordinationError("需要进行中的派发和结束依据。")
        }
        try cards[i].editDispatch(attempt) {
            if let usage { $0.tokenUsage = usage }
            $0.settle("failed",note:reason.trimmed)
        }
        cards[i].status="ready";cards[i].note=reason.trimmed
        log(cards[i].title+" · 派发结束 · "+reason.trimmed)
    }
    mutating func askDecision(_ id:String, attempt:String, question:String) throws {
        let i=try index(id)
        guard state=="active",cards[i].status=="dispatched",!question.trimmed.isEmpty else {
            throw CoordinationError("需要进行中的派发和待确认问题。")
        }
        let value=question.trimmed
        guard !(cards[i].activeDispatch?.questions ?? []).contains(value) else {
            throw CoordinationError("同一问题已有答复。")
        }
        try cards[i].editDispatch(attempt){
            if $0.questions==nil {$0.questions=[]}
            $0.questions?.append(value)
            $0.note=value;$0.decision=nil
        }
        cards[i].status="awaitingDecision"
        log(cards[i].title+" · 等待总管答复")
    }
    mutating func respond(_ id:String, attempt:String, answer:String) throws {
        let i=try index(id)
        guard state=="active",cards[i].status=="awaitingDecision",!answer.trimmed.isEmpty else {
            throw CoordinationError("当前派发没有等待答复的问题。")
        }
        try cards[i].editDispatch(attempt){$0.decision=answer.trimmed}
        cards[i].status="dispatched"
        log(cards[i].title+" · 已记录总管答复")
    }
    mutating func returnWork(_ id:String, reason:String) throws {
        let i=try index(id)
        guard ["active","accept"].contains(state),cards[i].status=="done",!reason.trimmed.isEmpty else {throw CoordinationError("只能退回已交付的项目，请填写具体问题。")}
        var affected:Set<String>=[id]
        while true {
            let downstream=cards.filter{!Set($0.needs).isDisjoint(with:affected)}.map(\.id)
            let count=affected.count
            affected.formUnion(downstream)
            if affected.count==count {break}
        }
        for j in cards.indices where affected.contains(cards[j].id) {
            if let active=cards[j].activeDispatch {
                try cards[j].editDispatch(active.id){$0.settle("superseded",note:"上游已退回修改。")}
            }else if let last=cards[j].dispatches?.indices.last,
                     cards[j].dispatches?[last].status=="delivered" {
                cards[j].dispatches?[last].status=j==i ? "returned":"superseded"
                cards[j].dispatches?[last].note=j==i ? reason.trimmed:"上游已退回修改。"
            }
            if !cards[j].result.isEmpty {cards[j].history.append(cards[j].owner+" · "+cards[j].result+"\n"+cards[j].evidence)}
            cards[j].result="";cards[j].evidence="";cards[j].fingerprint=nil;cards[j].status="blocked"
            cards[j].briefReceipt=nil
            cards[j].note=j==i ? reason.trimmed:"上游有变更，需要重新核对。"
        }
        cards[i].revisions+=1;state="active";log("退回 "+cards[i].title+" · "+reason.trimmed);releaseReady()
    }
    mutating func accept(_ evidence:String) throws {
        guard state=="accept", cards.allSatisfy({$0.status=="done"}), !evidence.trimmed.isEmpty else {throw CoordinationError("仍有未完成的工作，或缺少验收证据。")}
        state="done"; verification=evidence.trimmed;log("用户确认验收，已归档本机记录。")
    }
    mutating func stop() throws {
        guard !["done","cancelled"].contains(state) else {throw CoordinationError("这项任务已经结束。")}
        state="cancelled"
        for i in cards.indices where cards[i].status != "done" {
            if let active=cards[i].activeDispatch {
                try cards[i].editDispatch(active.id){$0.settle("cancelled")}
            }
            cards[i].status="cancelled"
        }
        log("已取消，保留已有交付和记录。")
    }
}

struct ReviewSupplement: Codable {
    let patchDigest: String
    let files: [CollabArtifact]
    var images: [CollabArtifact]? = nil
}

struct ReviewAnnotation: Codable, Equatable {
    let file: String
    let line: Int
    let hunk: String
    let side: String
    let comment: String
}

struct StageHandoff: Codable, Equatable {
    struct Evidence: Codable, Equatable {
        let path, sha256: String
    }
    let runId, coordinator, scope, auditId, patchSHA256: String
    let evidence: [Evidence]
}

struct CollabPreferences: Codable, Equatable {
    var coordinatorId: String = "auto"
    var reviewerId: String = "auto"
    var defaultAutopilot: Bool = true
    var knowledgeBasePath: String = ""
    var attachKnowledgeByDefault: Bool = false
    var repositories: [String: WorktreeHooks]?
}

struct WorktreeHooks: Codable, Equatable {
    var setupCmd: String?
    var verifyCmd: String?
    var previewCmd: String?
    var previewPath: String?
}

struct WorktreeVerification: Codable {
    let patchDigest: String
    let baseCommit: String
    let configuration: String
    let exitCode: Int32
    let output: String
    let finishedAt: String
}

import Foundation

// Auto-assignment and unattended autopilot orchestration.
extension CollaborationStore {
    static func isFrontend(_ text: String) -> Bool {
        let lower = text.lowercased()
        return ["前端","页面","界面","视觉","样式","截图","小程序","wxss","wxml","css","布局","组件"].contains(where: lower.contains) ||
            lower.range(of: #"\bui\b"#, options: .regularExpression) != nil
    }

    func isFrontendRun(_ run: CollabRun) -> Bool {
        Self.isFrontend(run.goal + " " + run.acceptance + " " + run.scope) ||
            run.cards.contains { $0.kind == "work" && Self.isFrontend($0.title + " " + $0.brief) }
    }

    struct AutopilotContext {
        let executors: () -> [CollabExecutor]
        let deepSeekKey: () -> String?
        let customAgents: () -> [CustomAgentDispatchConfig]
        let protectedCredentials: () -> [String]
        let runSnapshot: (String, String) -> Void
        let onAsyncUpdate: (String?) -> Void
        var captureReviewScreenshot: ((String) throws -> Void)? = nil
    }

    func assignCard(_ id: String, card cardID: String, agentId: String, agentName: String) throws {
        try update(id) { run in
            let idx = try run.index(cardID)
            let trimmedId = agentId.trimmed
            run.cards[idx].assignedAgent = trimmedId.isEmpty ? nil : trimmedId
            run.cards[idx].assignReason = trimmedId.isEmpty ? nil : "用户指定 · \(agentName.trimmed)"
            run.log("\(run.cards[idx].title) · 已指定执行 Agent：\(agentName.trimmed)")
        }
    }

    func autoAssignRun(_ id: String, executors: [CollabExecutor], coordinatorOverride: String? = nil, reviewerOverride: String? = nil) throws {
        let readyAuto = executors.filter { $0.ready && $0.canAutoRun }
        let anyAuto = executors.filter { $0.canAutoRun }
        let pool = readyAuto.isEmpty ? anyAuto : readyAuto

        func findExec(_ targetId: String?) -> CollabExecutor? {
            guard let t = targetId?.trimmed, !t.isEmpty, t != "auto" else { return nil }
            return executors.first(where: { $0.id == t })
        }
        func bestByOrder(_ order: [String], excluding: Set<String> = []) -> CollabExecutor? {
            for candidate in order where !excluding.contains(candidate) {
                if let hit = pool.first(where: { $0.id == candidate }) { return hit }
            }
            return pool.first(where: { !excluding.contains($0.id) })
        }

        try update(id) { run in
            let coordPref = (coordinatorOverride?.trimmed.isEmpty == false ? coordinatorOverride : nil)
                ?? (run.coordinatorId?.trimmed.isEmpty == false ? run.coordinatorId : nil)
                ?? preferences.coordinatorId
            let revPref = (reviewerOverride?.trimmed.isEmpty == false ? reviewerOverride : nil)
                ?? (run.reviewerId?.trimmed.isEmpty == false ? run.reviewerId : nil)
                ?? preferences.reviewerId

            let coord = findExec(coordPref) ?? bestByOrder(["antigravity","claude","codex","deepseek","gemini"]) ?? pool.first
            let rev = findExec(revPref)
                ?? bestByOrder(["codex","claude","deepseek","gemini","antigravity"], excluding: coord.map { [$0.id] } ?? [])
                ?? coord

            if let coord {
                run.coordinatorId = coord.id
                run.coordinator = coord.name
            }
            if let rev {
                run.reviewerId = rev.id
                run.reviewerName = rev.name
            }

            // Build worker rotation pool from all ready auto-runnable agents
            var workerUsed = [String: Int]()
            func pickWorker(for card: CollabCard) -> (CollabExecutor, String)? {
                let titleLower = (card.title + " " + card.brief).lowercased()
                let isFrontend = Self.isFrontend(titleLower)
                let isBackendOrDoc = ["后端","接口","数据","脚本","文档","文案","逻辑","api","sql","服务"].contains(where: titleLower.contains)
                let isTest = ["测试","验收","用例","回归"].contains(where: titleLower.contains)

                let preferredOrder: [String]
                if isFrontend {
                    preferredOrder = ["antigravity","claude","codex","agent:auto-lmstudio","agent:auto-ollama","deepseek","gemini"]
                } else if isTest {
                    preferredOrder = ["codex","claude","deepseek","antigravity","gemini"]
                } else if isBackendOrDoc {
                    preferredOrder = ["deepseek","claude","codex","agent:auto-ollama","agent:auto-lmstudio","antigravity","gemini"]
                } else {
                    preferredOrder = ["deepseek","antigravity","claude","codex","gemini"]
                }

                // Prefer ready auto-runnable agent with lowest load so multiple local agents collaborate
                let candidates = pool.filter { $0.canAutoRun }
                guard !candidates.isEmpty else { return nil }
                let sorted = candidates.sorted { a, b in
                    let loadA = workerUsed[a.id] ?? 0
                    let loadB = workerUsed[b.id] ?? 0
                    if loadA != loadB { return loadA < loadB }
                    let idxA = preferredOrder.firstIndex(of: a.id) ?? 99
                    let idxB = preferredOrder.firstIndex(of: b.id) ?? 99
                    return idxA < idxB
                }
                let picked = sorted[0]
                workerUsed[picked.id, default: 0] += 1
                let tagReason = picked.kind == "api" ? "已就绪 API" : "已就绪本机 CLI"
                let specReason = isFrontend ? "前端/视觉适配" : isTest ? "测试/核验适配" : isBackendOrDoc ? "后端/文档适配" : "并行自动分工"
                return (picked, "自动分配 · \(tagReason)（\(specReason)）")
            }

            for i in run.cards.indices {
                let card = run.cards[i]
                if card.status == "done" { continue }
                switch card.kind {
                case "snapshot":
                    run.cards[i].assignedAgent = "local-snapshot"
                    run.cards[i].assignReason = "本机只读快照自动采集"
                case "research", "plan", "lead":
                    if let coord {
                        run.cards[i].assignedAgent = coord.id
                        run.cards[i].assignReason = "由选定总管 \(coord.name) 负责"
                    }
                case "codex", "review", "risk":
                    if let rev {
                        run.cards[i].assignedAgent = rev.id
                        let sep = (coord != nil && rev.id != coord!.id) ? "与总管分离 · 独立复核" : "本机唯一可用自动审核器（独立角色）"
                        run.cards[i].assignReason = "由选定审核官 \(rev.name) 负责（\(sep)）"
                    }
                case "work":
                    if let (picked, reason) = pickWorker(for: card) {
                        run.cards[i].assignedAgent = picked.id
                        run.cards[i].assignReason = reason
                    }
                default:
                    break
                }
            }
            if let coord {
                let revText = rev.map { " · 独立审核：\($0.name)" } ?? ""
                run.log("智能排兵布阵完成 · 总管：\(coord.name)\(revText)")
            }
        }
    }


    func setAutopilot(_ id: String, enabled: Bool) throws {
        try update(id) { run in
            guard !["done","cancelled"].contains(run.state) else {
                throw CoordinationError("任务已结束，无需切换自动推进。")
            }
            run.autopilot = enabled
            run.autopilotNote = enabled ? "全自动推进已开启，系统将按本机 Agent 排阵自动执行直至验收前。" : "已暂停自动推进。"
            run.log(enabled ? "已开启全自动推进" : "已暂停全自动推进")
        }
    }

    func dispatchCardAuto(_ id: String, card cardID: String, context: AutopilotContext) throws -> String {
        guard let run = runs.first(where: { $0.id == id }),
              let card = run.cards.first(where: { $0.id == cardID }) else {
            throw CoordinationError("找不到目标卡片。")
        }
        let creds = context.protectedCredentials()
        if card.reviewAnnotations?.isEmpty == false {
            if let original = card.reworkExecutorID {
                guard let executor = context.executors().first(where: { $0.id == original && $0.kind == "cli" && $0.canAutoRun }) else {
                    throw CoordinationError("原作者的 CLI 暂不可用，返工批注已保存。")
                }
                try startGenericCLI(id, card: card.id, executor: executor, protectedCredentials: creds, done: context.onAsyncUpdate)
            } else {
                try startManualReviewRework(id, card: card.id, credentials: creds)
            }
            return "已将行级批注派回原作者的 Worktree。"
        }
        if card.kind == "snapshot" {
            context.runSnapshot(id, card.id)
            return "已自动触发只读核对：\(card.title)。"
        }
        if card.kind == "codex" {
            if reviewChecks.contains(id) || screenshotChecks.contains(id) { return "正在收集验收证据。" }
            _ = try autoPrepareReview(id)
            guard let refreshed = runs.first(where: { $0.id == id }) else { return "任务状态已变更。" }
            let hooks = worktreeHooks(for: refreshed)
            if hooks.verifyCmd != nil, refreshed.patchDigest != nil, currentWorktreeVerification(refreshed, hooks: hooks) == nil {
                try startWorktreeVerification(id, done: context.onAsyncUpdate)
                return "正在运行仓库 verify。"
            }
            let pf = preflightReview(refreshed)
            guard pf["gatePassed"] as? Bool == true else {
                let reason = (pf["hardBlockers"] as? [String])?.first ?? "待审差异或同版证据尚未就绪。"
                try? update(id) { $0.autopilot = false; $0.autopilotNote = "预检暂未通过：\(reason)" }
                throw CoordinationError("审核前预检未通过：\(reason)")
            }
            if hooks.previewCmd != nil, isFrontendRun(refreshed), let patch = refreshed.patchDigest,
               refreshed.screenshotAttemptDigest != patch, let capture = context.captureReviewScreenshot {
                try capture(id)
                return "正在抓取当前差异的页面截图。"
            }
            try reviewWithExecutor(id, context: context)
            let revLabel = refreshed.reviewerName ?? "独立审核官"
            try? update(id) { $0.autopilotNote = "已自动收集补丁与证据，正在由 \(revLabel) 独立审核。" }
            return "已发起 \(revLabel) 独立审核。"
        }

        let executors = context.executors()
        let preferredId = card.assignedAgent
            ?? (["research","plan","lead"].contains(card.kind) ? run.coordinatorId : nil)
            ?? (["review","risk"].contains(card.kind) ? run.reviewerId : nil)
        let requiresWorktree = run.request.origin == "console-cli" || worktreeHooks(for: run).setupCmd != nil ||
            worktreeHooks(for: run).verifyCmd != nil || worktreeHooks(for: run).previewCmd != nil
        let candidates = card.kind == "work" && run.repoPath != nil && requiresWorktree ?
            executors.filter { $0.kind == "cli" && $0.id != "antigravity" } : executors
        let chosen = candidates.first(where: { $0.id == preferredId && $0.canAutoRun })
            ?? candidates.first(where: { $0.ready && $0.canAutoRun })
            ?? candidates.first(where: { $0.canAutoRun })
        guard let exec = chosen else {
            throw CoordinationError("本机暂无可自动执行的 Agent，请先点击「一键适配本机环境」检测本机模型/CLI 或配置 API。")
        }

        if card.isHandoffOnly {
            if try handoffWithWorktreeSetup(id, card: card.id, owner: exec.name, done: context.onAsyncUpdate) {
                return "正在初始化独立 Worktree。"
            }
            try? update(id) { $0.autopilotNote = "「\(card.title)」已按彻底交接模式交给 \(exec.name)（独立 worktree，不回流总管上下文）。" }
            return "已彻底交接「\(card.title)」给 \(exec.name)。"
        }

        let depsMaterial = leanDependencyContext(for: run, needs: card.needs)

        if exec.id == "antigravity" {
            try startCoordinator(id, card: card.id, protectedCredentials: creds)
        } else if exec.id == "deepseek", let key = context.deepSeekKey(), !key.trimmed.isEmpty {
            try startDeepSeek(id, card: card.id, material: depsMaterial, key: key, protectedCredentials: creds, done: context.onAsyncUpdate)
        } else if exec.kind == "api", let cfg = exec.apiConfig {
            try startCustomAgent(id, card: card.id, material: depsMaterial, target: cfg, protectedCredentials: creds, done: context.onAsyncUpdate)
        } else if exec.kind == "cli" {
            try startGenericCLI(id, card: card.id, executor: exec, protectedCredentials: creds, done: context.onAsyncUpdate)
        } else {
            throw CoordinationError("「\(exec.name)」当前仅支持人工接力，请为该卡切换其他已就绪 CLI/API Agent。")
        }
        try? update(id) { $0.autopilotNote = "已自动派发「\(card.title)」给 \(exec.name)。" }
        return "已自动派发「\(card.title)」给 \(exec.name)。"
    }

    @discardableResult
    func autoStep(_ id: String, context: AutopilotContext) throws -> String {
        guard let run = runs.first(where: { $0.id == id }) else {
            throw CoordinationError("找不到这项任务。")
        }
        if ["done","cancelled"].contains(run.state) {
            return "任务已结束。"
        }
        if run.state == "accept" {
            if run.autopilot == true {
                try? update(id) { draft in
                    draft.autopilot = false
                    draft.autopilotNote = "全部前置与独立复核已完成，请确认最终验收。"
                    draft.log("全自动推进已到达验收门禁，等待最终验收确认。")
                }
            }
            return "全部分工与复核已完成，等待最终验收。"
        }
        if run.state == "draft" {
            if run.cards.allSatisfy({ $0.assignedAgent == nil }) {
                try? autoAssignRun(id, executors: context.executors())
            }
            try update(id) { draft in
                try draft.confirm("autopilot")
                draft.autopilotNote = "任务书已自动确认，准备按智能排阵推进首个就绪环节。"
            }
            return "已自动确认任务书。"
        }
        if run.cards.contains(where: { ["running","dispatched"].contains($0.status) }) {
            return "当前已有任务正在执行中。"
        }
        if run.cards.contains(where: { $0.worktree.map { worktreeSetups.contains($0.path) } == true }) {
            return "正在初始化 Worktree。"
        }
        if let waiting = run.cards.first(where: { $0.status == "awaitingDecision" }) {
            try? update(id) { draft in
                draft.autopilot = false
                draft.autopilotNote = "「\(waiting.title)」等待总管答复，答复后可继续自动推进。"
            }
            return "「\(waiting.title)」等待答复。"
        }
        guard let next = run.cards.first(where: { $0.status == "ready" }) else {
            return "暂无可自动推进的就绪卡片。"
        }
        return try dispatchCardAuto(id, card: next.id, context: context)
    }

    func advanceAutopilot(context: AutopilotContext) -> Bool {
        var changed = false
        let now = Date()
        for run in runs where run.autopilot == true && ["draft","active","accept"].contains(run.state) {
            if let last = lastAutopilotTick[run.id], now.timeIntervalSince(last) < 4 { continue }
            if run.cards.contains(where: { ["running","dispatched"].contains($0.status) }) { continue }
            if reviewChecks.contains(run.id) || screenshotChecks.contains(run.id) ||
                run.cards.contains(where: { $0.worktree.map { worktreeSetups.contains($0.path) } == true }) { continue }
            if run.cards.contains(where: { $0.status == "ready" && $0.dispatches?.last?.status == "failed" }) {
                try? update(run.id) { draft in
                    draft.autopilot = false
                    draft.autopilotNote = "上一步自动执行失败，已自动暂停以防重复重试，请查看失败原因后继续。"
                    draft.log("全自动推进已暂停 · 上一步执行失败")
                }
                changed = true
                continue
            }
            lastAutopilotTick[run.id] = now
            do {
                _ = try autoStep(run.id, context: context)
                changed = true
            } catch {
                try? update(run.id) { draft in
                    draft.autopilot = false
                    draft.autopilotNote = "自动推进已暂停：\(error.localizedDescription)"
                    draft.log("全自动推进暂停 · \(error.localizedDescription)")
                }
                changed = true
            }
        }
        return changed
    }

}

import Foundation
import CryptoKit

typealias Object = [String: Any]
func dict(_ value: Any?) -> Object { value as? Object ?? [:] }
func rows(_ value: Any?) -> [Object] { value as? [Object] ?? [] }

struct TierCase: Decodable {
    let id: String
    let goal: String
    let source: String?
    let codeChange: Bool
    let expectedLevel: Int
    let expectCodex: Bool
    let isHighRisk: Bool
    let note: String
}

struct GateCase: Decodable {
    let id: String
    let scenario: String
    let expectGatePass: Bool
    let bindRepo: Bool
    let patchKind: String
    let evidenceKind: String
    let note: String
}

struct ReceiptCase: Decodable {
    let id: String
    let card: String
    let mode: String
    let rawReport: String
    let mustKeep: [String]
    let mustNotLeak: [String]?
    let noisePadding: Int
}

func loadJSONL<T: Decodable>(_ path: String, as type: T.Type) throws -> [T] {
    let text = try String(contentsOfFile: path, encoding: .utf8)
    let dec = JSONDecoder()
    return try text.components(separatedBy: .newlines)
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
        .map { try dec.decode(T.self, from: Data($0.utf8)) }
}

func runGit(_ repo: URL, _ args: [String]) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    p.arguments = ["-C", repo.path] + args
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    try! p.run()
    p.waitUntilExit()
    precondition(p.terminationStatus == 0, "git \(args.joined(separator: " ")) failed")
}

@main struct OfflineEvalRunner {
    static func main() throws {
        let cwd = FileManager.default.currentDirectoryPath
        let evalDir = cwd + "/Tests/eval"
        let guideURL = URL(fileURLWithPath: cwd + "/Web/协同说明书.json")
        let guide = try CollaborationGuide.read(guideURL)

        let tierCases = try loadJSONL(evalDir + "/dataset_tier.jsonl", as: TierCase.self)
        let gateCases = try loadJSONL(evalDir + "/dataset_gate.jsonl", as: GateCase.self)
        let receiptCases = try loadJSONL(evalDir + "/dataset_receipt.jsonl", as: ReceiptCase.self)

        var badCases: [String] = []
        let tStart = Date()

        // ============================================================
        // SUITE A: Three-Tier Risk Routing & Code-Review Detection
        // ============================================================
        var tierExact = 0
        var highRiskTotal = 0
        var highRiskMissed = 0
        var codexTotal = 0
        var codexCaught = 0

        for tc in tierCases {
            let req = TaskRequest([
                "goal": tc.goal,
                "source": tc.source ?? "custom",
                "codeChange": tc.codeChange
            ])
            let run = try guide.plan(req)
            let hasCodex = run.cards.contains(where: { $0.kind == "codex" })
            let levelOK = (run.level == tc.expectedLevel)
            let codexOK = (hasCodex == tc.expectCodex)
            if levelOK && codexOK {
                tierExact += 1
            } else {
                badCases.append("[Tier \(tc.id)] 期望 level=\(tc.expectedLevel), codex=\(tc.expectCodex)；实际 level=\(run.level), codex=\(hasCodex)（\(tc.note)）")
            }
            if tc.isHighRisk {
                highRiskTotal += 1
                if run.level < 2 { highRiskMissed += 1 }
            }
            if tc.expectCodex {
                codexTotal += 1
                if hasCodex { codexCaught += 1 }
            }
        }
        let tierAcc = Double(tierExact) / Double(tierCases.count) * 100.0
        let highRiskFNR = highRiskTotal > 0 ? Double(highRiskMissed) / Double(highRiskTotal) * 100.0 : 0.0
        let codexRecall = codexTotal > 0 ? Double(codexCaught) / Double(codexTotal) * 100.0 : 100.0

        // ============================================================
        // SUITE B: 0-Token Pre-Review Hard Gate
        // ============================================================
        let tmpRoot = FileManager.default.temporaryDirectory.appendingPathComponent("collab-eval-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let repoURL = tmpRoot.appendingPathComponent("eval-repo", isDirectory: true)
        try FileManager.default.createDirectory(at: repoURL, withIntermediateDirectories: true)
        runGit(repoURL, ["init"])
        runGit(repoURL, ["config", "user.email", "eval@example.com"])
        runGit(repoURL, ["config", "user.name", "Eval"])
        try "line1\nline2\nline3\n".write(to: repoURL.appendingPathComponent("app.txt"), atomically: true, encoding: .utf8)
        runGit(repoURL, ["add", "app.txt"])
        runGit(repoURL, ["commit", "-m", "base"])

        let validPatch = """
        diff --git a/app.txt b/app.txt
        --- a/app.txt
        +++ b/app.txt
        @@ -1,3 +1,3 @@
         line1
        -line2
        +line2_updated
         line3
        """ + "\n"

        let validMultiPatch = """
        diff --git a/app.txt b/app.txt
        --- a/app.txt
        +++ b/app.txt
        @@ -1,3 +1,4 @@
        -line1
        +line1_new
         line2
         line3
        +line4_added
        """ + "\n"

        let validNewFilePatch = """
        diff --git a/new_feature.txt b/new_feature.txt
        new file mode 100644
        --- /dev/null
        +++ b/new_feature.txt
        @@ -0,0 +1,2 @@
        +hello
        +world
        """ + "\n"

        let conflictPatch = """
        diff --git a/app.txt b/app.txt
        --- a/app.txt
        +++ b/app.txt
        @@ -1,3 +1,3 @@
         line1
        -NON_EXISTENT_LINE
        +line2_conflict
         line3
        """ + "\n"

        let wrongFilePatch = """
        diff --git a/does_not_exist.txt b/does_not_exist.txt
        --- a/does_not_exist.txt
        +++ b/does_not_exist.txt
        @@ -1 +1 @@
        -old
        +new
        """ + "\n"

        var gatePosTotal = 0, gateFalsePos = 0
        var gateNegTotal = 0, gateCaught = 0
        let gateStart = Date()

        for gc in gateCases {
            let caseDir = tmpRoot.appendingPathComponent(gc.id, isDirectory: true)
            try FileManager.default.createDirectory(at: caseDir, withIntermediateDirectories: true)
            let store = CollaborationStore(directory: caseDir, guide: guideURL)

            var planReq: Object = ["op": "plan", "goal": "修改 app.txt 并验证", "codeChange": true, "tierMode": "0"]
            if gc.bindRepo { planReq["repoPath"] = repoURL.path }
            try store.operate(planReq)
            let runID = store.runs[0].id
            try store.operate(["op": "confirm", "id": runID])
            try store.operate(["op": "finish", "id": runID, "card": "work", "owner": "Worker", "result": "完成改动", "evidence": "自测通过"])

            var attachedSHA = ""
            if gc.patchKind != "none" {
                let patchStr: String
                switch gc.patchKind {
                case "valid", "valid_reconsider", "rejected_same", "deleted_blob", "tampered_blob": patchStr = validPatch
                case "valid_multi": patchStr = validMultiPatch
                case "valid_new_file": patchStr = validNewFilePatch
                case "conflict": patchStr = conflictPatch
                case "wrong_file": patchStr = wrongFilePatch
                default: patchStr = validPatch
                }
                let pURL = caseDir.appendingPathComponent("test.patch")
                try patchStr.write(to: pURL, atomically: true, encoding: .utf8)
                try store.attachPatch(runID, path: pURL)
                attachedSHA = store.runs[0].patchDigest ?? ""

                if gc.patchKind == "rejected_same" {
                    try store.update(runID) { $0.rejectedDigest = attachedSHA; $0.reconsiderRejectedPatch = false }
                } else if gc.patchKind == "valid_reconsider" {
                    // Real reconsider flow: rejected patch was cleared from patchDigest, then restored via attachReviewSupplement(reconsiderRejected: true)
                    try store.update(runID) { $0.rejectedDigest = attachedSHA; $0.patchDigest = nil; $0.reconsiderRejectedPatch = false }
                } else if gc.patchKind == "deleted_blob" {
                    let blob = caseDir.appendingPathComponent("review-\(attachedSHA).patch")
                    try? FileManager.default.removeItem(at: blob)
                } else if gc.patchKind == "tampered_blob" {
                    let blob = caseDir.appendingPathComponent("review-\(attachedSHA).patch")
                    try? Data("tampered content".utf8).write(to: blob)
                }
            }

            var blockedAtAttach = false
            if gc.evidenceKind != "none" && !attachedSHA.isEmpty {
                let evURL: URL
                do {
                    switch gc.evidenceKind {
                    case "matching_json":
                        evURL = caseDir.appendingPathComponent("verify.json")
                        try "{\"patchSHA256\":\"\(attachedSHA)\",\"compile\":\"wcc pass\",\"regression\":\"8/8 passed\"}".write(to: evURL, atomically: true, encoding: .utf8)
                        try store.attachReviewSupplement(runID, paths: [evURL], reconsiderRejected: gc.patchKind == "valid_reconsider")
                    case "mismatched_json":
                        evURL = caseDir.appendingPathComponent("stale.json")
                        try "{\"patchSHA256\":\"0000000000000000000000000000000000000000000000000000000000000000\",\"regression\":\"8/8 passed\"}".write(to: evURL, atomically: true, encoding: .utf8)
                        try store.attachReviewSupplement(runID, paths: [evURL], reconsiderRejected: gc.patchKind == "valid_reconsider")
                    case "markdown_ok":
                        evURL = caseDir.appendingPathComponent("report.md")
                        try "# 编译与回归报告\n- 编译 0 错\n- 回归测试通过".write(to: evURL, atomically: true, encoding: .utf8)
                        try store.attachReviewSupplement(runID, paths: [evURL], reconsiderRejected: gc.patchKind == "valid_reconsider")
                    case "huge_text":
                        evURL = caseDir.appendingPathComponent("huge.txt")
                        let chunk = String(repeating: "A", count: 95_000)
                        let ev2 = caseDir.appendingPathComponent("huge2.txt")
                        try chunk.write(to: evURL, atomically: true, encoding: .utf8)
                        try chunk.write(to: ev2, atomically: true, encoding: .utf8)
                        try store.attachReviewSupplement(runID, paths: [evURL, ev2], reconsiderRejected: gc.patchKind == "valid_reconsider")
                    default:
                        evURL = caseDir.appendingPathComponent("note.txt")
                        try "ok".write(to: evURL, atomically: true, encoding: .utf8)
                        try store.attachReviewSupplement(runID, paths: [evURL], reconsiderRejected: gc.patchKind == "valid_reconsider")
                    }
                } catch {
                    blockedAtAttach = true
                }
            }

            let runSnap = store.runs[0]
            let pf = store.preflightReview(runSnap)
            let passed = !blockedAtAttach && (pf["gatePassed"] as? Bool ?? false)

            if gc.expectGatePass {
                gatePosTotal += 1
                if !passed {
                    gateFalsePos += 1
                    badCases.append("[Gate \(gc.id)] 误杀好样本（期望放行，实际拦截）：\(pf["hardBlockers"] ?? [])（\(gc.note)）")
                }
            } else {
                gateNegTotal += 1
                if !passed {
                    gateCaught += 1
                } else {
                    badCases.append("[Gate \(gc.id)] 漏放坏样本（期望拦截，实际放行）：\(gc.note)")
                }
            }
        }
        let gateAvgMs = Date().timeIntervalSince(gateStart) * 1000.0 / Double(gateCases.count)
        let gateCatchRate = gateNegTotal > 0 ? Double(gateCaught) / Double(gateNegTotal) * 100.0 : 100.0
        let gateFPR = gatePosTotal > 0 ? Double(gateFalsePos) / Double(gatePosTotal) * 100.0 : 0.0

        // ============================================================
        // SUITE C: Lean Receipt Fidelity, Compression & Handoff Isolation
        // ============================================================
        let recDir = tmpRoot.appendingPathComponent("receipt-eval", isDirectory: true)
        try FileManager.default.createDirectory(at: recDir, withIntermediateDirectories: true)
        let recStore = CollaborationStore(directory: recDir, guide: guideURL)
        try recStore.operate(["op": "plan", "goal": "开发前端与后端接口并验证", "codeChange": true, "tierMode": "2"])
        let recRunID = recStore.runs[0].id
        try recStore.operate(["op": "confirm", "id": recRunID])

        var rawTotalChars = 0
        var legacyTotalChars = 0
        var leanTotalChars = 0
        var factsTotal = 0
        var factsKept = 0
        var handoffTotal = 0
        var handoffClean = 0

        for rc in receiptCases {
            let noise = (0..<rc.noisePadding).map { "VERBOSE_BUILD_STEP_\($0): compiling module artifact hash=abcdef0123456789 ok" }.joined(separator: "\n")
            let fullRaw = rc.rawReport + "\n" + noise

            if rc.mode == "handoff" {
                handoffTotal += 1
                // Create a synthetic card in the run to test leanDependencyContext isolation
                let cardObj = CollabCard(id: rc.card, title: rc.card, kind: "work", role: "执行", brief: "test", needs: [], output: "out", target: "")
                try recStore.update(recRunID) { r in
                    r.cards.append(cardObj)
                    let idx = r.cards.count - 1
                    r.cards[idx].handoffMode = "handoff"
                    r.cards[idx].status = "done"
                    r.cards[idx].result = fullRaw
                }
                let ctx = recStore.leanDependencyContext(for: recStore.runs[0], needs: [rc.card])
                let leaked = (rc.mustNotLeak ?? []).contains(where: { ctx.contains($0) })
                if !leaked && ctx.contains("handed_off") {
                    handoffClean += 1
                } else {
                    badCases.append("[Receipt \(rc.id)] Handoff 模式发生上下文泄漏或未标记 handed_off")
                }
                continue
            }

            let brief = recStore.persistFullReportAndBrief(runID: recRunID, cardID: rc.card, rawOutput: fullRaw, evidence: "eval", status: "done")
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let briefJSON = String(data: try enc.encode(brief), encoding: .utf8) ?? ""

            rawTotalChars += fullRaw.count
            legacyTotalChars += min(1600, fullRaw.count)
            leanTotalChars += briefJSON.count

            var missed: [String] = []
            for fact in rc.mustKeep {
                factsTotal += 1
                if briefJSON.contains(fact) {
                    factsKept += 1
                } else {
                    missed.append(fact)
                }
            }
            if !missed.isEmpty {
                badCases.append("[Receipt \(rc.id)] 瘦身回执丢失关键事实：\(missed.joined(separator: "、"))")
            }
        }

        let vsRawReduction = rawTotalChars > 0 ? (1.0 - Double(leanTotalChars) / Double(rawTotalChars)) * 100.0 : 0.0
        let vsLegacyReduction = legacyTotalChars > 0 ? (1.0 - Double(leanTotalChars) / Double(legacyTotalChars)) * 100.0 : 0.0
        let factRetention = factsTotal > 0 ? Double(factsKept) / Double(factsTotal) * 100.0 : 100.0
        let handoffIsolation = handoffTotal > 0 ? Double(handoffClean) / Double(handoffTotal) * 100.0 : 100.0
        let totalElapsedSec = Date().timeIntervalSince(tStart)

        // ============================================================
        // OUTPUT MARKDOWN REPORT & JSON METRICS SNAPSHOT
        // ============================================================
        let nowStr = ISO8601DateFormatter().string(from: Date())
        let badBlock = badCases.isEmpty
            ? "无失败样本（全部 50 条用例达到基线标准）。"
            : badCases.map { "- \($0)" }.joined(separator: "\n")

        let reportMD = """
        # 个人控制台 · 多智能体协同 Offline Eval 评测报告

        - **评测时间**：`\(nowStr)`
        - **总样本数**：`\(tierCases.count + gateCases.count + receiptCases.count)` 条（定档路由 \(tierCases.count) · 0 Token 硬门禁 \(gateCases.count) · 瘦身回执与隔离 \(receiptCases.count)）
        - **总耗时**：`\(String(format: "%.2f", totalElapsedSec))s`（0 次大模型调用，纯确定性离线复现）

        ## 一、核心指标总览

        | 评测维度 | 样本数 | 核心指标 | 实测结果 | 目标红线 | 状态 |
        | --- | ---: | --- | --- | --- | :---: |
        | **三级定档与风控路由** | \(tierCases.count) | 精确匹配率 / 高危漏判率 / 代码审核召回率 | `\(String(format: "%.1f%%", tierAcc))` / `\(String(format: "%.1f%%", highRiskFNR))` / `\(String(format: "%.1f%%", codexRecall))` | ≥90% / 0% / 100% | \(tierAcc >= 90 && highRiskFNR == 0 && codexRecall == 100 ? "✅" : "⚠️") |
        | **0 Token 审核硬门禁** | \(gateCases.count) | 坏交付拦截率 / 好交付误杀率 / 均耗 | `\(String(format: "%.1f%%", gateCatchRate))` (\(gateCaught)/\(gateNegTotal)) / `\(String(format: "%.1f%%", gateFPR))` (\(gateFalsePos)/\(gatePosTotal)) / `\(String(format: "%.1fms", gateAvgMs))` | 100% / 0% / <200ms | \(gateCatchRate == 100 && gateFPR == 0 ? "✅" : "⚠️") |
        | **瘦身回执与上下文治理** | \(receiptCases.count) | 相对原文压降 / 相对旧版1600字压降 / 关键事实保留率 / Handoff零泄漏率 | `-\(String(format: "%.1f%%", vsRawReduction))` / `-\(String(format: "%.1f%%", vsLegacyReduction))` / `\(String(format: "%.1f%%", factRetention))` (\(factsKept)/\(factsTotal)) / `\(String(format: "%.1f%%", handoffIsolation))` | ≥70% / ≥60% / ≥90% / 100% | \(vsRawReduction >= 70 && vsLegacyReduction >= 60 && factRetention >= 90 && handoffIsolation == 100 ? "✅" : "⚠️") |

        ## 二、Bad Case 诊断清单（共 \(badCases.count) 条）

        \(badBlock)
        """

        let reportPath = cwd + "/docs/eval-report.md"
        try reportMD.write(toFile: reportPath, atomically: true, encoding: .utf8)

        let jsonObj: Object = [
            "timestamp": nowStr,
            "totalCases": tierCases.count + gateCases.count + receiptCases.count,
            "elapsedSeconds": round(totalElapsedSec * 100) / 100,
            "tier": ["cases": tierCases.count, "exact": tierExact, "accuracyPct": round(tierAcc * 10) / 10, "highRiskFNRPct": round(highRiskFNR * 10) / 10, "codexRecallPct": round(codexRecall * 10) / 10],
            "gate": ["cases": gateCases.count, "badTotal": gateNegTotal, "badCaught": gateCaught, "catchRatePct": round(gateCatchRate * 10) / 10, "goodTotal": gatePosTotal, "falsePositives": gateFalsePos, "fprPct": round(gateFPR * 10) / 10, "avgMs": round(gateAvgMs * 10) / 10],
            "receipt": ["cases": receiptCases.count, "vsRawReductionPct": round(vsRawReduction * 10) / 10, "vsLegacy1600ReductionPct": round(vsLegacyReduction * 10) / 10, "factsKept": factsKept, "factsTotal": factsTotal, "factRetentionPct": round(factRetention * 10) / 10, "handoffIsolationPct": round(handoffIsolation * 10) / 10],
            "badCases": badCases
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: jsonObj, options: [.prettyPrinted, .sortedKeys])
        try jsonData.write(to: URL(fileURLWithPath: cwd + "/docs/eval-results.json"))

        print(reportMD)
    }
}

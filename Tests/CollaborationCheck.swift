import Foundation
import CryptoKit

typealias Object = [String:Any]
func dict(_ value:Any?) -> Object {value as? Object ?? [:]}
func rows(_ value:Any?) -> [Object] {value as? [Object] ?? []}

final class DeepSeekStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {request.url?.host=="api.deepseek.com"}
    override class func canonicalRequest(for request: URLRequest) -> URLRequest {request}
    override func startLoading() {
        precondition(request.httpMethod=="POST" && request.value(forHTTPHeaderField:"Authorization")=="Bearer fixture")
        let review = request.url?.path == "/fixture-review"
        let answer: Object = review ? ["verdict":"pass","report":"已核验 API 审核回执","missingEvidence":[]]
            : ["result":"示例执行结论","delivery":"示例交付文本"]
        let output=try! JSONSerialization.data(withJSONObject:answer)
        let body=try! JSONSerialization.data(withJSONObject:[
            "id":"mock-completion","choices":[["finish_reason":"stop","message":["content":String(decoding:output,as:UTF8.self)]]],
            "usage":["prompt_tokens":review ? 220 : 100,"completion_tokens":20,"prompt_cache_hit_tokens":review ? 0 : 60]
        ])
        let response=HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:nil)!
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main struct Check {
    static func rejects(_ action:()throws->Void, _ reason:String) {
        do {try action()} catch {return}
        fatalError(reason)
    }

    static func checkWorktreeCLI(in root: URL, guide: URL, tier: Int) async throws {
        let fm = FileManager.default
        let directory = root.appendingPathComponent("patch-e2e-\(tier)", isDirectory: true)
        let repo = directory.appendingPathComponent("repo", isDirectory: true)
        try fm.createDirectory(at: repo, withIntermediateDirectories: true)

        @discardableResult
        func git(_ args: [String], in location: URL) throws -> String {
            let proc = Process()
            let output = Pipe()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            proc.arguments = ["-C", location.path] + args
            proc.standardOutput = output
            try proc.run()
            let bytes = output.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            precondition(proc.terminationStatus == 0, "git \(args) failed")
            return String(decoding: bytes, as: UTF8.self)
        }

        for file in ["committed.txt", "staged.txt", "working.txt", "parallel.txt", ".env"] {
            try Data("base\n".utf8).write(to: repo.appendingPathComponent(file))
        }
        try git(["init", "-q", "-b", "main"], in: repo)
        try git(["config", "user.email", "fixture@example.com"], in: repo)
        try git(["config", "user.name", "Fixture"], in: repo)
        try Data(".hook-ready\n".utf8).write(to: repo.appendingPathComponent(".gitignore"))
        try git(["add", "committed.txt", "staged.txt", "working.txt", "parallel.txt", ".gitignore"], in: repo)
        try git(["commit", "-qm", "fixture base"], in: repo)
        let originalHead = try git(["rev-parse", "HEAD"], in: repo)

        func cli(_ id: String, script: String) throws -> CollaborationStore.CollabExecutor {
            let path = directory.appendingPathComponent(id)
            try Data(("#!/bin/sh\nset -eu\n" + script + "\n").utf8).write(to: path)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path.path)
            return .init(id: id, name: id, kind: "cli", ready: true, canAutoRun: true,
                         cliPath: path.path, apiConfig: nil, strengths: [], statusText: "fixture")
        }

        let worker = try cli("claude", script: #"""
        printf 'committed-result\n' > committed.txt
        printf 'private-fixture\n' > .env
        /usr/bin/git add committed.txt .env
        /usr/bin/git commit -qm 'worker commit'
        printf 'staged-result\n' > staged.txt
        /usr/bin/git add staged.txt
        printf 'working-result  \n' > working.txt
        printf 'untracked-result\n' > ' 新文件.txt'
        printf '%s\n' '{"type":"result","result":"## 简要结论\n完成并交付\n","usage":{"input_tokens":10,"cache_read_input_tokens":80,"cache_creation_input_tokens":10,"output_tokens":20}}'
        """#)
        let parallel = try cli("parallel", script: #"""
        printf 'parallel-result\n' > parallel.txt
        /usr/bin/git add parallel.txt
        /usr/bin/git commit -qm 'parallel commit'
        printf '## 简要结论\n完成并交付\n'
        """#)
        let expectsParallel = tier == 2
        let reviewer = try cli("gemini", script: #"""
        for expected in '+committed-result' '+staged-result' '+untracked-result'; do
            printf '%s\n' "$2" | /usr/bin/grep -Fq -- "$expected"
        done
        """# + (expectsParallel ? #"""

        printf '%s\n' "$2" | /usr/bin/grep -Fq -- '+parallel-result'
        """# : "") + #"""

        printf '%s\n' '{"response":"{\"verdict\":\"pass\",\"report\":\"Fixture verified the reviewed patch content.\",\"missingEvidence\":[]}","stats":{"models":{"gemini-fixture":{"tokens":{"prompt":60,"cached":30,"candidates":10,"total":70}}}}}'
        """#)

        let store = CollaborationStore(directory: directory, guide: guide)
        try store.operate(["op":"plan", "source":"custom", "goal":"修改测试项目的前端和后端",
                           "codeChange":true, "tierMode":String(tier), "repoPath":repo.path])
        let id = store.runs[0].id
        try store.operate(["op":"confirm", "id":id])
        if !expectsParallel {
            try store.configureWorktreeHooks(id, values: ["setupCmd":"touch .hook-ready",
                "verifyCmd":"printf 'verify fixture failed\n' >&2; exit 7"])
        }
        if expectsParallel {
            try store.operate(["op":"finish", "id":id, "card":"contract", "owner":"Fixture Coordinator",
                               "result":"确认文件边界", "evidence":"Fixture plan"])
        }
        let workCards = store.runs[0].cards.filter { $0.kind == "work" }
        precondition(workCards.count == (expectsParallel ? 2 : 1))

        func dispatch(_ card: CollabCard, to cli: CollaborationStore.CollabExecutor) async throws {
            let error: String? = try await withCheckedThrowingContinuation { continuation in
                do {
                    try store.startGenericCLI(id, card: card.id, executor: cli, protectedCredentials: []) {
                        continuation.resume(returning: $0)
                    }
                } catch { continuation.resume(throwing: error) }
            }
            precondition(error == nil, error ?? "")
        }

        try await dispatch(workCards[0], to: worker)
        let delivered = store.runs[0].cards.first { $0.id == workCards[0].id }!
        let wt = URL(fileURLWithPath: delivered.worktree!.path, isDirectory: true)
        let status = try git(["status", "--porcelain", "-z"], in: wt)
        precondition(status.contains("M  staged.txt\0") && status.contains(" M working.txt\0") && status.contains("??  新文件.txt\0"))
        precondition(delivered.status == "done" && delivered.briefReceipt?.patchSHA256 == delivered.dispatches?.last?.worktreePatch?.digest)
        precondition(delivered.dispatches?.last?.tokenUsage?.totalTokens == 120 && delivered.dispatches?.last?.tokenUsage?.promptTokens == 100)
        let stream = try store.taskLog(id, attempt: delivered.dispatches!.last!.id)
        precondition(CollaborationStore.logTail(stream).contains("cache_read_input_tokens"))
        if expectsParallel {
            precondition(store.runs[0].patchDigest == nil && store.runs[0].cards.first { $0.kind == "codex" }?.status == "blocked")
            try await dispatch(workCards[1], to: parallel)
            precondition(store.runs[0].cards.first { $0.id == workCards[1].id }?.dispatches?.last?.tokenUsage == nil)
        } else {
            precondition(store.runs[0].patchDigest == delivered.worktree?.patchSHA256)
        }
        if !expectsParallel {
            precondition(fm.fileExists(atPath: wt.appendingPathComponent(".hook-ready").path))
            let oldHash = store.runs[0].patchDigest!
            let preview = try store.previewReviewDiff(id)
            let rows = rows(preview["rows"])
            let anchors = rows.compactMap { $0["anchor"] as? Object }
            precondition(anchors.contains { $0["file"] as? String == " 新文件.txt" })
            var anchor = dict(rows.first { $0["text"] as? String == "+working-result  " }?["anchor"])
            anchor["comment"] = "返工后保留同一个 Worktree"
            let note = try JSONDecoder().decode(ReviewAnnotation.self, from: JSONSerialization.data(withJSONObject: anchor))
            rejects({ _ = try store.returnReviewAnnotations(id, hash: String(repeating: "0", count: 64), annotations: [note]) },
                    "Stale review diff should never be returned")
            let owners = try store.returnReviewAnnotations(id, hash: oldHash, annotations: [note])
            precondition(owners == [workCards[0].id] && store.runs[0].patchDigest == nil)
            let returned = store.runs[0].cards.first { $0.id == workCards[0].id }!
            precondition(returned.worktree?.path == wt.path && returned.reworkExecutorID == worker.id)
            precondition(returned.dispatches?.last?.reviewAnnotations == [note])
            let sameWorker = try cli("claude", script: #"""
            test -f .hook-ready
            /usr/bin/grep -Fq reviewAnnotations ../../任务单/*.json
            printf 'working-revised\n' > working.txt
            printf '%s\n' '{"type":"result","result":"返工交付完成"}'
            """#)
            let reworkError: String? = try await withCheckedThrowingContinuation { continuation in
                do {
                    _ = try store.dispatchCardAuto(id, card: returned.id, context: .init(executors: { [reviewer, sameWorker] },
                        deepSeekKey: { nil }, customAgents: { [] }, protectedCredentials: { [] },
                        runSnapshot: { _, _ in }, onAsyncUpdate: { continuation.resume(returning: $0) }))
                } catch { continuation.resume(throwing: error) }
            }
            precondition(reworkError == nil, reworkError ?? "")
            precondition(store.runs[0].patchDigest != oldHash)
            precondition(store.runs[0].cards.first { $0.id == returned.id }?.worktree?.path == wt.path)
            func verify() async throws {
                let error: String? = try await withCheckedThrowingContinuation { continuation in
                    do { try store.startWorktreeVerification(id) { continuation.resume(returning: $0) } }
                    catch { continuation.resume(throwing: error) }
                }
                precondition(error == nil, error ?? "")
            }
            precondition(store.preflightReview(store.runs[0])["gatePassed"] as? Bool == false)
            try await verify()
            precondition(store.runs[0].worktreeVerification?.exitCode == 7)
            precondition(store.runs[0].worktreeVerification?.output.contains("fixture failed") == true)
            precondition(store.preflightReview(store.runs[0])["gatePassed"] as? Bool == false)
            try store.configureWorktreeHooks(id, values: ["setupCmd":"touch .hook-ready",
                "verifyCmd":"test -f .hook-ready && grep -q working-revised working.txt && test -f ' 新文件.txt'"])
            try await verify()
            precondition(store.runs[0].worktreeVerification?.exitCode == 0)
            precondition(store.preflightReview(store.runs[0])["gatePassed"] as? Bool == true)
        }
        let run = store.runs[0]
        precondition(run.cards.first { $0.kind == "codex" }?.status == "ready")
        let hash = run.patchDigest!
        let patch = String(decoding: try store.boundPatch(hash), as: UTF8.self)
        precondition(!patch.contains("private-fixture"))
        let beforeApply = try git(["status", "--porcelain"], in: repo)
        precondition(beforeApply == "?? .env\n")
        precondition(store.preflightReview(run)["gitApplyOk"] as? Bool == true)

        let reviewError: String? = try await withCheckedThrowingContinuation { continuation in
            do {
                try store.reviewWithExecutor(id, context: .init(executors: { [reviewer] }, deepSeekKey: { nil },
                    customAgents: { [] }, protectedCredentials: { [] }, runSnapshot: { _, _ in },
                    onAsyncUpdate: { continuation.resume(returning: $0) }))
            } catch { continuation.resume(throwing: error) }
        }
        precondition(reviewError == nil, reviewError ?? "")
        let audit = store.runs[0].cards.first { $0.kind == "codex" }
        precondition(audit?.fingerprint == hash && audit?.dispatches?.last?.tokenUsage?.totalTokens == 70)
        if expectsParallel {
            for card in ["risk", "lead"] {
                try store.operate(["op":"finish", "id":id, "card":card, "owner":"Fixture \(card)",
                                   "result":"已核对", "evidence":"Fixture checked", "verdict":"pass"])
            }
        }
        try store.operate(["op":"accept", "id":id, "evidence":"Fixture verified the approved patch."])
        _ = try store.applyPatchToRepo(id, confirmed: true)
        for (file, expected) in [("committed.txt", "committed-result\n"), ("staged.txt", "staged-result\n"),
                                 ("working.txt", expectsParallel ? "working-result  \n" : "working-revised\n"), (" 新文件.txt", "untracked-result\n"),
                                 ("parallel.txt", expectsParallel ? "parallel-result\n" : "base\n"), (".env", "base\n")] {
            let actual = try String(contentsOf: repo.appendingPathComponent(file), encoding: .utf8)
            precondition(actual == expected, "Unexpected contents of \(file)")
        }
        let appliedHead = try git(["rev-parse", "HEAD"], in: repo)
        precondition(appliedHead == originalHead)
        if !expectsParallel {
            let archiveID = try store.planTask(["goal": "归档清理用例", "codeChange": false, "fixedLevel": 0, "repoPath": repo.path])
            try store.operate(["op": "confirm", "id": archiveID])
            let archived = try store.prepareWorktree(runID: archiveID, cardID: "work")
            try store.operate(["op": "cancel", "id": archiveID])
            let cleaned = store.cleanupArchivedWorktrees()
            precondition(cleaned["worktrees"] as? Int == 2 && cleaned["branches"] as? Int == 1, "\(cleaned)")
            precondition(!fm.fileExists(atPath: archived.path))
            let branches = try git(["branch", "--list", "collab/*"], in: repo)
            precondition(branches.contains(delivered.worktree!.branch) && !branches.contains(archived.branch))
        }
        print("CLI WORKTREE PATCH E2E PASSED (\(workCards.count) worktree(s))")
    }

    static func main() async throws {
        let work=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:work,withIntermediateDirectories:false)
        defer {try? FileManager.default.removeItem(at:work)}
        let guide=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("Web/协同说明书.json")
        let store=CollaborationStore(directory:work,guide:guide)
        try store.operate(["op":"plan","goal":"把示例文件 title.txt 的页面标题改成「测试标题」","acceptance":"只核对这份纯文本差异中 title.txt 首行内容为测试标题。无需浏览器或外部系统验证。","codeChange":true])
        let code=store.runs[0].id
        let codeWorkspace=try store.openWorkspace(code)
        for part in ["资料","工作","交付","任务记录"] {
            precondition(FileManager.default.fileExists(atPath:codeWorkspace.appendingPathComponent(part).path))
        }
        let records=codeWorkspace.appendingPathComponent("任务记录")
        let snapshots=try FileManager.default.contentsOfDirectory(at:records,includingPropertiesForKeys:nil)
        precondition(snapshots.count==1)
        let edit=Data("user copy".utf8)
        try edit.write(to:snapshots[0],options:.atomic)
        rejects({ _ = try store.openWorkspace(code) },"a changed task record was silently overwritten")
        let preserved=try Data(contentsOf:snapshots[0])
        precondition(preserved==edit)
        try FileManager.default.removeItem(at:snapshots[0])
        precondition(store.runs[0].level==0 && store.runs[0].cards.map(\.kind)==["work","codex"])
        try store.operate(["op":"confirm","id":code])
        rejects({try store.checkReview(code)},"review allowed before author delivery")
        try store.operate(["op":"finish","id":code,"card":"work","owner":"作者",
                           "result":"调整了示例标题","evidence":"核对了文本"])
        rejects({try store.operate(["op":"finish","id":code,"card":"codex","owner":"测试",
                                    "result":"通过","evidence":"占位"])}, "audit bypass")
        rejects({try store.operate(["op":"accept","id":code,"evidence":"占位"])}, "acceptance bypass")
        let path=work.appendingPathComponent("title.patch")
        let example="""
        diff --git a/title.txt b/title.txt
        index 63bbf85..f02c0af 100644
        --- a/title.txt
        +++ b/title.txt
        @@ -1 +1 @@
        -标题
        +测试标题
        """
        try (example+"\n").write(to:path,atomically:true,encoding:.utf8)
        try store.attachPatch(code,path:path)
        precondition(store.runs[0].patchDigest?.count==64)
        try store.operate(["op":"plan","source":"host"])
        let snapshot=store.runs[0].id
        try store.operate(["op":"confirm","id":snapshot])
        rejects({try store.operate(["op":"finish","id":snapshot,"card":"host","owner":"测试","evidence":"占位","result":"占位"])}, "snapshot bypass")
        try store.snapshot(snapshot,card:"host",source:["available":true,"fresh":"live","at":"2026-12-11T20:00:00Z",
          "resources":["memory":["percent":25],"disk":["percent":72]]])
        try store.operate(["op":"accept","id":snapshot,"evidence":"验证了测试快照输出"])
        try store.operate(["op":"plan","source":"services"])
        let check=store.runs[0].id
        try store.operate(["op":"confirm","id":check])
        try store.snapshot(check,card:"services",source:["available":true,"fresh":"live","at":"2026-12-11T20:00:00Z",
            "services":[["ActiveState":"active"]]])
        rejects({try store.operate(["op":"finish","id":check,"card":"review0","owner":"独立审核","result":"失败","evidence":"证据","verdict":"changes"])}, "failed review bypass")
        if CommandLine.arguments.contains("--live") {
            let failure:String? = try await withCheckedThrowingContinuation { c in
                do {try store.review(code) { c.resume(returning:$0) }}
                catch {c.resume(throwing:error)}
            }
            if let failure {throw CoordinationError(failure)}
            guard let run=store.runs.first(where:{$0.id==code}),let card=run.cards.last else {fatalError()}
            print("live Codex review status \(card.status), note: \(card.note)")
            if card.status=="done" {
                precondition(card.owner=="Codex 审核会话" && card.fingerprint==run.patchDigest && !card.result.isEmpty)
                try store.operate(["op":"accept","id":code,"evidence":"用示例差异验证审核入口"])
            } else {
                precondition(run.state=="active")
            }
            print("live Codex history \(card.history.count), output characters \(card.result.count)")
        }
        let reloaded=CollaborationStore(directory:work,guide:guide)
        precondition(reloaded.runs.count==3)
        let incompleteCode=try store.guide!.plan(TaskRequest(["goal":"重构任务页", "codeChange":false]))
        precondition(incompleteCode.cards.contains(where:{$0.kind=="codex"}))

        // Old records decode and retain their visible status without a dispatch field.
        let ledger=work.appendingPathComponent("collaboration.json")
        var oldRuns=try JSONSerialization.jsonObject(with:Data(contentsOf:ledger)) as! [Object]
        for i in oldRuns.indices {
            oldRuns[i]["cards"]=rows(oldRuns[i]["cards"]).map { card in
                var copy=card
                copy.removeValue(forKey:"dispatches")
                return copy
            }
        }
        try JSONSerialization.data(withJSONObject:oldRuns).write(to:ledger)
        let migrated=CollaborationStore(directory:work,guide:guide)
        precondition(migrated.runs.count==3 && migrated.runs.contains{$0.state=="done"})
        try migrated.operate(["op":"plan","goal":"修改代码示例","acceptance":"验证执行回执","codeChange":true])
        let runID=migrated.runs[0].id
        let shared=try migrated.openWorkspace(runID)
        precondition(shared != codeWorkspace)
        try migrated.operate(["op":"confirm","id":runID])
        func start(_ shelf:CollaborationStore) throws -> String {
            try shelf.operate(["op":"dispatch","id":runID,"card":"work","owner":"执行人"])
            return shelf.runs[0].cards[0].activeDispatch!.id
        }
        func receipt(_ shelf:CollaborationStore, _ dispatch:String, _ outcome:String="succeeded", _ question:String="哪个文本属于工作范围？") throws {
            var payload:Object=["runId":runID,"taskId":"work","dispatchId":dispatch,"outcome":outcome,
                                "result":outcome=="needs_input" ? question:"返回了指定交付","evidence":"测试记录"]
            if outcome == "succeeded" { payload["usage"] = ["prompt_tokens":50,"completion_tokens":10] }
            try shelf.operate(["op":"receipt","id":runID,"card":"work","dispatch":dispatch,
                               "receipt":String(decoding:try JSONSerialization.data(withJSONObject:payload),as:UTF8.self)])
        }
        let first=try start(migrated)
        rejects({ _ = try start(migrated) },"duplicate dispatch")
        try receipt(migrated,first,"needs_input")
        precondition(migrated.runs[0].cards[0].status=="awaitingDecision")
        rejects({try receipt(migrated,first)},"finished while awaiting decision")
        try migrated.operate(["op":"decision","id":runID,"card":"work","dispatch":first,"evidence":"只改示例文件"])
        try receipt(migrated,first,"needs_input","用哪个版本？")
        try migrated.operate(["op":"decision","id":runID,"card":"work","dispatch":first,"evidence":"当前版本"])
        rejects({try receipt(migrated,first,"needs_input")},"a repeated question erased the decision")
        try migrated.attachEvidence(runID,card:"work",dispatch:first,paths:[path])
        let restarted=CollaborationStore(directory:work,guide:guide)
        let reopenedWorkspace=try restarted.openWorkspace(runID)
        precondition(reopenedWorkspace==shared)
        precondition(restarted.runs[0].cards[0].activeDispatch?.id==first)
        let artifact=restarted.runs[0].cards[0].activeDispatch!.artifacts[0]
        let sharedDelivery=shared.appendingPathComponent("交付/work/"+first+"/"+artifact.digest+"/"+artifact.name)
        let sharedBytes=try Data(contentsOf:sharedDelivery)
        let originalBytes=try Data(contentsOf:path)
        precondition(sharedBytes==originalBytes)
        try restarted.prepareHandoff(runID,card:"work",dispatch:first)
        try edit.write(to:sharedDelivery,options:.atomic)
        rejects({try restarted.prepareHandoff(runID,card:"work",dispatch:first)},"handoff used a changed shared copy")
        try FileManager.default.removeItem(at:sharedDelivery)
        try restarted.prepareHandoff(runID,card:"work",dispatch:first)
        let artifactPath=work.appendingPathComponent("dispatch-artifacts").appendingPathComponent(artifact.digest)
        try Data("损坏的副本".utf8).write(to:artifactPath,options:.atomic)
        rejects({try receipt(restarted,first)},"tampered artifact accepted")
        try Data(contentsOf:path).write(to:artifactPath,options:.atomic)
        try receipt(restarted,first)
        try restarted.attachRecordedPatch(runID,card:"work",dispatch:first,index:0)
        precondition(restarted.runs[0].patchDigest?.count==64)
        try restarted.operate(["op":"return","id":runID,"card":"work","evidence":"需要修订"])
        let next=try start(restarted)
        precondition(next != first && restarted.runs[0].cards[0].dispatches?.first?.status=="returned")
        rejects({try receipt(restarted,first)},"stale receipt accepted")
        rejects({try restarted.attachEvidence(runID,card:"work",dispatch:first,paths:[path])},"stale evidence accepted")
        try receipt(restarted,next)
        precondition(restarted.runs[0].cards[0].dispatches?.last?.tokenUsage?.source == "receipt_usage")
        rejects({try receipt(restarted,next)},"duplicate receipt accepted")
        rejects({try restarted.attachRecordedPatch(runID,card:"work",dispatch:first,index:0)},"previous revision could enter review")
        precondition(CollaborationStore.codexEnvironment(["HOME":"/tmp/test","DEEPSEEK_API_KEY":"fixture"])==["HOME":"/tmp/test"])
        rejects({try CollaborationStore.validateOutgoing("contains fixture-value",credential:"fixture-value")},"configured secret escaped")

        try restarted.operate(["op":"plan","goal":"写个页面标题","codeChange":false])
        let dynamic=restarted.runs[0].id
        try restarted.operate(["op":"confirm","id":dynamic])
        try restarted.operate(["op":"dispatch","id":dynamic,"card":"work","owner":"执行人"])
        let current=restarted.runs[0].cards[0].activeDispatch!.id
        let another=work.appendingPathComponent("another.txt")
        let encoded=work.appendingPathComponent("utf16.txt")
        try example.data(using:.utf16)!.write(to:encoded)
        rejects({try restarted.attachEvidence(dynamic,card:"work",dispatch:current,paths:[encoded])},
                "non-UTF-8 file bypassed text evidence checking")
        try (example.replacingOccurrences(of:"title.txt",with:"another.txt")+"\n").write(to:another,atomically:true,encoding:.utf8)
        try restarted.attachEvidence(dynamic,card:"work",dispatch:current,paths:[path,another])
        precondition(restarted.runs[0].cards.contains{$0.kind=="codex"})
        try restarted.operate(["op":"finish","id":dynamic,"card":"work","owner":"执行人","dispatch":current,
                               "result":"两个文件均已交付","evidence":"模拟测试"])
        try restarted.attachRecordedPatch(dynamic,card:"work",dispatch:current,index:0)
        let allCode=try restarted.reviewInputs(restarted.runs[0])
        precondition(allCode.code.count==2 && allCode.binding.count==64)
        rejects({try restarted.operate(["op":"accept","id":dynamic,"evidence":"未审核"])},"code task bypassed review")
        let oldEvidence=work.appendingPathComponent("old-review-evidence.json")
        let newEvidence=work.appendingPathComponent("new-review-evidence.json")
        try Data("{\"tap\":\"failed\"}".utf8).write(to:oldEvidence)
        try Data("{\"tap\":\"passed\"}".utf8).write(to:newEvidence)
        try restarted.attachReviewSupplement(dynamic,paths:[oldEvidence])
        let oldBinding=try restarted.reviewInputs(restarted.runs[0]).binding
        var rejected=restarted.runs
        let rejectedHash=rejected[0].patchDigest!
        rejected[0].rejectedDigest=rejectedHash
        rejected[0].patchDigest=nil
        rejected[0].patchLabel=nil
        try JSONEncoder().encode(rejected).write(to:restarted.file)
        let reconsidered=CollaborationStore(directory:work,guide:guide)
        rejects({try reconsidered.attachPatch(dynamic,path:path)},"same rejected patch could be silently re-registered")
        rejects({try reconsidered.attachReviewSupplement(dynamic,paths:[oldEvidence],reconsiderRejected:true)},
                "old evidence restarted a rejected review")
        try reconsidered.attachReviewSupplement(dynamic,paths:[oldEvidence,newEvidence],reconsiderRejected:true)
        let pending=reconsidered.runs[0]
        let updatedInputs=try reconsidered.reviewInputs(pending)
        precondition(pending.patchDigest==rejectedHash && pending.rejectedDigest==rejectedHash)
        precondition(pending.cards.first(where:{$0.kind=="codex"})?.status=="ready")
        precondition(updatedInputs.supplement.count==2 && updatedInputs.binding != oldBinding)
        var handedOff=pending
        handedOff.coordinator="Antigravity"
        let auditIndex=try handedOff.index("codex")
        let audit=handedOff.cards[auditIndex].startDispatch(worker:"Codex 审核会话",channel:"codex")
        try handedOff.cards[auditIndex].editDispatch(audit) {
            $0.fingerprint=rejectedHash
            $0.settle("needsEvidence")
        }
        try JSONEncoder().encode([handedOff]).write(to:reconsidered.file)
        let handoffStore=CollaborationStore(directory:work,guide:guide)
        let handoffFolder=try handoffStore.workspaceFolder(dynamic)
        let handoffReceipts=handoffFolder.appendingPathComponent("回执")
        try FileManager.default.createDirectory(at:handoffReceipts,withIntermediateDirectories:false)
        let handoffReport=handoffFolder.appendingPathComponent("资料/风险复核.md")
        let handoffBytes=Data("本地交接记录".utf8)
        try handoffBytes.write(to:handoffReport)
        let handoffHash=SHA256.hash(data:handoffBytes).map{String(format:"%02x",$0)}.joined()
        let handoff=StageHandoff(runId:dynamic,coordinator:"Antigravity",scope:"模拟器阶段验收",
                                 auditId:audit,patchSHA256:rejectedHash,
                                 evidence:[.init(path:"资料/风险复核.md",sha256:handoffHash)])
        try JSONEncoder().encode(handoff).write(to:handoffReceipts.appendingPathComponent("阶段交接.json"))
        precondition(handoffStore.collectCoordinatorReceipts(protectedCredentials:{[]}))
        precondition(!handoffStore.collectCoordinatorReceipts(protectedCredentials:{[]}))
        precondition(handoffStore.runs[0].stageHandoff==handoff &&
                     handoffStore.runs[0].cards[auditIndex].dispatches?.last?.status=="needsEvidence")
        let opened=try handoffStore.openStageEvidence(dynamic,index:0)
        precondition(opened.path==handoffReport.resolvingSymlinksInPath().path)
        try Data("changed".utf8).write(to:handoffReport)
        rejects({ _ = try handoffStore.openStageEvidence(dynamic,index:0)},"changed handoff evidence opened")

        var sampleRun=try store.guide!.plan(TaskRequest(["goal":"写个页面标题","codeChange":false]))
        try sampleRun.confirm("manual")
        let apiFolder=work.appendingPathComponent("mock-provider")
        try FileManager.default.createDirectory(at:apiFolder,withIntermediateDirectories:false)
        let config=URLSessionConfiguration.ephemeral
        config.protocolClasses=[DeepSeekStub.self]
        let apiStore=CollaborationStore(directory:apiFolder,guide:guide,deepSeekSession:URLSession(configuration:config))
        try apiStore.operate(["op":"plan","goal":"写个页面标题","codeChange":false])
        let apiRun=apiStore.runs[0].id
        try apiStore.operate(["op":"confirm","id":apiRun])
        let apiError:String?=try await withCheckedThrowingContinuation { continuation in
            do {try apiStore.startDeepSeek(apiRun,card:"work",material:"测试正文",key:"fixture"){
                continuation.resume(returning:$0)
            }} catch {continuation.resume(throwing:error)}
        }
        precondition(apiError==nil && apiStore.runs[0].state=="active" &&
                     apiStore.runs[0].cards.first(where:{$0.kind=="codex"})?.status=="ready")
        let doneDispatch=apiStore.runs[0].cards[0].dispatches!.last!
        let (attachment,bytes)=try apiStore.exportEvidence(apiRun,card:"work",dispatch:doneDispatch.id,index:0)
        precondition(doneDispatch.status=="delivered" && attachment.digest.count==64 && String(decoding:bytes,as:UTF8.self)=="示例交付文本")
        precondition(doneDispatch.tokenUsage?.totalTokens == 120 && doneDispatch.tokenUsage?.reportedCacheRead == 60)
        let apiReviewerConfig = CustomAgentDispatchConfig(id: "fixture-review", name: "Fixture Review API",
            chatEndpoint: URL(string: "https://api.deepseek.com/fixture-review")!, model: "fixture-review",
            authType: "bearer", headerName: "", extraHeaders: [], secret: "fixture")
        let apiReviewer = CollaborationStore.CollabExecutor(id: "fixture-review", name: "Fixture Review API", kind: "api",
            ready: true, canAutoRun: true, cliPath: nil, apiConfig: apiReviewerConfig, strengths: [], statusText: "fixture")
        let apiReviewError: String? = try await withCheckedThrowingContinuation { continuation in
            do {
                try apiStore.reviewWithExecutor(apiRun, context: .init(executors: { [apiReviewer] }, deepSeekKey: { nil },
                    customAgents: { [] }, protectedCredentials: { [] }, runSnapshot: { _, _ in },
                    onAsyncUpdate: { continuation.resume(returning: $0) }))
            } catch { continuation.resume(throwing: error) }
        }
        let apiAudit = apiStore.runs[0].cards.first { $0.kind == "codex" }
        precondition(apiReviewError == nil && apiAudit?.status == "done" && apiAudit?.dispatches?.last?.tokenUsage?.totalTokens == 240)
        precondition(apiAudit?.dispatches?.last?.tokenUsage?.reportedCacheRead == 0)
        let apiAttempt=try sampleRun.dispatch("work",worker:"DeepSeek Flash",channel:"deepseek")
        let fakeFolder=work.appendingPathComponent("fake-api")
        try FileManager.default.createDirectory(at:fakeFolder,withIntermediateDirectories:false)
        let fixture=CollaborationStore(directory:fakeFolder,guide:guide)
        // A pending synchronous API request is explicitly interrupted on process restart.
        try JSONEncoder().encode([sampleRun]).write(to:fixture.file)
        let recovered=CollaborationStore(directory:fakeFolder,guide:guide)
        precondition(recovered.runs[0].cards[0].dispatches?.last?.status=="interrupted")
        rejects({try recovered.finishDeepSeek(sampleRun.id,card:"work",dispatch:apiAttempt,response:Data())},
                "interrupted API response accepted")

        // Custom API agent dispatch, secret guard and restart recovery.
        final class CustomAgentStub: URLProtocol {
            override class func canInit(with request: URLRequest) -> Bool {request.url?.host=="api.custom-agent.test"}
            override class func canonicalRequest(for request: URLRequest) -> URLRequest {request}
            override func startLoading() {
                precondition(request.httpMethod=="POST" && request.value(forHTTPHeaderField:"Authorization")=="Bearer custom-secret")
                let fenced="```json\n{\"result\":\"自定义 Agent 完成修改\",\"delivery\":\"diff --git a/demo.txt b/demo.txt\\n--- a/demo.txt\\n+++ b/demo.txt\\n@@ -1 +1 @@\\n-old\\n+new\\n\"}\n```"
                let body=try! JSONSerialization.data(withJSONObject:[
                    "id":"custom-resp-1","choices":[["finish_reason":"stop","message":["content":fenced]]]
                ])
                let response=HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:nil)!
                client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
                client?.urlProtocol(self,didLoad:body)
                client?.urlProtocolDidFinishLoading(self)
            }
            override func stopLoading() {}
        }
        let customCfg=URLSessionConfiguration.ephemeral
        customCfg.protocolClasses=[CustomAgentStub.self]
        let customFolder=work.appendingPathComponent("custom-agent-provider")
        try FileManager.default.createDirectory(at:customFolder,withIntermediateDirectories:false)
        let customStore=CollaborationStore(directory:customFolder,guide:guide,deepSeekSession:URLSession(configuration:customCfg))
        try customStore.operate(["op":"plan","goal":"写个页面标题","codeChange":false])
        let customRun=customStore.runs[0].id
        try customStore.operate(["op":"confirm","id":customRun])
        let customWork=customStore.runs[0].cards.first(where:{$0.kind=="work"})!.id
        let target=CustomAgentDispatchConfig(
            id:"agent-qa",name:"OpenRouter",chatEndpoint:URL(string:"https://api.custom-agent.test/v1/chat/completions")!,
            model:"openai/gpt-4o-mini",authType:"bearer",headerName:"",extraHeaders:[],secret:"custom-secret"
        )
        rejects({try customStore.startCustomAgent(customRun,card:customWork,material:"泄露 other-secret-val",target:target,protectedCredentials:["other-secret-val"]){_ in}},
                "custom agent dispatch leaked protected secret")
        let customErr:String?=try await withCheckedThrowingContinuation { continuation in
            do {try customStore.startCustomAgent(customRun,card:customWork,material:"请输出示例 patch",target:target,protectedCredentials:["other-secret-val"]){
                continuation.resume(returning:$0)
            }} catch {continuation.resume(throwing:error)}
        }
        precondition(customErr==nil && customStore.runs[0].cards.first(where:{$0.kind=="codex"})?.status=="ready")
        let customDone=customStore.runs[0].cards.first(where:{$0.id==customWork})!.dispatches!.last!
        let (customFile,customBytes)=try customStore.exportEvidence(customRun,card:customWork,dispatch:customDone.id,index:0)
        precondition(customDone.status=="delivered" && customDone.tokenUsage == nil && customFile.name=="OpenRouter交付.patch" && String(decoding:customBytes,as:UTF8.self).hasPrefix("diff --git "))
        var customPendingRun=try store.guide!.plan(TaskRequest(["goal":"写个页面标题","codeChange":false]))
        try customPendingRun.confirm("manual")
        _ = try customPendingRun.dispatch("work",worker:"OpenRouter (gpt-4o-mini)",channel:"api:agent-qa")
        let customRestartFolder=work.appendingPathComponent("custom-restart")
        try FileManager.default.createDirectory(at:customRestartFolder,withIntermediateDirectories:false)
        let customRestartStore=CollaborationStore(directory:customRestartFolder,guide:guide)
        try JSONEncoder().encode([customPendingRun]).write(to:customRestartStore.file)
        let customRecovered=CollaborationStore(directory:customRestartFolder,guide:guide)
        precondition(customRecovered.runs[0].cards[0].dispatches?.last?.status=="interrupted")

        let coordinatorFolder=work.appendingPathComponent("coordinator")
        try FileManager.default.createDirectory(at:coordinatorFolder,withIntermediateDirectories:false)
        var coordinated=try store.guide!.plan(TaskRequest(["goal":"跨模块代码改造","codeChange":true]))
        try coordinated.confirm("manual")
        coordinated.coordinator="Antigravity"
        let contract=try coordinated.index("contract")
        let ticket=coordinated.cards[contract].startDispatch(worker:"Antigravity",channel:"antigravity-folder")
        coordinated.cards[contract].status="dispatched"
        coordinated.cards[contract].note="等待 Antigravity 从任务文件夹接单。"
        let fixtureStore=CollaborationStore(directory:coordinatorFolder,guide:guide)
        try JSONEncoder().encode([coordinated]).write(to:fixtureStore.file)
        let inbox=CollaborationStore(directory:coordinatorFolder,guide:guide)
        let project=try inbox.workspaceFolder(coordinated.id)
        let receiptFolder=project.appendingPathComponent("回执")
        try FileManager.default.createDirectory(at:receiptFolder,withIntermediateDirectories:false)
        let claim:Object=["runId":coordinated.id,"taskId":"contract","dispatchId":ticket]
        try JSONSerialization.data(withJSONObject:claim).write(to:receiptFolder.appendingPathComponent(ticket+".started.json"))
        precondition(inbox.collectCoordinatorReceipts(protectedCredentials:{[]}))
        var receipt=claim
        receipt["outcome"]="succeeded"
        receipt["result"]="已确认两组职责"
        let finalReceipt=receiptFolder.appendingPathComponent(ticket+".json")
        var stale=receipt
        stale["dispatchId"]=UUID().uuidString
        try JSONSerialization.data(withJSONObject:stale).write(to:finalReceipt)
        _ = inbox.collectCoordinatorReceipts(protectedCredentials:{[]})
        precondition(inbox.runs[0].cards[contract].status=="dispatched")
        try Data("# 分工方案\n".utf8).write(to:project.appendingPathComponent("资料/Antigravity-"+ticket+".md"))
        let coordinatorUsage = #"{"status":"SUCCESS","usage":{"input_tokens":80,"output_tokens":20,"cache_read_tokens":50,"total_tokens":100}}"#
        try Data(coordinatorUsage.utf8).write(to: receiptFolder.appendingPathComponent(ticket + ".stdout.json"))
        try JSONSerialization.data(withJSONObject:receipt).write(to:finalReceipt,options:.atomic)
        precondition(inbox.collectCoordinatorReceipts(protectedCredentials:{[]}))
        precondition(!inbox.collectCoordinatorReceipts(protectedCredentials:{[]}))
        let inboxRestart=CollaborationStore(directory:coordinatorFolder,guide:guide)
        precondition(inboxRestart.runs[0].cards[contract].owner=="Antigravity")
        precondition(inboxRestart.runs[0].cards[contract].dispatches?.last?.tokenUsage?.totalTokens == 100)
        precondition(inboxRestart.runs[0].cards.first(where:{$0.kind=="codex"})?.status=="blocked")

        let miniFolder=work.appendingPathComponent("minimax")
        try FileManager.default.createDirectory(at:miniFolder,withIntermediateDirectories:false)
        let seed=CollaborationStore(directory:miniFolder,guide:guide)
        var miniRun=try store.guide!.plan(TaskRequest(["goal":"把页面标题改成测试标题","codeChange":true]))
        try miniRun.confirm("manual")
        miniRun.coordinator="Antigravity"
        let miniAttempt=try miniRun.dispatch("work",worker:"MiniMax Code",channel:"minimax-folder")
        let miniSource=Data("view { color: #333; }".utf8)
        let miniPath="工作/home.wxss"
        let sourceHash=SHA256.hash(data:miniSource).map{String(format:"%02x",$0)}.joined()
        let inputData=try JSONSerialization.data(withJSONObject:[["path":miniPath,"sha256":sourceHash]],options:[.sortedKeys])
        let inputHash=SHA256.hash(data:inputData).map{String(format:"%02x",$0)}.joined()
        let miniExecution=UUID().uuidString
        try miniRun.cards[0].editDispatch(miniAttempt){$0.fingerprint=inputHash;$0.folderExecutionID=miniExecution}
        try JSONEncoder().encode([miniRun]).write(to:seed.file)
        let mini=CollaborationStore(directory:miniFolder,guide:guide)
        let miniShared=try mini.workspaceFolder(miniRun.id)
        let miniFile=miniShared.appendingPathComponent(miniPath)
        try miniSource.write(to:miniFile)
        let miniOut=miniShared.appendingPathComponent("回执/MiniMax-"+miniAttempt+"-"+miniExecution)
        let miniOrders=miniShared.appendingPathComponent("任务单")
        try FileManager.default.createDirectory(at:miniOut,withIntermediateDirectories:true)
        try FileManager.default.createDirectory(at:miniOrders,withIntermediateDirectories:false)
        let miniIDs=["runId":miniRun.id,"taskId":"work","dispatchId":miniAttempt,"executionId":miniExecution]
        var miniOrder=miniIDs as Object
        miniOrder["worker"]="MiniMax Code";miniOrder["coordinator"]="Antigravity"
        miniOrder["mode"]="frontend-readonly";miniOrder["inputs"]=[miniPath]
        try JSONSerialization.data(withJSONObject:miniOrder).write(to:miniOrders.appendingPathComponent(miniAttempt+".minimax.json"))
        try JSONSerialization.data(withJSONObject:miniIDs).write(to:miniOut.appendingPathComponent("started.json"))
        let miniReceipt=miniIDs.merging(["outcome":"succeeded","result":"核对了样式"],uniquingKeysWith:{_,new in new})
        let miniLog = #"""
        {"type":"turn.completed","usage":{"inputTokens":10,"outputTokens":5,"cacheReadTokens":50,"totalTokens":65}}
        {"type":"exec.completed","result":{"usage":{"inputTokens":10,"outputTokens":5,"cacheReadTokens":50,"totalTokens":65}}}
        """#
        try Data(miniLog.utf8).write(to: miniOut.appendingPathComponent("run.log"))
        try Data("前端只读核对".utf8).write(to:miniOut.appendingPathComponent("report.md"))
        let miniReceiptURL=miniOut.appendingPathComponent("receipt.json")
        var previousReceipt=miniReceipt
        previousReceipt["executionId"]=UUID().uuidString
        try JSONSerialization.data(withJSONObject:previousReceipt).write(to:miniReceiptURL)
        precondition(mini.collectCoordinatorReceipts(protectedCredentials:{[]}))
        precondition(mini.runs[0].cards[0].status=="dispatched")
        try JSONSerialization.data(withJSONObject:miniReceipt).write(to:miniReceiptURL)
        try Data("changed".utf8).write(to:miniFile)
        precondition(mini.collectCoordinatorReceipts(protectedCredentials:{[]}))
        precondition(mini.runs[0].cards[0].status=="dispatched")
        try miniSource.write(to:miniFile)
        precondition(mini.collectCoordinatorReceipts(protectedCredentials:{[]}))
        precondition(mini.runs[0].cards[0].owner=="MiniMax Code")
        precondition(mini.runs[0].cards[0].dispatches?.last?.tokenUsage?.totalTokens == 65)
        precondition(mini.runs[0].cards.first(where:{$0.kind=="codex"})?.status=="ready")
        precondition(!mini.collectCoordinatorReceipts(protectedCredentials:{[]}))
        try mini.update(miniRun.id) { $0.cards[0].dispatches?[0].tokenUsage = nil }
        let recoveredUsage = try mini.syncRealTokenUsage(for: miniRun.id)
        let alreadyRecovered = try mini.syncRealTokenUsage(for: miniRun.id)
        precondition(recoveredUsage == 1 && alreadyRecovered == 0)
        precondition(mini.runs[0].cards[0].dispatches?.first?.tokenUsage?.totalTokens == 65)

        // 1. Hot-reload on external collaboration.json change
        let testRoot=miniFolder.deletingLastPathComponent()
        let hotFolder=testRoot.appendingPathComponent("hotreload",isDirectory:true)
        try FileManager.default.createDirectory(at:hotFolder,withIntermediateDirectories:false)
        let writer=CollaborationStore(directory:hotFolder,guide:guide)
        try writer.operate(["op":"plan","source":"custom","goal":"热刷新测试","codeChange":true,"autopilot":true])
        let reader=CollaborationStore(directory:hotFolder,guide:guide)
        precondition(reader.runs.count==1 && reader.runs[0].autopilot==true)
        precondition(!reader.reloadIfChangedOnDisk())
        let hotID=writer.runs[0].id
        try writer.operate(["op":"confirm","id":hotID])
        // Touch mtime forward to guarantee stamp change even within same second
        try FileManager.default.setAttributes([.modificationDate:Date().addingTimeInterval(2)],ofItemAtPath:writer.file.path)
        precondition(reader.reloadIfChangedOnDisk())
        precondition(reader.runs[0].state=="active")

        // 2. Auto-prepare review + stale SHA-256 preflight block + screenshot attachment
        let workID=reader.runs[0].cards[0].id
        try reader.operate(["op":"finish","id":hotID,"card":workID,"owner":"测试执行人","result":"已完成页面样式调整","evidence":"工作副本已更新"])
        let hotWS=try reader.workspaceFolder(hotID)
        let diffText="diff --git a/app.wxss b/app.wxss\n--- a/app.wxss\n+++ b/app.wxss\n@@ -1 +1 @@\n-page{}\n+page{color:#326448;}\n"
        let diffBytes=Data(diffText.utf8)
        let diffSHA=SHA256.hash(data:diffBytes).map{String(format:"%02x",$0)}.joined()
        let patchFile=hotWS.appendingPathComponent("资料/auto.patch")
        try diffBytes.write(to:patchFile)
        // Write one stale receipt (wrong hash), one matching receipt, and one PNG screenshot
        let staleReceipt=hotWS.appendingPathComponent("资料/旧版回执.json")
        try Data("{\"patchSHA256\":\"\(String(repeating:"0",count:64))\",\"status\":\"passed\"}".utf8).write(to:staleReceipt)
        let freshReceipt=hotWS.appendingPathComponent("资料/同版回归回执.json")
        try Data("{\"patchSHA256\":\"\(diffSHA)\",\"wcc\":0,\"passed\":true}".utf8).write(to:freshReceipt)
        let pngHeader=Data([0x89,0x50,0x4E,0x47,0x0D,0x0A,0x1A,0x0A,0x00,0x00,0x00,0x0D])
        let shotFile=hotWS.appendingPathComponent("资料/preview.png")
        try pngHeader.write(to:shotFile)

        let autoResult=try reader.autoPrepareReview(hotID)
        precondition(autoResult["patchAttached"] as? Bool==true)
        precondition(autoResult["textCount"] as? Int==1)
        precondition(autoResult["imageCount"] as? Int==1)
        precondition((autoResult["skippedStale"] as? [String] ?? []).contains("旧版回执.json"))
        let pfOK=reader.preflightReview(reader.runs[0])
        precondition(pfOK["ready"] as? Bool==true)
        precondition(pfOK["imageEvidenceCount"] as? Int==1)
        let reviewIn=try reader.reviewInputs(reader.runs[0])
        precondition(reviewIn.images.count==1 && reviewIn.supplement.count==1)

        // Manually attaching stale JSON must be caught by preflightReview
        try reader.attachReviewSupplement(hotID,paths:[staleReceipt])
        let pfBad=reader.preflightReview(reader.runs[0])
        precondition(pfBad["ready"] as? Bool==false)
        precondition(!(pfBad["mismatchedFiles"] as? [String] ?? []).isEmpty)

        // 3. Autopilot toggle, explicit tierMode, custom Coordinator/Reviewer & smart autoAssignRun
        let autoFolder=testRoot.appendingPathComponent("autopilot",isDirectory:true)
        try FileManager.default.createDirectory(at:autoFolder,withIntermediateDirectories:false)
        let autoStore=CollaborationStore(directory:autoFolder,guide:guide)
        try autoStore.savePreferences(CollabPreferences(coordinatorId:"claude",reviewerId:"deepseek",defaultAutopilot:true))
        let mockExecutors:[CollaborationStore.CollabExecutor]=[
            .init(id:"claude",name:"Claude Code",kind:"cli",ready:true,canAutoRun:true,cliPath:"/usr/bin/true",apiConfig:nil,strengths:["统筹","前端"],statusText:"ok"),
            .init(id:"deepseek",name:"DeepSeek Flash",kind:"api",ready:true,canAutoRun:true,cliPath:nil,apiConfig:nil,strengths:["后端","独立审核"],statusText:"ok"),
            .init(id:"agent:auto-ollama",name:"Ollama (qwen3)",kind:"api",ready:true,canAutoRun:true,cliPath:nil,apiConfig:nil,strengths:["本地 API"],statusText:"ok")
        ]
        try autoStore.operate(["op":"plan","source":"custom","goal":"开发前端页面与后端接口","codeChange":true,"tierMode":"2"])
        let autoID=autoStore.runs[0].id
        precondition(autoStore.runs[0].level==2)
        try autoStore.autoAssignRun(autoID,executors:mockExecutors)
        precondition(autoStore.runs[0].coordinatorId=="claude" && autoStore.runs[0].coordinator=="Claude Code")
        precondition(autoStore.runs[0].reviewerId=="deepseek" && autoStore.runs[0].reviewerName=="DeepSeek Flash")
        let planCard=autoStore.runs[0].cards.first(where:{$0.kind=="plan"})!
        precondition(planCard.assignedAgent=="claude")
        let reviewCard=autoStore.runs[0].cards.first(where:{$0.kind=="codex"})!
        precondition(reviewCard.assignedAgent=="deepseek")
        let workCards=autoStore.runs[0].cards.filter{$0.kind=="work"}
        precondition(workCards.count>=2 && workCards.allSatisfy{$0.assignedAgent != nil})
        precondition(Set(workCards.compactMap(\.assignedAgent)).count>=2)
        try autoStore.assignCard(autoID,card:workCards[0].id,agentId:"agent:auto-ollama",agentName:"Ollama (qwen3)")
        precondition(autoStore.runs[0].cards.first(where:{$0.id==workCards[0].id})?.assignedAgent=="agent:auto-ollama")
        try autoStore.setAutopilot(autoID,enabled:true)
        precondition(autoStore.runs[0].autopilot==true)
        let stepMsg=try autoStore.autoStep(autoID,context:CollaborationStore.AutopilotContext(
            executors:{mockExecutors},deepSeekKey:{nil},customAgents:{[]},protectedCredentials:{[]},
            runSnapshot:{_,_ in},onAsyncUpdate:{_ in}
        ))
        precondition(stepMsg.contains("自动确认") && autoStore.runs[0].state=="active")

        // 4. Knowledge base attachment & retrieval into workspace
        try autoStore.attachKnowledgeReference(
            autoID,
            markdown: "# 本机知识库 Skill 与代码规范参考\n\n## 【Skill/规范】前端规范\n- 严格保持数据结构不变",
            refs: ["skills/前端 skill/C-001-Web页面基础.md", "编程/C-029-代码审查.md"],
            skillCount: 2,
            rootPath: "/tmp/kb"
        )
        precondition(autoStore.runs[0].knowledgeRefs?.count==2 && autoStore.runs[0].knowledgeSkillCount==2)
        let kbText=autoStore.knowledgeReferenceText(for:autoID)
        precondition(kbText.contains("严格保持数据结构不变"))
        let kbFile=try autoStore.openKnowledgeReference(autoID)
        precondition(FileManager.default.fileExists(atPath:kbFile.path))

        // 5. Orca-style git worktree isolation + APFS shared cache + Orchestration vs Handoff lean receipts
        let repoDir=work.appendingPathComponent("demo-repo",isDirectory:true)
        try FileManager.default.createDirectory(at:repoDir,withIntermediateDirectories:true)
        func runGit(_ args:[String]) {
            let p=Process()
            p.executableURL=URL(fileURLWithPath:"/usr/bin/git")
            p.arguments=["-C",repoDir.path]+args
            try! p.run(); p.waitUntilExit()
            precondition(p.terminationStatus==0,"git \(args.joined(separator:" ")) failed")
        }
        runGit(["init"])
        runGit(["config","user.email","test@example.com"])
        runGit(["config","user.name","Test"])
        try "hello v1\n".write(to:repoDir.appendingPathComponent("app.txt"),atomically:true,encoding:.utf8)
        runGit(["add","app.txt"])
        runGit(["commit","-m","init"])
        // Seed gitignored-style local cache & .env
        let nmDir=repoDir.appendingPathComponent("node_modules/pkg",isDirectory:true)
        try FileManager.default.createDirectory(at:nmDir,withIntermediateDirectories:true)
        try "cached".write(to:nmDir.appendingPathComponent("index.js"),atomically:true,encoding:.utf8)
        try "PORT=3000\n".write(to:repoDir.appendingPathComponent(".env"),atomically:true,encoding:.utf8)

        try autoStore.operate(["op":"plan","source":"custom","goal":"开发前端与后端并隔离验证","codeChange":true,"tierMode":"2",
                               "repoPath":repoDir.path,"sharedDirs":"node_modules, .cache","handoffMode":"orchestrate"])
        let wtRunID=autoStore.runs[0].id
        try autoStore.operate(["op":"confirm","id":wtRunID])
        let wtWorkCards=autoStore.runs[0].cards.filter{$0.kind=="work"}
        precondition(wtWorkCards.count>=2)

        // Prepare isolated worktree for first work card and verify APFS-cloned cache & .env
        let wt=try autoStore.prepareWorktree(runID:wtRunID,cardID:wtWorkCards[0].id)
        precondition(wt.branch.hasPrefix("collab/"))
        precondition(wt.sharedLinked.contains("node_modules"))
        precondition(wt.includedFiles.contains(".env"))
        precondition(FileManager.default.fileExists(atPath:wt.path+"/node_modules/pkg/index.js"))
        precondition(FileManager.default.fileExists(atPath:wt.path+"/.env"))

        // A committed worktree change can be exported while the original repo stays at its base.
        try "hello v2 from worktree\n".write(to:URL(fileURLWithPath:wt.path).appendingPathComponent("app.txt"),atomically:true,encoding:.utf8)
        runGit(["-C", wt.path, "commit", "-qam", "worktree delivery"])
        let origContent=try String(contentsOf:repoDir.appendingPathComponent("app.txt"),encoding:.utf8)
        precondition(origContent=="hello v1\n")

        // Auto-extract patch & verify SHA-256 recorded on worktree
        let extracted=try autoStore.extractWorktreePatch(runID:wtRunID,cardID:wtWorkCards[0].id,bindToRun:false)
        precondition(extracted.sha256.count==64 && extracted.size>0)
        precondition(FileManager.default.fileExists(atPath:extracted.patchURL.path))
        precondition(autoStore.runs[0].cards.first(where:{$0.id==wtWorkCards[0].id})?.worktree?.patchSHA256==extracted.sha256)

        // Orchestration lean receipt: full report on disk, compact JSON for downstream
        let longBody="# 详细执行报告\n\n## 简要结论\n已完成前端视觉与接口联调，8/8 pass。\n\n" + String(repeating:"冗余日志行\n",count:120) + "\nP2 风险：按钮触控热区后续可扩大。"
        let brief=autoStore.persistFullReportAndBrief(runID:wtRunID,cardID:wtWorkCards[0].id,rawOutput:longBody,evidence:"worktree 实测",status:"done")
        precondition(brief.fullReport != nil && brief.summary.count<=240 && brief.patchSHA256==extracted.sha256)
        let wsDir=try autoStore.workspaceFolder(wtRunID)
        precondition(FileManager.default.fileExists(atPath:wsDir.appendingPathComponent(brief.fullReport!).path))

        // Finish contract first so work cards become ready, then test Handoff (--no-parent) isolation
        try autoStore.operate(["op":"finish","id":wtRunID,"card":"contract","owner":"总管","result":"约定完成","evidence":"契约"])
        try autoStore.update(wtRunID) { r in
            let i = try r.index(wtWorkCards[0].id)
            r.cards[i].briefReceipt = brief
            try r.finish(wtWorkCards[0].id, owner: "WorkerA", result: brief.summary, evidence: "worktree", dispatch: nil)
        }
        try autoStore.handoffCard(wtRunID, card: wtWorkCards[1].id, owner: "独立工程师")
        let refreshedRun=autoStore.runs.first(where:{$0.id==wtRunID})!
        let handoffCardState=refreshedRun.cards.first(where:{$0.id==wtWorkCards[1].id})!
        precondition(handoffCardState.isHandoffOnly && handoffCardState.status=="done" && handoffCardState.briefReceipt?.status=="handed_off")
        precondition(handoffCardState.worktree != nil)

        // Review preparation can recover a committed patch from a worktree with a legacy delivery record.
        let preparedReview = try autoStore.autoPrepareReview(wtRunID)
        precondition(autoStore.runs.first(where:{$0.id==wtRunID})?.patchDigest==extracted.sha256,
                     preparedReview["message"] as? String ?? "Review preparation bound different patch bytes.")

        // Lean dependency context must stay tiny (< 1200 chars), include brief JSON for orchestrated card, and isolate handoff card
        let depCtx=autoStore.leanDependencyContext(for:refreshedRun,needs:[wtWorkCards[0].id, wtWorkCards[1].id])
        precondition(depCtx.count < 1500)
        precondition(depCtx.contains("handed_off") && !depCtx.contains("冗余日志行"))

        // 6. Zero-token hard gate (including git apply --check) & Prompt Cache TTL monitor
        let gateRun=autoStore.runs.first(where:{$0.id==wtRunID})!
        let pf=autoStore.preflightReview(gateRun)
        precondition(pf["gatePassed"] as? Bool==true && pf["gitApplyOk"] as? Bool==true)
        precondition((pf["checks"] as? [Object])?.count==4)

        let freshCache=autoStore.cacheHealth(for:gateRun,now:Date())
        precondition(freshCache["expired"] as? Bool==false && freshCache["level"] as? String=="fresh")
        let expiredCache=autoStore.cacheHealth(for:gateRun,now:Date().addingTimeInterval(600))
        precondition(expiredCache["expired"] as? Bool==true && expiredCache["level"] as? String=="expired")

        // 7. Safe post-acceptance patch apply to original repo (strictly gated until state == "done" & confirmed == true)
        let prePreview=autoStore.previewApplyPatchToRepo(wtRunID)
        precondition(prePreview["canApply"] as? Bool==false)
        rejects({ _ = try autoStore.applyPatchToRepo(wtRunID, confirmed: true) }, "apply allowed before acceptance")

        try autoStore.update(wtRunID) { r in
            for idx in r.cards.indices where r.cards[idx].status != "done" {
                r.cards[idx].status = "done"
                r.cards[idx].owner = "独立验收"
                r.cards[idx].result = "通过"
                r.cards[idx].evidence = "测试通过"
                if r.cards[idx].kind == "codex" { r.cards[idx].fingerprint = extracted.sha256 }
            }
            r.state = "done"
        }
        let postPreview=autoStore.previewApplyPatchToRepo(wtRunID)
        precondition(postPreview["canApply"] as? Bool==true && !(postPreview["stat"] as? String ?? "").isEmpty)
        rejects({ _ = try autoStore.applyPatchToRepo(wtRunID, confirmed: false) }, "apply allowed without confirmation")

        _ = try autoStore.applyPatchToRepo(wtRunID, confirmed: true)
        let appliedContent=try String(contentsOf:repoDir.appendingPathComponent("app.txt"),encoding:.utf8)
        precondition(appliedContent=="hello v2 from worktree\n")
        rejects({ _ = try autoStore.applyPatchToRepo(wtRunID, confirmed: true) }, "duplicate patch apply allowed")

        // 8. Real API & CLI token usage telemetry parsing and aggregation
        let apiPayload: Object = [
            "model": "deepseek-chat",
            "usage": [
                "prompt_tokens": 10000,
                "completion_tokens": 800,
                "total_tokens": 10800,
                "prompt_cache_hit_tokens": 8500,
                "prompt_cache_miss_tokens": 1500
            ]
        ]
        let parsedAPI = CollaborationStore.parseOpenAIUsage(apiPayload)!
        precondition(parsedAPI.source == "api_response" && parsedAPI.inputTokens == 1500 && parsedAPI.cacheReadTokens == 8500
                     && parsedAPI.outputTokens == 800 && parsedAPI.totalTokens == 10800)
        let codexEvents = #"""
        {"type":"item.completed","item":{"text":"Model's example","usage":{"input_tokens":9000,"output_tokens":9000}}}
        {"type":"turn.completed","usage":{"input_tokens":200,"cached_input_tokens":100,"output_tokens":5}}
        """#
        let codexUsage = CollaborationStore.parseCLITokenUsage(codexEvents, executorID: "codex", model: "fixture")
        precondition(codexUsage?.totalTokens == 205 && codexUsage?.reportedCacheRead == 100)
        precondition(CollaborationStore.parseCLITokenUsage("tokens used\n12,345", executorID: "codex", model: "fixture") == nil)
        let missingCache = CollaborationStore.parseOpenAIUsage(["usage":["prompt_tokens":100,"completion_tokens":4]])!
        precondition(missingCache.totalTokens == 104 && missingCache.reportedCacheRead == nil)

        try autoStore.update(wtRunID) { r in
            var measured = CollabDispatch(worker: "DeepSeek", channel: "deepseek")
            measured.tokenUsage = parsedAPI
            var estimated = CollabDispatch(worker: "Legacy", channel: "cli")
            estimated.tokenUsage = CollabTokenUsage(inputTokens: 900000, cacheReadTokens: 0, outputTokens: 100,
                                                   totalTokens: 900100, source: "estimated", model: nil, recordedAt: "2099-01-01T00:00:00Z")
            r.cards[0].dispatches = [measured, estimated]
        }
        let ledgerRun = autoStore.runs.first { $0.id == wtRunID }!
        let agg = ledgerRun.aggregatedTokenUsage()
        precondition(agg["measuredCalls"] as? Int == 1 && agg["totalTokens"] as? Int == 10800)
        precondition(agg["cacheReadTokens"] as? Int == 8500 && agg["cacheHitRatePct"] as? Double == 85.0)
        let record = rows(autoStore.payload["runs"]).first { $0["id"] as? String == wtRunID }!
        let card = rows(record["cards"])[0]
        precondition(dict(card["tokenUsage"])["uncollectedCalls"] as? Int == 1)
        precondition(rows(card["dispatches"])[1]["tokenUsage"] == nil)
        let estimatedTTL = autoStore.cacheHealth(for: ledgerRun)
        precondition(estimatedTTL["ttlSource"] as? String == "usage_timestamp" && estimatedTTL["lastActiveAt"] as? String == parsedAPI.recordedAt)

        // Clean up worktrees safely
        let cleanedCount=try autoStore.cleanupWorktrees(runID:wtRunID)
        precondition(cleanedCount==2)
        precondition(!FileManager.default.fileExists(atPath:wt.path))
        try await checkWorktreeCLI(in: work, guide: guide, tier: 0)
        try await checkWorktreeCLI(in: work, guide: guide, tier: 2)
        print("COORDINATION CHECKS PASSED")
    }
}

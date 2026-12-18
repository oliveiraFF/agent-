import Foundation

// 只读扫描本地 Markdown 知识库。不写回、不改动库内任何文件。
// 扫描正式 Wiki；测试使用临时知识库目录。
final class KnowledgeBase {
    static let maxFiles=500
    static let maxFileBytes=256*1024
    static let maxBodyCharacters=120_000
    static let maxTotalCharacters=5_000_000

    var customRootPath: String = ""

    var root:URL? {
        if let value=ProcessInfo.processInfo.environment["KB_DIR"],!value.isEmpty {
            return URL(fileURLWithPath:(value as NSString).expandingTildeInPath,isDirectory:true).appendingPathComponent("03_Wiki",isDirectory:true)
        }
        let trimmed = customRootPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let candidate = URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath, isDirectory: true)
            let wiki = candidate.appendingPathComponent("03_Wiki", isDirectory: true)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: wiki.path, isDirectory: &isDir), isDir.boolValue {
                return wiki
            }
            return candidate
        }
        return nil
    }

    struct RetrievalResult {
        let rootPath: String
        let totalNotes: Int
        let refs: [String]
        let skillCount: Int
        let markdown: String
    }

    func retrieveForTask(goal: String, scope: String = "", acceptance: String = "", maxDocs: Int = 8, maxChars: Int = 14_000) -> RetrievalResult {
        let built = build()
        let rootPath = built["root"] as? String ?? ""
        let allNotes = built["notes"] as? [Object] ?? []
        guard !allNotes.isEmpty else {
            return RetrievalResult(rootPath: rootPath, totalNotes: 0, refs: [], skillCount: 0, markdown: "")
        }

        let queryText = (goal + " " + scope + " " + acceptance).lowercased()
        let isFrontend = ["前端","页面","界面","视觉","样式","小程序","wxss","wxml","html","css","ui","布局","组件","列表","按钮","配色","web","vue","react"].contains(where: queryText.contains)
        let isBackend = ["后端","接口","数据","数据库","sql","持久化","缓存","api","服务","脚本","python","swift","节点","容器","备份"].contains(where: queryText.contains)
        let isAI = ["ai","智能体","agent","知识库","提示词","模型","协同","rag","问答","向量","skill","生图"].contains(where: queryText.contains)
        let isWriting = ["写作","文章","提纲","文档","文案","报告","标题"].contains(where: queryText.contains)

        // Extract meaningful keywords (Latin words >= 2 chars + Chinese 2-char bigrams)
        var keywords = Set<String>()
        if let regex = try? NSRegularExpression(pattern: "[a-z0-9_\\-]{2,24}") {
            let ns = queryText as NSString
            for m in regex.matches(in: queryText, range: NSRange(location: 0, length: ns.length)) {
                keywords.insert(ns.substring(with: m.range))
            }
        }
        let hanChars = queryText.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.map { String($0) }
        if hanChars.count >= 2 {
            for idx in 0..<(hanChars.count - 1) {
                keywords.insert(hanChars[idx] + hanChars[idx + 1])
            }
        }

        struct ScoredNote {
            let path: String
            let title: String
            let dir: String
            let body: String
            let isSkillOrNorm: Bool
            let score: Int
        }

        let normKeywords = ["规范","标准","代码审查","单元测试","接口设计","原则","红线","清单","模板","母版","practice","实践","基础","readme"]
        var scored = [ScoredNote]()
        for note in allNotes {
            let path = note["path"] as? String ?? ""
            let title = note["title"] as? String ?? ""
            let dir = note["dir"] as? String ?? ""
            let folder = note["folder"] as? String ?? ""
            let tags = (note["tags"] as? [String] ?? []).joined(separator: " ")
            let why = note["why"] as? String ?? ""
            let body = note["body"] as? String ?? ""
            if path.hasPrefix("indexes/") { continue }

            let lowerPath = path.lowercased()
            let lowerMeta = (path + " " + title + " " + folder + " " + tags + " " + why).lowercased()
            let lowerBody = String(body.prefix(4000)).lowercased()

            let isSkill = lowerPath.hasPrefix("skills/") || lowerMeta.contains("skill") || lowerMeta.contains("技能")
            let isNorm = normKeywords.contains(where: lowerMeta.contains)
            var score = 0

            // Always give skills & core engineering norms strong priority, tuned to task domain
            if isSkill {
                score += 24
                if isFrontend && (lowerPath.contains("前端") || lowerMeta.contains("web") || lowerMeta.contains("页面")) { score += 45 }
                if isBackend && (lowerPath.contains("后端") || lowerMeta.contains("数据") || lowerMeta.contains("持久化")) { score += 45 }
                if isAI && (lowerPath.contains("ai") || lowerMeta.contains("问答") || lowerMeta.contains("知识")) { score += 45 }
            }
            if isNorm {
                score += 14
                if lowerMeta.contains("代码审查") || lowerMeta.contains("单元测试") { score += 16 }
                if isBackend && lowerMeta.contains("接口设计") { score += 22 }
                if isFrontend && (lowerMeta.contains("javascript") || lowerMeta.contains("web")) { score += 18 }
                if isWriting && lowerPath.hasPrefix("写作/") { score += 20 }
            }

            // Keyword relevance scoring
            var metaHits = 0, bodyHits = 0
            for kw in keywords {
                if lowerMeta.contains(kw) { metaHits += 1 }
                else if lowerBody.contains(kw) { bodyHits += 1 }
            }
            score += min(metaHits, 10) * 10 + min(bodyHits, 12) * 3

            if score >= 14 {
                scored.append(ScoredNote(path: path, title: title, dir: dir, body: body, isSkillOrNorm: isSkill || isNorm, score: score))
            }
        }

        scored.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            if a.isSkillOrNorm != b.isSkillOrNorm { return a.isSkillOrNorm }
            return a.path < b.path
        }

        let selected = Array(scored.prefix(maxDocs))
        guard !selected.isEmpty else {
            return RetrievalResult(rootPath: rootPath, totalNotes: allNotes.count, refs: [], skillCount: 0, markdown: "")
        }

        let perDocLimit = max(900, (maxChars - 900) / max(1, selected.count))
        var lines = [
            "# 本机知识库 Skill 与代码规范参考（只读自动摘录）",
            "",
            "- 知识库来源：`\(rootPath)`（共扫描 \(allNotes.count) 篇，自动命中 \(selected.count) 篇）",
            "- 要求：执行、拆解与审核均须优先遵循下列用户个人 Skill、代码规范与工程实践；仅作参考规范，不改动知识库原文件。",
            ""
        ]
        var totalChars = lines.joined(separator: "\n").count
        var refs = [String]()
        var skillCount = 0

        for item in selected {
            let badge = item.isSkillOrNorm ? "【Skill/规范】" : "【相关笔记】"
            let cleanBody = item.body.trimmingCharacters(in: .whitespacesAndNewlines)
            let excerpt = cleanBody.count > perDocLimit ? String(cleanBody.prefix(perDocLimit)) + "\n…（已按上下文预算截断）" : cleanBody
            let block = "## \(badge) \(item.title)\n- 路径：`\(item.path)`\n\n\(excerpt)\n"
            if totalChars + block.count > maxChars && !refs.isEmpty { break }
            lines.append(block)
            totalChars += block.count
            refs.append(item.path)
            if item.isSkillOrNorm { skillCount += 1 }
        }

        return RetrievalResult(rootPath: rootPath, totalNotes: allNotes.count, refs: refs, skillCount: skillCount, markdown: lines.joined(separator: "\n"))
    }

    func scan(_ done:@escaping (Object)->Void) {
        DispatchQueue.global(qos:.utility).async {
            let result=self.build()
            DispatchQueue.main.async { done(result) }
        }
    }

    private func iso(_ date:Date)->String { ISO8601DateFormatter().string(from:date) }

    private func build()->Object {
        let fm=FileManager.default, at=iso(Date())
        guard let base=root else { return ["state":"unconfigured","root":"","at":at,"notes":[]] }
        var isDirectory:ObjCBool=false
        guard fm.fileExists(atPath:base.path,isDirectory:&isDirectory),isDirectory.boolValue else {
            return ["state":"missing","root":base.path,"at":at,"notes":[]]
        }
        let keys:[URLResourceKey]=[.isDirectoryKey,.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey,.contentModificationDateKey]
        guard let walk=fm.enumerator(at:base,includingPropertiesForKeys:keys,options:[.skipsHiddenFiles,.skipsPackageDescendants],
                                     errorHandler:{_,_ in true}) else {
            return ["state":"error","root":base.path,"at":at,"notes":[],"message":"无法读取目录"]
        }
        let prefix=base.path.hasSuffix("/") ? base.path : base.path+"/"
        var notes:[Object]=[], total=0, skipped=0, oversized=0
        for case let url as URL in walk {
            if notes.count>=Self.maxFiles {skipped+=1;continue}
            let values=try? url.resourceValues(forKeys:Set(keys))
            if values?.isDirectory==true {
                if ["node_modules",".trash","_meta","_ops"].contains(url.lastPathComponent) {walk.skipDescendants()}
                continue
            }
            guard values?.isRegularFile == true, values?.isSymbolicLink != true, url.pathExtension.lowercased()=="md" else {continue}
            let size=values?.fileSize ?? 0
            guard size<=Self.maxFileBytes else {oversized+=1;continue}
            guard total<Self.maxTotalCharacters,
                  let text=try? String(contentsOf:url,encoding:.utf8) else {skipped+=1;continue}
            total+=text.count
            let path=url.path.hasPrefix(prefix) ? String(url.path.dropFirst(prefix.count)) : url.lastPathComponent
            let parent=(path as NSString).deletingLastPathComponent
            let dir=parent.isEmpty ? "根目录" : parent.components(separatedBy:"/")[0]
            notes.append(parse(text,path:path,folder:parent,dir:dir,mtime:values?.contentModificationDate ?? Date()))
        }
        notes.sort { a,b in
            let da=a["date"] as? String ?? "", db=b["date"] as? String ?? ""
            return da==db ? (a["path"] as? String ?? "")<(b["path"] as? String ?? "") : da>db
        }
        var out:Object=["state":notes.isEmpty ? "empty" : "ok","root":base.path,"at":at,
                        "notes":notes,"skipped":skipped,"oversized":oversized]
        if total>=Self.maxTotalCharacters {out["truncated"]=true}
        return out
    }

    private func parse(_ text:String,path:String,folder:String,dir:String,mtime:Date)->Object {
        var body=text, meta:[String:String]=[:]
        let lines=text.split(separator:"\n",omittingEmptySubsequences:false)
        if lines.count>2, String(lines[0]).trimmingCharacters(in:.whitespaces)=="---" {
            for i in 1..<lines.count {
                let raw=String(lines[i]).trimmingCharacters(in:.whitespaces)
                if raw=="---" {
                    body=lines[(i+1)...].joined(separator:"\n")
                    break
                }
                guard let colon=raw.firstIndex(of:":") else {continue}
                let key=String(raw[raw.startIndex..<colon]).trimmingCharacters(in:.whitespaces).lowercased()
                var value=String(raw[raw.index(after:colon)...]).trimmingCharacters(in:.whitespaces)
                value=value.trimmingCharacters(in:CharacterSet(charactersIn:"\"'"))
                if !key.isEmpty {meta[key]=value}
            }
        }
        var title=meta["title"] ?? ""
        if title.isEmpty {
            for line in body.split(separator:"\n",omittingEmptySubsequences:false).prefix(12) where line.hasPrefix("# ") {
                title=String(line.dropFirst(2)).trimmingCharacters(in:.whitespaces)
                break
            }
        }
        if title.isEmpty {title=(path as NSString).lastPathComponent.replacingOccurrences(of:".md",with:"")}
        let tags=(meta["tags"] ?? "")
            .replacingOccurrences(of:"[",with:"").replacingOccurrences(of:"]",with:"")
            .split(whereSeparator:{$0==","||$0=="，"})
            .map{$0.trimmingCharacters(in:.whitespaces)}
            .filter{!$0.isEmpty && $0.count<40}
        let date=meta["date"] ?? meta["saved"] ?? meta["created"] ?? iso(mtime)
        let why=meta["why"] ?? meta["purpose"] ?? meta["reason"] ?? ""
        if body.count>Self.maxBodyCharacters {body=String(body.prefix(Self.maxBodyCharacters))+"\n\n（正文过长，已截断）"}
        return ["path":path,"dir":dir,"folder":folder,"title":title,"tags":tags,
                "date":date,"why":why,"body":body,"mtime":iso(mtime),"status":meta["status"] ?? ""]
    }
}

import Foundation

// Automatic account quota collection. Tokens are read from this Mac, used for
// one read-only request and never stored, logged or sent to the web view.
private func uDict(_ any:Any?) -> [String:Any] { any as? [String:Any] ?? [:] }
private func uRows(_ any:Any?) -> [[String:Any]] { any as? [[String:Any]] ?? [] }
private func uOpt(_ value:Double?) -> Any { value.map { $0 as Any } ?? NSNull() }
private func uNum(_ any:Any?) -> Double? {
    if let n=any as? NSNumber { return n.doubleValue }
    if let d=any as? Double { return d }
    if let i=any as? Int { return Double(i) }
    if let s=any as? String { return Double(s) }
    return nil
}
private func uDate(_ any:Any?) -> Date? {
    if let n=uNum(any) { return Date(timeIntervalSince1970:n>4_000_000_000 ? n/1000 : n) }
    guard let s=any as? String, !s.isEmpty else { return nil }
    let f=ISO8601DateFormatter()
    f.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
    if let d=f.date(from:s) { return d }
    f.formatOptions=[.withInternetDateTime]
    return f.date(from:s)
}
private func uISO(_ date:Date) -> String {
    let f=ISO8601DateFormatter();f.formatOptions=[.withInternetDateTime];return f.string(from:date)
}
private func uRound(_ value:Double) -> Double { (value*10).rounded()/10 }

final class UsageCenter {
    private let storeURL:URL
    private let secretURL:URL
    private let lifeScript:URL?
    private let queue=DispatchQueue(label:"org.agentconsole.desktop.usage")
    private let session:URLSession
    private let fixture:[String:Any]?
    private var aliases:[String:String]=[:]
    private var samples:[String:[[String:Any]]]=[:]
    private var customAgents:[[String:Any]]=[]
    private var lastAccounts:[[String:Any]]=[]
    private var lastProviders:[[String:Any]]=[]
    private var lastAt:String?
    private var refreshing=false
    private var localScanEnabled=false

    init(folder:URL,lifeScript:URL?) {
        self.lifeScript=lifeScript
        storeURL=folder.appendingPathComponent("usage.json")
        secretURL=folder.appendingPathComponent("secrets.json")
        let c=URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest=10
        c.timeoutIntervalForResource=20
        c.httpShouldSetCookies=false
        c.urlCache=nil
        session=URLSession(configuration:c,delegate:NoRedirect(),delegateQueue:nil)
        if let path=ProcessInfo.processInfo.environment["CONSOLE_USAGE_FIXTURE"],
           let data=try? Data(contentsOf:URL(fileURLWithPath:path)),
           let obj=try? JSONSerialization.jsonObject(with:data) as? [String:Any] {
            fixture=obj
        } else { fixture=nil }
        load()
    }

    func cached() -> [String:Any] {
        if let fixture=fixture { return fixturePayload(fixture) }
        return queue.sync { payload(accounts:lastAccounts,providers:lastProviders,at:lastAt) }
    }

    private func fixturePayload(_ fixture:[String:Any]) -> [String:Any] {
        let accounts=uRows(fixture["accounts"]).map{ account -> [String:Any] in
            var row=account
            if row["history"] == nil { row["history"]=["h24":[],"d7":[]] }
            return row
        }
        return ["at":fixture["at"] as? String ?? uISO(Date()),"accounts":accounts,"providers":uRows(fixture["providers"]),"agents":sanitizedAgents(),"fixture":true]
    }

    var localAccountsEnabled:Bool {
        queue.sync { localScanEnabled }
    }

    func enableLocalAccounts() {
        queue.sync {
            localScanEnabled=true
            save()
        }
    }

    func refresh(_ done:@escaping ([String:Any])->Void) {
        queue.async {
            if self.refreshing { let value=self.payload(accounts:self.lastAccounts,providers:self.lastProviders,at:self.lastAt);DispatchQueue.main.async{done(value)};return }
            self.refreshing=true
            if let fixture=self.fixture {
                self.refreshing=false
                let value=self.fixturePayload(fixture)
                DispatchQueue.main.async{done(value)}
                return
            }
            let group=DispatchGroup(),lock=NSLock()
            var collected:[[String:Any]]=[]
            var providers:[[String:Any]]=[]
            func collect(_ runner:@escaping (@escaping ([String:Any],[[String:Any]])->Void)->Void) {
                group.enter()
                runner { provider,accounts in
                    lock.lock();providers.append(provider);collected.append(contentsOf:accounts);lock.unlock()
                    group.leave()
                }
            }
            let agentsSnapshot=self.customAgents
            if self.localScanEnabled {
                collect(self.collectCodex)
                collect(self.collectClaude)
                collect(self.collectAntigravity)
            }
            if self.deepSeekCredential() != nil { collect(self.collectDeepSeek) }
            if self.lifeScript != nil { collect(self.collectLife) }
            for agent in agentsSnapshot {
                collect { done in self.collectCustomAgent(agent, done) }
            }
            group.notify(queue:self.queue) {
                let customOrder=self.customAgents.compactMap{ ($0["id"] as? String).map{ "agent:"+$0 } }
                let order=["codex","claude","antigravity","deepseek","life"]+customOrder
                let activeCustom=Set(customOrder)
                var byKey:[String:[String:Any]]=[:]
                for a in self.lastAccounts {
                    guard let key=a["key"] as? String else { continue }
                    let pid=a["provider"] as? String ?? ""
                    if pid.hasPrefix("agent:") && !activeCustom.contains(pid) { continue }
                    byKey[key]=a
                }
                var fresh=Set<String>()
                for a in collected { if let key=a["key"] as? String { byKey[key]=a;fresh.insert(key) } }
                let failed=Set(providers.filter{ !["ok","empty"].contains($0["state"] as? String ?? "") }.compactMap{ $0["id"] as? String })
                for (key,var a) in byKey where failed.contains(a["provider"] as? String ?? "") && !fresh.contains(key) {
                    a["state"]="stale";a["note"]="上次采集";byKey[key]=a
                }
                let empty=Set(providers.filter{ ($0["state"] as? String)=="empty" }.compactMap{ $0["id"] as? String })
                for key in byKey.keys.filter({ k in
                    guard let a=byKey[k] else { return false }
                    return empty.contains(a["provider"] as? String ?? "") && !fresh.contains(k)
                }) { byKey.removeValue(forKey:key) }
                let accounts=byKey.values.sorted{ a,b in
                    let pa=order.firstIndex(of:a["provider"] as? String ?? "") ?? 99
                    let pb=order.firstIndex(of:b["provider"] as? String ?? "") ?? 99
                    if pa != pb { return pa<pb }
                    return (a["title"] as? String ?? "") < (b["title"] as? String ?? "")
                }
                let sortedProviders=providers.sorted{ a,b in
                    let pa=order.firstIndex(of:a["id"] as? String ?? "") ?? 99
                    let pb=order.firstIndex(of:b["id"] as? String ?? "") ?? 99
                    return pa<pb
                }
                let now=Date()
                self.record(accounts.filter{ a in fresh.contains(a["key"] as? String ?? "") },at:now)
                self.lastAccounts=accounts;self.lastProviders=sortedProviders;self.lastAt=uISO(now)
                self.save()
                self.refreshing=false
                let value=self.payload(accounts:accounts,providers:sortedProviders,at:self.lastAt)
                DispatchQueue.main.async{done(value)}
            }
        }
    }

    func setDeepSeekKey(_ key:String,_ done:@escaping (String?)->Void) {
        let trimmed=key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { done("请填写 DeepSeek API Key");return }
        guard trimmed.count<=256, !trimmed.contains("\n") else { done("API Key 格式不正确");return }
        requestDeepSeek(trimmed) { obj,status,error in
            if let obj=obj, status==200, obj["balance_infos"] != nil {
                do { try self.writeSecret("deepseek",trimmed); DispatchQueue.main.async{done(nil)} }
                catch { DispatchQueue.main.async{done("无法保存 Key，请检查本机数据目录权限")} }
            } else if status==401 || status==403 {
                DispatchQueue.main.async{done("Key 无效或已失效")}
            } else {
                let message=error ?? "暂时无法验证 Key（\(status)）"
                DispatchQueue.main.async{done(message)}
            }
        }
    }

    func clearDeepSeekKey() {
        queue.sync {
            removeSecret("deepseek")
            samples=samples.filter{ !$0.key.hasPrefix("deepseek:") }
            lastAccounts=lastAccounts.filter{ ($0["provider"] as? String) != "deepseek" }
            save()
        }
    }

    func saveAgent(_ input:[String:Any],_ done:@escaping (String?,String?)->Void) {
        queue.async {
            let (id,error)=self.validateAndStoreAgent(input)
            DispatchQueue.main.async { done(id,error) }
        }
    }

    func deleteAgent(_ id:String) {
        queue.sync {
            let trimmed=id.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let providerId="agent:"+trimmed
            customAgents.removeAll{ ($0["id"] as? String)==trimmed }
            removeSecret(providerId)
            samples.removeValue(forKey:providerId)
            lastAccounts.removeAll{ ($0["provider"] as? String)==providerId || ($0["key"] as? String)==providerId }
            lastProviders.removeAll{ ($0["id"] as? String)==providerId }
            save()
        }
    }

    private func load() {
        guard let data=try? Data(contentsOf:storeURL),let obj=try? JSONSerialization.jsonObject(with:data) as? [String:Any] else { return }
        aliases=obj["aliases"] as? [String:String] ?? [:]
        localScanEnabled=obj["localScanEnabled"] as? Bool ?? false
        if let raw=obj["samples"] as? [String:Any] {
            for (key,value) in raw { samples[key]=uRows(value) }
        }
        customAgents=uRows(obj["agents"]).filter{
            guard let id=$0["id"] as? String,!id.isEmpty,let name=$0["name"] as? String,!name.isEmpty else { return false }
            return id != "auto-antigravity"
        }
        lastAccounts=uRows(obj["accounts"]).filter{ ($0["provider"] as? String) != "agent:auto-antigravity" }
        lastProviders=uRows(obj["providers"]).filter{ ($0["id"] as? String) != "agent:auto-antigravity" }
        lastAt=obj["at"] as? String
    }

    private func save() {
        let obj:[String:Any]=["version":1,"localScanEnabled":localScanEnabled,"aliases":aliases,"samples":samples,"agents":customAgents,"accounts":lastAccounts,
                              "providers":lastProviders,"at":(lastAt as Any?) ?? NSNull()]
        guard let data=try? JSONSerialization.data(withJSONObject:obj,options:[.sortedKeys]) else { return }
        do {
            try data.write(to:storeURL,options:.atomic)
            try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:storeURL.path)
        } catch {}
    }

    private func readSecrets() -> [String:String] {
        guard let data=try? Data(contentsOf:secretURL),let obj=try? JSONSerialization.jsonObject(with:data) as? [String:String] else { return [:] }
        return obj
    }

    private func writeSecret(_ provider:String,_ value:String) throws {
        var obj=readSecrets();obj[provider]=value
        let data=try JSONSerialization.data(withJSONObject:obj,options:[.sortedKeys])
        try data.write(to:secretURL,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:secretURL.path)
    }

    private func removeSecret(_ provider:String) {
        var obj=readSecrets()
        guard obj.removeValue(forKey:provider) != nil else { return }
        if obj.isEmpty {
            try? FileManager.default.removeItem(at:secretURL)
            return
        }
        guard let data=try? JSONSerialization.data(withJSONObject:obj,options:[.sortedKeys]) else { return }
        do {
            try data.write(to:secretURL,options:.atomic)
            try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:secretURL.path)
        } catch {}
    }

    private func sanitizedAgents() -> [[String:Any]] {
        let secrets=readSecrets()
        return customAgents.map { agent in
            var row=agent
            let id=agent["id"] as? String ?? ""
            let secretKey="agent:"+id
            let hasStored=(secrets[secretKey]?.isEmpty == false)
            let envName=agent["secretEnvVar"] as? String ?? ""
            let hasEnv=(!envName.isEmpty && ProcessInfo.processInfo.environment[envName]?.isEmpty == false)
            row["hasSecret"]=(hasStored || hasEnv)
            return row
        }
    }

    private func resolvedSecret(for agent:[String:Any]) -> String? {
        let id=agent["id"] as? String ?? ""
        if let stored=readSecrets()["agent:"+id],!stored.isEmpty { return stored }
        if let envName=agent["secretEnvVar"] as? String,!envName.isEmpty,
           let envVal=ProcessInfo.processInfo.environment[envName],!envVal.isEmpty {
            return envVal
        }
        return nil
    }

    private func record(_ accounts:[[String:Any]],at now:Date) {
        for a in accounts {
            guard let key=a["key"] as? String else { continue }
            let week=uNum(a["week"]),short=uNum(a["short"]),balance=uNum(a["balance"]),quota=uNum(a["quota"])
            if week==nil && short==nil && balance==nil && quota==nil { continue }
            var sample:[String:Any]=["at":uISO(now)]
            sample["week"]=uOpt(week);sample["short"]=uOpt(short);sample["balance"]=uOpt(balance);sample["quota"]=uOpt(quota)
            var list=samples[key] ?? []
            if let last=list.last,let when=uDate(last["at"]),now.timeIntervalSince(when)<60 { list[list.count-1]=sample }
            else { list.append(sample) }
            let cutoff=now.addingTimeInterval(-30*86400)
            list=list.filter{ if let d=uDate($0["at"]) { return d>=cutoff };return false }
            if list.count>9000 { list.removeFirst(list.count-9000) }
            samples[key]=list
        }
    }

    private func history(_ key:String,span:TimeInterval) -> [[Any]] {
        let cutoff=Date().addingTimeInterval(-span)
        var buckets:[Int:[String:Any]]=[:]
        for sample in samples[key] ?? [] {
            guard let at=uDate(sample["at"]),at>=cutoff else { continue }
            buckets[Int(at.timeIntervalSince1970/900)]=sample
        }
        return buckets.keys.sorted().map{ buckets[$0] ?? [:] }.map{ sample in
            [sample["at"] ?? NSNull(),sample["week"] ?? NSNull(),sample["short"] ?? NSNull(),sample["balance"] ?? NSNull(),sample["quota"] ?? NSNull()]
        }
    }

    private func balanceSpend(_ key:String,now:Date=Date()) -> (Double,Double) {
        let cal=Calendar.current
        let todayStart=cal.startOfDay(for:now)
        let comps=cal.dateComponents([.year,.month],from:now)
        let monthStart=cal.date(from:comps) ?? todayStart
        var todaySpend=0.0,monthSpend=0.0
        var prevMonth:Double?,prevToday:Double?
        for sample in samples[key] ?? [] {
            guard let at=uDate(sample["at"]),let bal=uNum(sample["balance"]) else { continue }
            if at>=monthStart {
                if let prev=prevMonth,bal<prev { monthSpend += (prev-bal) }
                prevMonth=bal
            }
            if at>=todayStart {
                if let prev=prevToday,bal<prev { todaySpend += (prev-bal) }
                prevToday=bal
            }
        }
        return ((todaySpend*100).rounded()/100,(monthSpend*100).rounded()/100)
    }

    private func payload(accounts:[[String:Any]],providers:[[String:Any]],at:String?) -> [String:Any] {
        let now=Date()
        let rows=accounts.map{ a -> [String:Any] in
            var row=a
            let key=a["key"] as? String ?? ""
            row["history"]=["h24":history(key,span:86400),"d7":history(key,span:7*86400)]
            if uNum(a["balance"]) != nil {
                let (st,sm)=balanceSpend(key,now:now)
                row["spentToday"]=st
                row["spentMonth"]=sm
            }
            return row
        }
        return ["at":(at as Any?) ?? NSNull(),"accounts":rows,"providers":providers,"agents":sanitizedAgents()]
    }

    private func provider(_ id:String,_ name:String,_ state:String,_ message:String) -> [String:Any] {
        ["id":id,"name":name,"state":state,"message":message,"at":uISO(Date())]
    }

    private func fetch(_ request:URLRequest,_ done:@escaping ([String:Any]?,Int,String?)->Void) {
        session.dataTask(with:request){ data,response,error in
            let status=(response as? HTTPURLResponse)?.statusCode ?? 0
            var obj:[String:Any]?
            if let data=data,data.count<2_000_000,let parsed=try? JSONSerialization.jsonObject(with:data) as? [String:Any] { obj=parsed }
            done(obj,status,error?.localizedDescription)
        }.resume()
    }

    private func codexWindow(_ window:[String:Any],now:Date) -> (Double?,Date?) {
        guard !window.isEmpty,let used=uNum(window["used_percent"]) else { return (nil,nil) }
        let remaining=uRound(max(0,min(100,100-used)))
        var reset:Date?
        if let at=uNum(window["reset_at"]) { reset=Date(timeIntervalSince1970:at>4_000_000_000 ? at/1000 : at) }
        else if let after=uNum(window["reset_after_seconds"]) { reset=now.addingTimeInterval(after) }
        return (remaining,reset)
    }

    private func collectCodex(_ done:@escaping ([String:Any],[[String:Any]])->Void) {
        let path=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/auth.json")
        guard let data=try? Data(contentsOf:path),
              let obj=try? JSONSerialization.jsonObject(with:data) as? [String:Any],
              let tokens=obj["tokens"] as? [String:Any],
              let token=tokens["access_token"] as? String,!token.isEmpty else {
            done(provider("codex","Codex","unconfigured","未检测到本机 Codex 登录，请先打开 Codex 登录。"),[])
            return
        }
        let account=tokens["account_id"] as? String ?? "local"
        guard let url=URL(string:"https://chatgpt.com/backend-api/wham/usage") else { done(provider("codex","Codex","error","接口地址无效"),[]);return }
        var request=URLRequest(url:url)
        request.timeoutInterval=10
        request.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")
        if let id=tokens["account_id"] as? String,!id.isEmpty { request.setValue(id,forHTTPHeaderField:"chatgpt-account-id") }
        request.setValue("CodexBar/1.0",forHTTPHeaderField:"User-Agent")
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        request.setValue("codex-1",forHTTPHeaderField:"OpenAI-Beta")
        fetch(request) { body,status,error in
            if status==401 || status==403 {
                done(self.provider("codex","Codex","login","本机 Codex 登录已过期，请打开 Codex 重新登录。"),[]);return
            }
            guard status==200,let body=body else {
                done(self.provider("codex","Codex","offline",error ?? "暂时读不到 Codex 用量（\(status)）"),[]);return
            }
            let now=Date(),rate=uDict(body["rate_limit"])
            var short:Double?,week:Double?,shortReset:Date?,weekReset:Date?
            for window in [uDict(rate["primary_window"]),uDict(rate["secondary_window"])] where !window.isEmpty {
                let seconds=uNum(window["limit_window_seconds"]) ?? 0
                let (remaining,reset)=self.codexWindow(window,now:now)
                if seconds>=6*86400 { if week==nil { week=remaining;weekReset=reset } }
                else if seconds>0 { if short==nil { short=remaining;shortReset=reset } }
            }
            if short==nil && week==nil {
                let (remaining,reset)=self.codexWindow(uDict(rate["primary_window"]),now:now)
                short=remaining;shortReset=reset
            }
            let email=body["email"] as? String
            let plan=(body["plan_type"] as? String).map{ $0.prefix(1).uppercased()+$0.dropFirst() }
            var row:[String:Any]=["key":"codex:"+account,"provider":"codex",
                                  "title":email.map{ "Codex · "+$0 } ?? "Codex · 本机",
                                  "subtitle":plan.map{ $0+" 订阅" } ?? "本机登录",
                                  "state":"ok","message":"已读取本机 Codex 用量","source":"本机 Codex 登录态",
                                  "collectedAt":uISO(now),"week":uOpt(week),"short":uOpt(short),
                                  "weekReset":weekReset.map(uISO) ?? NSNull(),"shortReset":shortReset.map(uISO) ?? NSNull(),
                                  "resetAt":(weekReset ?? shortReset).map(uISO).map{ $0 as Any } ?? NSNull(),
                                  "balance":NSNull(),"currency":NSNull(),"quota":NSNull(),"quotaLabel":NSNull(),"available":NSNull()]
            row["week"]=uOpt(week);row["short"]=uOpt(short)
            let message=plan.map{ "已接入 · "+$0 } ?? "已接入"
            done(self.provider("codex","Codex","ok",message),[row])
        }
    }

    private func collectClaude(_ done:@escaping ([String:Any],[[String:Any]])->Void) {
        guard let token=claudeToken() else {
            done(provider("claude","Claude","unconfigured","未检测到 Claude Code 登录态；可改用人生选择器账号池。"),[])
            return
        }
        guard let url=URL(string:"https://api.anthropic.com/api/oauth/usage") else { done(provider("claude","Claude","error","接口地址无效"),[]);return }
        var request=URLRequest(url:url)
        request.timeoutInterval=10
        request.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")
        request.setValue("oauth-2025-04-20",forHTTPHeaderField:"anthropic-beta")
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        fetch(request) { body,status,error in
            if status==401 || status==403 { done(self.provider("claude","Claude","login","Claude 登录已过期，请重新登录 Claude Code。"),[]);return }
            guard status==200,let body=body else { done(self.provider("claude","Claude","offline",error ?? "暂时读不到 Claude 用量（\(status)）"),[]);return }
            func window(_ key:String) -> (Double?,Date?) {
                let item=uDict(body[key]);guard let used=uNum(item["utilization"]) else { return (nil,nil) }
                return (uRound(max(0,min(100,100-used))),uDate(item["resets_at"]))
            }
            let (week,weekReset)=window("seven_day")
            let (short,shortReset)=window("five_hour")
            if week==nil && short==nil { done(self.provider("claude","Claude","error","Claude 没有返回可读的额度窗口"),[]);return }
            let now=Date()
            var row:[String:Any]=["key":"claude:local","provider":"claude","title":"Claude · 本机",
                                  "subtitle":"本机登录","state":"ok","message":"已读取本机 Claude 用量","source":"本机 Claude 登录态",
                                  "collectedAt":uISO(now),"week":uOpt(week),"short":uOpt(short),
                                  "weekReset":weekReset.map(uISO) ?? NSNull(),"shortReset":shortReset.map(uISO) ?? NSNull(),
                                  "resetAt":(weekReset ?? shortReset).map(uISO).map{ $0 as Any } ?? NSNull(),
                                  "balance":NSNull(),"currency":NSNull(),"quota":NSNull(),"quotaLabel":NSNull(),"available":NSNull()]
            row["week"]=uOpt(week);row["short"]=uOpt(short)
            done(self.provider("claude","Claude","ok","已接入 · 本机登录"),[row])
        }
    }

    private func claudeToken() -> String? {
        let file=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/.credentials.json")
        if let data=try? Data(contentsOf:file),let obj=try? JSONSerialization.jsonObject(with:data) as? [String:Any],
           let oauth=obj["claudeAiOauth"] as? [String:Any],let token=oauth["accessToken"] as? String,!token.isEmpty {
            return token
        }
        return nil
    }

    private func findAgyExecutable() -> String? {
        let home=FileManager.default.homeDirectoryForCurrentUser.path
        var candidates=[home+"/.local/bin/agy",home+"/.antigravity/bin/agy","/opt/homebrew/bin/agy","/usr/local/bin/agy"]
        if let path=ProcessInfo.processInfo.environment["PATH"] {
            for dir in path.split(separator:":").map(String.init) where !dir.isEmpty {
                let p=(dir as NSString).appendingPathComponent("agy")
                if !candidates.contains(p) { candidates.append(p) }
            }
        }
        return candidates.first{ FileManager.default.isExecutableFile(atPath:$0) }
    }

    private func agySafeEnv() -> [String:String] {
        let allowed:Set<String>=["HOME","PATH","TMPDIR","LANG","LC_ALL","LC_CTYPE","USER","LOGNAME","SHELL","HTTPS_PROXY","HTTP_PROXY","ALL_PROXY","NO_PROXY","https_proxy","http_proxy","all_proxy","no_proxy"]
        var env=ProcessInfo.processInfo.environment.filter{ allowed.contains($0.key) }
        let home=FileManager.default.homeDirectoryForCurrentUser.path
        let extra=home+"/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        env["PATH"]=env["PATH"].map{ extra+":"+$0 } ?? extra
        return env
    }

    private func parseAgyModelsFromDescription(_ desc:String) -> [String] {
        guard let range=desc.range(of:"Models within this group:") else { return [] }
        return desc[range.upperBound...].split(separator:",").map{ $0.trimmingCharacters(in:.whitespacesAndNewlines) }.filter{ !$0.isEmpty }
    }

    private func collectAntigravity(_ done:@escaping ([String:Any],[[String:Any]])->Void) {
        guard let agy=findAgyExecutable() else {
            let appExists=FileManager.default.fileExists(atPath:"/Applications/Antigravity.app")
            if appExists {
                done(provider("antigravity","Antigravity","unconfigured","已安装桌面端；安装官方 agy CLI 后自动读取实时配额。"),[])
            } else {
                done(provider("antigravity","Antigravity","missing","未检测到 Antigravity 或 agy CLI。"),[])
            }
            return
        }
        DispatchQueue.global(qos:.utility).async {
            let task=Process(),pipe=Pipe(),errPipe=Pipe()
            task.executableURL=URL(fileURLWithPath:agy)
            task.arguments=["usage","--json"]
            task.environment=self.agySafeEnv()
            task.standardOutput=pipe;task.standardError=errPipe;task.standardInput=FileHandle.nullDevice
            do { try task.run() } catch {
                done(self.provider("antigravity","Antigravity","offline","无法启动 agy CLI 读取配额。"),[])
                return
            }
            let timer=DispatchWorkItem{ if task.isRunning { task.terminate() } }
            DispatchQueue.global().asyncAfter(deadline:.now()+15,execute:timer)
            let data=pipe.fileHandleForReading.readDataToEndOfFile()
            let errData=errPipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit();timer.cancel()
            guard let obj=try? JSONSerialization.jsonObject(with:data) as? [String:Any] else {
                let text=(String(decoding:data.prefix(600),as:UTF8.self)+" "+String(decoding:errData.prefix(600),as:UTF8.self)).lowercased()
                let isAuth=text.contains("login")||text.contains("auth")||text.contains("sign in")||text.contains("unauthenticated")
                let state=isAuth ? "login" : "offline"
                let msg=isAuth ? "Antigravity CLI 需要登录；请在终端运行 agy 完成登录。" : "暂时读不到 Antigravity 配额。"
                done(self.provider("antigravity","Antigravity",state,msg),[])
                return
            }
            let cmdData=uDict(uDict(obj["command"])["data"])
            let groups=uRows(cmdData["groups"]).isEmpty ? uRows(obj["groups"]) : uRows(cmdData["groups"])
            guard !groups.isEmpty else {
                let statusStr=(obj["status"] as? String ?? "").lowercased()
                let msg=statusStr=="error" ? "Antigravity 需要登录或订阅有效后读取配额。" : "Antigravity 未返回配额分组。"
                done(self.provider("antigravity","Antigravity",statusStr=="error" ? "login" : "error",msg),[])
                return
            }
            let now=Date()
            var accounts:[[String:Any]]=[]
            for (idx,grp) in groups.enumerated() {
                let rawName=grp["name"] as? String ?? "模型组 \(idx+1)"
                let desc=grp["description"] as? String ?? ""
                let models=self.parseAgyModelsFromDescription(desc)
                let lower=rawName.lowercased()
                let title:String
                let slug:String
                if lower.contains("gemini") { title="Antigravity · Gemini 模型"; slug="gemini" }
                else if lower.contains("claude") || lower.contains("gpt") || lower.contains("3p") { title="Antigravity · Claude / GPT"; slug="3p" }
                else { title="Antigravity · "+rawName; slug="group-\(idx)" }
                var week:Double?,short:Double?,weekReset:Date?,shortReset:Date?
                for b in uRows(grp["buckets"]) {
                    let win=(b["window"] as? String ?? "").lowercased()
                    let bid=(b["id"] as? String ?? "").lowercased()
                    guard let frac=uNum(b["remaining_fraction"]) else { continue }
                    let pct=uRound(max(0,min(100,frac*100)))
                    let reset=uDate(b["reset_time"])
                    if win=="weekly" || bid.contains("weekly") { week=pct;weekReset=reset }
                    else if win=="5h" || bid.contains("5h") { short=pct;shortReset=reset }
                }
                if week==nil && short==nil { continue }
                let low=(week ?? 100)<=0 || (short ?? 100)<=0
                let sub=models.isEmpty ? "Antigravity 订阅" : models.prefix(3).joined(separator:" / ")+(models.count>3 ? " 等" : "")
                let msg=low ? "当前窗口额度已用完，等待重置" : "已读取 Antigravity 实时配额"
                let row:[String:Any]=[
                    "key":"antigravity:"+slug,"provider":"antigravity",
                    "title":title,"subtitle":sub,"state":low ? "quota" : "ok",
                    "message":msg,"source":"本机 Antigravity CLI (agy)",
                    "collectedAt":uISO(now),"week":uOpt(week),"short":uOpt(short),
                    "weekReset":weekReset.map(uISO) ?? NSNull(),"shortReset":shortReset.map(uISO) ?? NSNull(),
                    "resetAt":(weekReset ?? shortReset).map(uISO).map{ $0 as Any } ?? NSNull(),
                    "balance":NSNull(),"currency":NSNull(),"available":NSNull(),
                    "quota":NSNull(),"quotaLabel":NSNull(),
                    "billingMode":"subscription","monthlyCost":NSNull(),"billingCurrency":"USD",
                    "models":models,"modelCount":models.count
                ]
                accounts.append(row)
            }
            if accounts.isEmpty {
                done(self.provider("antigravity","Antigravity","error","Antigravity 配额字段不可读。"),[])
                return
            }
            done(self.provider("antigravity","Antigravity","ok","已接入 · \(accounts.count) 组模型实时配额"),accounts)
        }
    }

    private func requestDeepSeek(_ key:String,_ done:@escaping ([String:Any]?,Int,String?)->Void) {
        guard let url=URL(string:"https://api.deepseek.com/user/balance") else { done(nil,0,"接口地址无效");return }
        var request=URLRequest(url:url)
        request.timeoutInterval=10
        request.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        fetch(request,done)
    }

    func deepSeekCredential() -> String? {
        readSecrets()["deepseek"]
    }

    func agentConfig(_ id:String) -> [String:Any]? {
        queue.sync { customAgents.first{ ($0["id"] as? String)==id } }
    }

    func agentSecret(_ id:String) -> String? {
        queue.sync {
            guard let agent=customAgents.first(where:{ ($0["id"] as? String)==id }) else { return readSecrets()["agent:"+id] }
            return resolvedSecret(for:agent)
        }
    }

    func allSecretValues() -> [String] {
        queue.sync {
            var values=Array(readSecrets().values)
            if let env=ProcessInfo.processInfo.environment["DEEPSEEK_API_KEY"],!env.isEmpty { values.append(env) }
            for agent in customAgents {
                if let envName=agent["secretEnvVar"] as? String,!envName.isEmpty,
                   let envVal=ProcessInfo.processInfo.environment[envName],!envVal.isEmpty {
                    values.append(envVal)
                }
            }
            return values.filter{ !$0.isEmpty }
        }
    }

    private func collectDeepSeek(_ done:@escaping ([String:Any],[[String:Any]])->Void) {
        let key=deepSeekCredential()
        guard let key=key,!key.isEmpty else {
            done(provider("deepseek","DeepSeek","unconfigured","未配置 API Key；在这里填入后自动记录余额。"),[])
            return
        }
        requestDeepSeek(key) { body,status,error in
            if status==401 || status==403 { done(self.provider("deepseek","DeepSeek","error","API Key 无效或已失效，请在设置里更新。"),[]);return }
            guard status==200,let body=body else { done(self.provider("deepseek","DeepSeek","offline",error ?? "暂时读不到 DeepSeek 余额（\(status)）"),[]);return }
            let infos=uRows(body["balance_infos"])
            let chosen=infos.first{ ($0["currency"] as? String)=="CNY" } ?? infos.first
            guard let info=chosen,let total=uNum(info["total_balance"]) else { done(self.provider("deepseek","DeepSeek","error","余额接口没有返回金额"),[]);return }
            let currency=info["currency"] as? String ?? "CNY"
            let available=(body["is_available"] as? Bool) ?? true
            let now=Date()
            var row:[String:Any]=["key":"deepseek:default","provider":"deepseek","title":"DeepSeek · API",
                                  "subtitle":"按量计费余额","state":available ? "ok":"quota",
                                  "message":available ? "余额可用":"余额不足，调用会失败","source":"DeepSeek 开放平台余额",
                                  "collectedAt":uISO(now),"week":NSNull(),"short":NSNull(),"weekReset":NSNull(),"shortReset":NSNull(),"resetAt":NSNull(),
                                  "balance":uRound(total),"currency":currency,"available":available,
                                  "quota":NSNull(),"quotaLabel":NSNull()]
            row["balance"]=uRound(total)
            done(self.provider("deepseek","DeepSeek",available ? "ok":"error",available ? "余额可用 · \(currency) \(String(format:"%.2f",total))":"余额不足"),[row])
        }
    }

    private func lifeCall(_ arguments:[String]) -> ([String:Any]?,String) {
        guard let lifeScript, FileManager.default.fileExists(atPath:lifeScript.path) else { return (nil,"missing") }
        let task=Process(),pipe=Pipe(),errorPipe=Pipe()
        task.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
        task.arguments=["-B",lifeScript.path]+arguments
        task.standardOutput=pipe;task.standardError=errorPipe;task.standardInput=FileHandle.nullDevice
        do { try task.run() } catch { return (nil,"offline") }
        let timer=DispatchWorkItem{ if task.isRunning { task.terminate() } }
        DispatchQueue.global().asyncAfter(deadline:.now()+12,execute:timer)
        let data=pipe.fileHandleForReading.readDataToEndOfFile()
        let errors=errorPipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit();timer.cancel()
        if let obj=try? JSONSerialization.jsonObject(with:data) as? [String:Any] { return (obj,"") }
        let text=String(decoding:data.prefix(2000),as:UTF8.self)+" "+String(decoding:errors.prefix(2000),as:UTF8.self)
        return (nil,text)
    }

    private func collectLife(_ done:@escaping ([String:Any],[[String:Any]])->Void) {
        let (status,error)=lifeCall(["call","scheduler_status"])
        if let status=status,let health=status["health"] as? [String:Any],let accounts=health["accounts"] as? [String:Any],!accounts.isEmpty {
            var names:[String:String]=[:]
            var envNames:[String:String]=[:]
            if let overview=lifeCall(["call","scheduler_overview"]).0 {
                for source in uRows(overview["sources"]) {
                    if let id=source["id"] as? String,let name=source["name"] as? String,!name.isEmpty { envNames[id]=name }
                }
            }
            if let config=lifeCall(["call","scheduler_config"]).0,let cfg=config["config"] as? [String:Any] {
                for vendor in uRows(cfg["vendors"]) {
                    for account in uRows(vendor["accounts"]) {
                        if let id=account["id"] as? String,let name=envNames[id] { names[id]=name }
                        if let accountID=account["account"] as? String,let id=account["id"] as? String,let name=envNames[id] { names[accountID]=name }
                    }
                }
            }
            let now=Date()
            var rows:[[String:Any]]=[]
            for (accountID,value) in accounts {
                if accountID.hasPrefix("seat:") { continue }
                let item=uDict(value),obs=uDict(item["observation"])
                let usedRatio=uNum(obs["usedRatio"])
                let state=(obs["state"] as? String) ?? (item["status"] as? String) ?? "unknown"
                let reason=obs["reason"] as? String ?? ""
                let reset=uDate(obs["resetAt"]) ?? uDate(obs["until"]) ?? uDate(obs["expiresAt"])
                let remaining=usedRatio.map{ uRound(max(0,min(100,100-$0*100))) }
                var week:Double?,short:Double?,quota:Double?
                if reason.contains("每周")||reason.lowercased().contains("week") { week=remaining }
                else if reason.contains("当前")||reason.contains("5 小时")||reason.lowercased().contains("five") { short=remaining }
                else { quota=remaining }
                if week==nil&&short==nil&&quota==nil&&state=="quota_exhausted" { quota=0 }
                if week==nil&&short==nil&&quota==nil { continue }
                let parts=accountID.split(separator:":")
                let envID=parts.count>1 ? String(parts.last!) : accountID
                let title=names[accountID] ?? names[envID] ?? "账号池 · "+String(accountID.suffix(6))
                let label=reason.isEmpty ? "账号池额度" : reason
                let uiState=state=="quota_exhausted" ? "quota" : (state=="ok"||state=="connected") ? "ok":"stale"
                let uiMessage=state=="quota_exhausted" ? "额度已用完" : (state=="ok"||state=="connected") ? (reason.isEmpty ? "最近一次调用更新":label) : "最近状态："+state
                var row:[String:Any]=["key":"life:"+accountID,"provider":"life",
                                      "title":title,"subtitle":"人生选择器 · "+label,"state":uiState,
                                      "message":uiMessage,
                                      "source":"人生选择器账号池","collectedAt":uISO(now),
                                      "week":uOpt(week),"short":uOpt(short),
                                      "weekReset":week != nil ? (reset.map(uISO).map{ $0 as Any } ?? NSNull()) : NSNull(),
                                      "shortReset":short != nil ? (reset.map(uISO).map{ $0 as Any } ?? NSNull()) : NSNull(),
                                      "resetAt":reset.map(uISO).map{ $0 as Any } ?? NSNull(),
                                      "balance":NSNull(),"currency":NSNull(),"available":NSNull(),
                                      "quota":uOpt(quota),"quotaLabel":quota != nil ? label : NSNull()]
                row["week"]=uOpt(week);row["short"]=uOpt(short);row["quota"]=uOpt(quota)
                rows.append(row)
            }
            if !rows.isEmpty {
                done(provider("life","人生选择器账号池","ok",String(rows.count)+" 个账号 · 最近调用更新"),rows)
                return
            }
        }
        // No health accounts yet: show pool sources and why they are not reporting quota.
        if let overview=lifeCall(["call","scheduler_overview"]).0 {
            let sources=uRows(overview["sources"]).filter{ ($0["removed"] as? Bool) != true }
            if !sources.isEmpty {
                var rows:[[String:Any]]=[]
                var providerState="ok"
                var providerMessage="账户池已有实例，等待首次调用更新额度。"
                for source in sources {
                    let raw=source["status"] as? String ?? "unknown"
                    let name=source["name"] as? String ?? "账号池实例"
                    let mapped:(String,String)
                    switch raw {
                    case "discovered": mapped=("ok","已连接，等待首次调用更新额度")
                    case "desktop_connection_required": mapped=("login","等待连接：在实例的 Claude 中开启 Developer › Enable Main Process Debugger")
                    case "waiting_connection": mapped=("offline","正在连接…")
                    case "login_required": mapped=("login","需要在实例里登录 Claude")
                    case "connection_failed","unavailable": mapped=("offline","连接失败，检查实例和线路")
                    case "not_found": mapped=("offline","实例已不存在")
                    default: mapped=("stale",source["message"] as? String ?? raw)
                    }
                    if mapped.0 != "ok" { providerState=mapped.0 }
                    if raw=="desktop_connection_required" { providerMessage="1 个实例等待连接；开启调试端口后会自动读取额度。" }
                    else if raw=="waiting_connection" { providerMessage="1 个实例正在连接…" }
                    else if raw=="login_required" { providerMessage="1 个实例需要在 Claude 里登录。" }
                    let row:[String:Any]=["key":"life:"+(source["id"] as? String ?? name),"provider":"life",
                                          "title":name,"subtitle":"人生选择器 · "+mapped.1,"state":mapped.0,
                                          "message":mapped.1,"source":"人生选择器账号池","collectedAt":uISO(Date()),
                                          "week":NSNull(),"short":NSNull(),"weekReset":NSNull(),"shortReset":NSNull(),
                                          "resetAt":NSNull(),"balance":NSNull(),"currency":NSNull(),"available":NSNull(),
                                          "quota":NSNull(),"quotaLabel":NSNull()]
                    rows.append(row)
                }
                done(provider("life","人生选择器账号池",providerState,providerMessage),rows)
                return
            }
        }
        let text=error.isEmpty ? "" : error
        let state=text.contains("登录")||text.contains("401") ? "login" : text=="missing" ? "missing" : text.isEmpty ? "empty" : "offline"
        let message=state=="login" ? "人生选择器需要重新登录。" : state=="missing" ? "未找到本机接入脚本。" : state=="empty" ? "账号池里还没有账号。" : "暂时读不到人生选择器账号池。"
        done(provider("life","人生选择器账号池",state,message),[])
    }

    func checkAgent(_ id:String,_ done:@escaping ([String:Any])->Void) {
        queue.async {
            if let fixture=self.fixture {
                let value=self.fixturePayload(fixture)
                DispatchQueue.main.async{ done(value) }
                return
            }
            guard let agent=self.customAgents.first(where:{ ($0["id"] as? String)==id }) else {
                let value=self.payload(accounts:self.lastAccounts,providers:self.lastProviders,at:self.lastAt)
                DispatchQueue.main.async{ done(value) }
                return
            }
            self.collectCustomAgent(agent) { provider,accounts in
                self.queue.async {
                    let pid="agent:"+id
                    let customOrder=self.customAgents.compactMap{ ($0["id"] as? String).map{ "agent:"+$0 } }
                    let order=["codex","claude","antigravity","deepseek","life"]+customOrder
                    self.lastProviders.removeAll{ ($0["id"] as? String)==pid }
                    self.lastProviders.append(provider)
                    self.lastProviders.sort{ a,b in
                        let pa=order.firstIndex(of:a["id"] as? String ?? "") ?? 99
                        let pb=order.firstIndex(of:b["id"] as? String ?? "") ?? 99
                        return pa<pb
                    }
                    self.lastAccounts.removeAll{ ($0["provider"] as? String)==pid || ($0["key"] as? String)==pid }
                    self.lastAccounts.append(contentsOf:accounts)
                    self.lastAccounts.sort{ a,b in
                        let pa=order.firstIndex(of:a["provider"] as? String ?? "") ?? 99
                        let pb=order.firstIndex(of:b["provider"] as? String ?? "") ?? 99
                        if pa != pb { return pa<pb }
                        return (a["title"] as? String ?? "") < (b["title"] as? String ?? "")
                    }
                    let now=Date()
                    self.record(accounts,at:now)
                    self.lastAt=uISO(now)
                    self.save()
                    let value=self.payload(accounts:self.lastAccounts,providers:self.lastProviders,at:self.lastAt)
                    DispatchQueue.main.async{ done(value) }
                }
            }
        }
    }

    private func cleanLine(_ any:Any?,max:Int) -> String {
        let s=(any as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        if s.contains("\0") { return "" }
        return String(s.prefix(max))
    }

    private func isValidIdentifier(_ s:String,allowDash:Bool) -> Bool {
        guard !s.isEmpty,s.count<=64 else { return false }
        for scalar in s.unicodeScalars {
            let ok=(scalar>="a"&&scalar<="z")||(scalar>="A"&&scalar<="Z")||(scalar>="0"&&scalar<="9")||scalar=="_"||(allowDash&&scalar=="-")
            if !ok { return false }
        }
        return true
    }

    private func isValidEnvName(_ s:String) -> Bool {
        guard let first=s.unicodeScalars.first,s.count<=64 else { return false }
        let startOK=(first>="a"&&first<="z")||(first>="A"&&first<="Z")||first=="_"
        return startOK && isValidIdentifier(s,allowDash:false)
    }

    private func parseExtraHeaders(_ raw:String) -> ([(String,String)]?,String?) {
        let trimmed=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        if trimmed.isEmpty { return ([],nil) }
        let lines=trimmed.components(separatedBy:CharacterSet(charactersIn:"\n;")).map{ $0.trimmingCharacters(in:.whitespaces) }.filter{ !$0.isEmpty }
        if lines.count>3 { return (nil,"额外请求头最多支持 3 条") }
        let forbidden:Set<String>=["host","cookie","content-length","authorization","proxy-authorization"]
        var parsed:[(String,String)]=[]
        for line in lines {
            guard let sep=line.firstIndex(of:":") else { return (nil,"额外请求头格式应为 Header-Name: value") }
            let name=line[..<sep].trimmingCharacters(in:.whitespaces)
            let value=line[line.index(after:sep)...].trimmingCharacters(in:.whitespaces)
            guard isValidIdentifier(name,allowDash:true),!value.isEmpty,value.count<=256,!value.contains("\r"),!value.contains("\n") else {
                return (nil,"额外请求头格式无效：\(name)")
            }
            if forbidden.contains(name.lowercased()) { return (nil,"不允许覆盖保留请求头：\(name)") }
            parsed.append((name,value))
        }
        return (parsed,nil)
    }

    private func validateEndpoint(_ raw:String) -> URL? {
        guard raw.count<=500,let url=URL(string:raw),let scheme=url.scheme?.lowercased(),
              let host=url.host?.lowercased(),!host.isEmpty,url.user==nil,url.password==nil else { return nil }
        if scheme=="https" { return url }
        if scheme=="http" && ["127.0.0.1","localhost","::1"].contains(host) { return url }
        return nil
    }

    private func validateAndStoreAgent(_ input:[String:Any]) -> (String?,String?) {
        let rawID=cleanLine(input["id"],max:48)
        let isNew=rawID.isEmpty
        let id:String
        if isNew {
            if customAgents.count>=30 { return (nil,"最多添加 30 个自定义 Agent 检测项") }
            id="agent-"+String(UUID().uuidString.prefix(8)).lowercased()
        } else {
            guard isValidIdentifier(rawID,allowDash:true) else { return (nil,"检测项编号格式不正确") }
            id=rawID
        }
        let name=cleanLine(input["name"],max:60)
        guard !name.isEmpty else { return (nil,"请填写 Agent 名称") }
        let mode=cleanLine(input["mode"],max:16)
        guard mode=="local" || mode=="api" else { return (nil,"请选择检测方式（本机检测或 API 检测）") }

        var record:[String:Any]=["id":id,"name":name,"mode":mode]
        let billingModeRaw=cleanLine(input["billingMode"],max:24)
        let validBilling=["auto","free_local","subscription","payg"]
        let billingMode=validBilling.contains(billingModeRaw) ? billingModeRaw : "auto"
        let billingCurRaw=cleanLine(input["billingCurrency"],max:8).uppercased()
        record["billingMode"]=billingMode
        if let rawCost=input["monthlyCost"],!(rawCost is NSNull) {
            let s=(rawCost as? String)?.trimmingCharacters(in:.whitespacesAndNewlines)
            if s == nil || !s!.isEmpty {
                guard let cost=uNum(rawCost),cost>=0,cost<=1_000_000 else { return (nil,"月费金额需在 0 到 1000000 之间") }
                record["monthlyCost"]=(cost*100).rounded()/100
            }
        }
        let secretKey="agent:"+id
        if mode=="local" {
            let appPath=cleanLine(input["appPath"],max:300)
            let credPath=cleanLine(input["credentialPath"],max:300)
            let credKey=cleanLine(input["credentialKey"],max:120)
            let envVar=cleanLine(input["envVar"],max:64)
            if appPath.contains("\n")||appPath.contains("\r")||credPath.contains("\n")||credPath.contains("\r") {
                return (nil,"路径不能包含换行符")
            }
            if !envVar.isEmpty && !isValidEnvName(envVar) { return (nil,"环境变量名格式不正确（如 GEMINI_API_KEY）") }
            if appPath.isEmpty && credPath.isEmpty && envVar.isEmpty {
                return (nil,"本机检测请至少填写应用/CLI 路径、凭据文件路径或环境变量名之一")
            }
            record["appPath"]=appPath
            record["credentialPath"]=credPath
            record["credentialKey"]=credKey
            record["envVar"]=envVar
            record["billingCurrency"]=(billingCurRaw=="CNY" ? "CNY" : "USD")
            removeSecret(secretKey)
        } else {
            let endpoint=cleanLine(input["endpoint"],max:500)
            guard validateEndpoint(endpoint) != nil else {
                return (nil,"请填写有效的 HTTPS 接口地址（或本机 http://127.0.0.1 / localhost 地址）")
            }
            let authType=cleanLine(input["authType"],max:24)
            let validAuth=["bearer","x-api-key","header","none"]
            guard validAuth.contains(authType) else { return (nil,"鉴权方式无效") }
            let headerName=cleanLine(input["headerName"],max:64)
            if authType=="header" && !isValidIdentifier(headerName,allowDash:true) {
                return (nil,"请填写有效的自定义 Header 名称")
            }
            let extraHeader=cleanLine(input["extraHeader"],max:400)
            if let error=parseExtraHeaders(extraHeader).1 { return (nil,error) }
            let balancePath=cleanLine(input["balancePath"],max:120)
            let quotaPath=cleanLine(input["quotaPath"],max:120)
            let currencyRaw=cleanLine(input["currency"],max:8).uppercased()
            let currency=(currencyRaw=="CNY" ? "CNY" : "USD")
            record["billingCurrency"]=(billingCurRaw=="CNY" || billingCurRaw=="USD") ? billingCurRaw : currency
            let chatEndpoint=cleanLine(input["chatEndpoint"],max:500)
            if !chatEndpoint.isEmpty && validateEndpoint(chatEndpoint)==nil {
                return (nil,"协同对话接口地址需为有效的 HTTPS 地址（或本机 http://127.0.0.1 / localhost）")
            }
            let chatModel=cleanLine(input["chatModel"],max:120)
            if chatModel.contains("\n") || chatModel.contains("\r") { return (nil,"模型名称格式不正确") }
            let apiKey=(input["apiKey"] as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
            let clearKey=(input["clearKey"] as? Bool) ?? false
            if !apiKey.isEmpty {
                if apiKey.count>512 || apiKey.contains("\n") || apiKey.contains("\r") { return (nil,"API Key 格式不正确") }
                do { try writeSecret(secretKey,apiKey) }
                catch { return (nil,"无法保存 API Key，请检查本机数据目录权限") }
            } else if clearKey || authType=="none" {
                removeSecret(secretKey)
            }
            record["endpoint"]=endpoint
            record["authType"]=authType
            record["headerName"]=headerName
            record["extraHeader"]=extraHeader
            record["balancePath"]=balancePath
            record["quotaPath"]=quotaPath
            record["currency"]=currency
            record["chatEndpoint"]=chatEndpoint
            record["chatModel"]=chatModel
            if let existing=customAgents.first(where:{ ($0["id"] as? String)==id }),
               let envName=existing["secretEnvVar"] as? String,!envName.isEmpty, !clearKey {
                record["secretEnvVar"]=envName
            }
        }

        if let idx=customAgents.firstIndex(where:{ ($0["id"] as? String)==id }) {
            customAgents[idx]=record
        } else {
            customAgents.append(record)
        }
        save()
        return (id,nil)
    }

    private func expandUserPath(_ raw:String) -> String {
        let home=FileManager.default.homeDirectoryForCurrentUser.path
        if raw=="~" { return home }
        if raw.hasPrefix("~/") { return home+"/"+String(raw.dropFirst(2)) }
        return raw
    }

    private func findLocalAppOrBinary(_ spec:String) -> Bool {
        let fm=FileManager.default
        if spec.contains("/") || spec.hasPrefix("~") {
            return fm.fileExists(atPath:expandUserPath(spec))
        }
        guard !spec.isEmpty, !spec.contains("..") else { return false }
        var dirs=["/opt/homebrew/bin","/usr/local/bin",
                  fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path,
                  fm.homeDirectoryForCurrentUser.appendingPathComponent(".npm-global/bin").path,
                  fm.homeDirectoryForCurrentUser.appendingPathComponent(".bun/bin").path,
                  "/usr/bin"]
        if let envPath=ProcessInfo.processInfo.environment["PATH"] {
            for dir in envPath.split(separator:":").map(String.init) where !dir.isEmpty && !dirs.contains(dir) {
                dirs.append(dir)
            }
        }
        for dir in dirs {
            let full=(dir as NSString).appendingPathComponent(spec)
            if fm.isExecutableFile(atPath:full) { return true }
        }
        return false
    }

    private func jsonValue(in root:Any,path:String) -> Any? {
        let parts=path.split(separator:".").map(String.init)
        guard !parts.isEmpty else { return nil }
        var current:Any=root
        for part in parts {
            if let dict=current as? [String:Any],let next=dict[part] {
                current=next
            } else if let arr=current as? [Any],let idx=Int(part),idx>=0,idx<arr.count {
                current=arr[idx]
            } else {
                return nil
            }
        }
        return current
    }

    private func isNonEmptyJSONValue(_ value:Any) -> Bool {
        if value is NSNull { return false }
        if let s=value as? String { return !s.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
        if let a=value as? [Any] { return !a.isEmpty }
        if let d=value as? [String:Any] { return !d.isEmpty }
        return true
    }

    private func customProvider(_ id:String,_ name:String,_ mode:String,_ state:String,_ message:String) -> [String:Any] {
        ["id":"agent:"+id,"agentId":id,"custom":true,"mode":mode,"name":name,"state":state,"message":message,"at":uISO(Date())]
    }

    private func customAccount(_ id:String,_ name:String,_ mode:String,_ state:String,_ subtitle:String,_ message:String,
                               balance:Double?=nil,currency:String?=nil,available:Bool?=nil,
                               quota:Double?=nil,quotaLabel:String?=nil,
                               billingMode:String="subscription",monthlyCost:Double?=nil,billingCurrency:String="USD",
                               models:[String]=[],modelCount:Int=0) -> [String:Any] {
        let now=Date()
        return ["key":"agent:"+id,"provider":"agent:"+id,"agentId":id,"custom":true,"mode":mode,
                "title":name,"subtitle":subtitle,"state":state,"message":message,
                "source":mode=="api" ? "自定义 API 检测" : "本机 Agent 检测",
                "collectedAt":uISO(now),
                "week":NSNull(),"short":NSNull(),"weekReset":NSNull(),"shortReset":NSNull(),"resetAt":NSNull(),
                "balance":uOpt(balance),"currency":(currency as Any?) ?? NSNull(),"available":(available as Any?) ?? NSNull(),
                "quota":uOpt(quota),"quotaLabel":(quotaLabel as Any?) ?? NSNull(),
                "billingMode":billingMode,"monthlyCost":uOpt(monthlyCost),"billingCurrency":billingCurrency,
                "models":models,"modelCount":modelCount]
    }

    private func resolvedBilling(_ agent:[String:Any],defaultMode:String) -> (String,Double?,String) {
        let raw=agent["billingMode"] as? String ?? "auto"
        let mode=(raw=="auto" || raw.isEmpty) ? defaultMode : raw
        let cost=uNum(agent["monthlyCost"]) ?? (mode=="free_local" ? 0.0 : nil)
        let cur=(agent["billingCurrency"] as? String) ?? (agent["currency"] as? String) ?? "USD"
        return (mode,cost,cur.uppercased()=="CNY" ? "CNY" : "USD")
    }

    private func collectCustomAgent(_ agent:[String:Any],_ done:@escaping ([String:Any],[[String:Any]])->Void) {
        let id=agent["id"] as? String ?? ""
        let name=agent["name"] as? String ?? "Agent"
        let mode=agent["mode"] as? String ?? "local"
        if mode=="local" {
            let appPath=agent["appPath"] as? String ?? ""
            let credPath=agent["credentialPath"] as? String ?? ""
            let credKey=agent["credentialKey"] as? String ?? ""
            let envVar=agent["envVar"] as? String ?? ""
            let fm=FileManager.default

            var appChecked=false,appFound=false
            var credChecked=false,credFound=false,credKeyMissing=false
            var envChecked=false,envFound=false

            if !appPath.isEmpty {
                appChecked=true
                appFound=findLocalAppOrBinary(appPath)
            }
            if !credPath.isEmpty {
                credChecked=true
                let full=expandUserPath(credPath)
                var isDir:ObjCBool=false
                if fm.fileExists(atPath:full,isDirectory:&isDir) {
                    if isDir.boolValue {
                        credFound=true
                    } else if let attrs=try? fm.attributesOfItem(atPath:full),
                              let size=(attrs[.size] as? NSNumber)?.intValue,size>0 {
                        if credKey.isEmpty {
                            credFound=true
                        } else if size<2_000_000,let data=try? Data(contentsOf:URL(fileURLWithPath:full)),
                                  let json=try? JSONSerialization.jsonObject(with:data),
                                  let val=jsonValue(in:json,path:credKey),isNonEmptyJSONValue(val) {
                            credFound=true
                        } else {
                            credKeyMissing=true
                        }
                    }
                }
            }
            if !envVar.isEmpty {
                envChecked=true
                if let val=ProcessInfo.processInfo.environment[envVar],!val.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                    envFound=true
                }
            }

            var passed:[String]=[]
            var missing:[String]=[]
            if appChecked { if appFound { passed.append("已安装") } else { missing.append("未找到应用/CLI") } }
            if credChecked {
                if credFound { passed.append("检测到本机凭据") }
                else if credKeyMissing { missing.append("凭据缺少字段 \(credKey)") }
                else { missing.append("未检测到凭据文件") }
            }
            if envChecked { if envFound { passed.append("环境变量 \(envVar) 已设置") } else { missing.append("未设置 \(envVar)") } }

            let authConfigured=credChecked || envChecked
            let authOK=(credChecked && credFound) || (envChecked && envFound)
            let state:String
            let message:String
            if (!appChecked || appFound) && (!authConfigured || authOK) {
                state="ok"
                message=passed.joined(separator:" · ")
            } else if appChecked && appFound && authConfigured && !authOK {
                state="login"
                message="已安装 · "+missing.joined(separator:"，")
            } else if !appChecked && credKeyMissing {
                state="login"
                message=missing.joined(separator:"，")
            } else {
                state="missing"
                message=missing.joined(separator:"，")
            }
            let (bMode,bCost,bCur)=resolvedBilling(agent,defaultMode:"subscription")
            var localModels:[String]=[]
            var isDiskModelStore=false
            let home=FileManager.default.homeDirectoryForCurrentUser.path
            if id=="auto-huggingface" || credPath.contains("huggingface/hub") {
                isDiskModelStore=true
                localModels=scanHuggingFaceModels(home:home)
            } else if id=="auto-llamacpp" {
                isDiskModelStore=true
                localModels=scanDirModelFiles([home+"/.cache/llama.cpp",home+"/models",home+"/Models"])
            } else if id=="auto-whispercpp" {
                isDiskModelStore=true
                localModels=scanDirModelFiles([home+"/.cache/whisper"])
            }
            let effectiveMode=isDiskModelStore ? "free_local" : bMode
            let effectiveCost=isDiskModelStore ? 0.0 : bCost
            let subtitle=effectiveMode=="free_local" ? "本地免费模型" : effectiveMode=="payg" ? "按量计费" : "本机订阅"
            let finalState=(isDiskModelStore && !localModels.isEmpty) ? "ok" : state
            var finalMsg=message
            if isDiskModelStore && !localModels.isEmpty {
                let preview=localModels.prefix(3).joined(separator:"、")+(localModels.count>3 ? " 等" : "")
                finalMsg="发现 \(localModels.count) 个本地模型（\(preview)）"
            } else if isDiskModelStore && finalState=="ok" {
                finalMsg="引擎已安装 · 暂未发现本地模型文件"
            }
            let quotaVal:Double?=(effectiveMode=="free_local" && finalState=="ok") ? 100.0 : nil
            let quotaLbl:String?=(effectiveMode=="free_local" && finalState=="ok") ? "本地不限" : nil
            let row=customAccount(id,name,"local",finalState,subtitle,finalMsg,
                                  quota:quotaVal,quotaLabel:quotaLbl,
                                  billingMode:effectiveMode,monthlyCost:effectiveCost,billingCurrency:bCur,
                                  models:Array(localModels.prefix(12)),modelCount:localModels.count)
            done(customProvider(id,name,"local",finalState,finalMsg),[row])
            return
        }

        // API mode
        let endpoint=agent["endpoint"] as? String ?? ""
        let authType=agent["authType"] as? String ?? "bearer"
        let headerName=agent["headerName"] as? String ?? ""
        let extraHeader=agent["extraHeader"] as? String ?? ""
        let balancePath=agent["balancePath"] as? String ?? ""
        let quotaPath=agent["quotaPath"] as? String ?? ""
        let currency=(agent["currency"] as? String ?? "USD").uppercased()
        guard let url=validateEndpoint(endpoint) else {
            let msg="接口地址无效，请检查设置。"
            let (bMode,bCost,bCur)=resolvedBilling(agent,defaultMode:"payg")
            done(customProvider(id,name,"api","error",msg),[customAccount(id,name,"api","error","API 检测",msg,billingMode:bMode,monthlyCost:bCost,billingCurrency:bCur)])
            return
        }
        let isLocalHost=["127.0.0.1","localhost","::1"].contains(url.host?.lowercased() ?? "")
        let (bMode,bCost,bCur)=resolvedBilling(agent,defaultMode:isLocalHost ? "free_local" : "payg")
        let secret=resolvedSecret(for:agent)
        if authType != "none" && (secret==nil || secret!.isEmpty) {
            let msg="未配置 API Key；点此填写后自动检测。"
            done(customProvider(id,name,"api","unconfigured",msg),[customAccount(id,name,"api","unconfigured","API 检测",msg,billingMode:bMode,monthlyCost:bCost,billingCurrency:bCur)])
            return
        }
        var request=URLRequest(url:url)
        request.timeoutInterval=10
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        if let secret=secret,!secret.isEmpty {
            if authType=="bearer" { request.setValue("Bearer "+secret,forHTTPHeaderField:"Authorization") }
            else if authType=="x-api-key" { request.setValue(secret,forHTTPHeaderField:"x-api-key") }
            else if authType=="header",!headerName.isEmpty { request.setValue(secret,forHTTPHeaderField:headerName) }
        }
        if let extras=parseExtraHeaders(extraHeader).0 {
            for (k,v) in extras { request.setValue(v,forHTTPHeaderField:k) }
        }
        fetch(request) { body,status,error in
            if status==401 || status==403 {
                let msg="API Key 无效或已失效（HTTP \(status)），请点此更新。"
                done(self.customProvider(id,name,"api","login",msg),[self.customAccount(id,name,"api","login","API 检测",msg,billingMode:bMode,monthlyCost:bCost,billingCurrency:bCur)])
                return
            }
            if status==429 {
                let msg="接口限流或额度不足（HTTP 429）"
                done(self.customProvider(id,name,"api","quota",msg),[self.customAccount(id,name,"api","quota","API 检测",msg,quota:0,quotaLabel:"接口限流",billingMode:bMode,monthlyCost:bCost,billingCurrency:bCur)])
                return
            }
            guard (200...299).contains(status) else {
                // Offline disk fallback for LM Studio and Ollama so local models still show even when server is stopped.
                let home=FileManager.default.homeDirectoryForCurrentUser.path
                var diskModels:[String]=[]
                if isLocalHost && (id=="auto-lmstudio" || endpoint.contains(":1234")) {
                    diskModels=self.scanLMStudioDiskModels(home:home)
                } else if isLocalHost && (id=="auto-ollama" || endpoint.contains(":11434")) {
                    diskModels=self.scanOllamaDiskModels(home:home)
                }
                if !diskModels.isEmpty {
                    let preview=diskModels.prefix(3).joined(separator:"、")+(diskModels.count>3 ? " 等" : "")
                    let msg="已发现 \(diskModels.count) 个本机模型（\(preview)）· 服务未启动"
                    let row=self.customAccount(id,name,"api","ok","本地免费模型",msg,quota:100.0,quotaLabel:"本地不限",
                                               billingMode:"free_local",monthlyCost:0.0,billingCurrency:bCur,
                                               models:Array(diskModels.prefix(12)),modelCount:diskModels.count)
                    done(self.customProvider(id,name,"api","ok",msg),[row])
                    return
                }
                let state=status==0 ? "offline" : "error"
                let msg=status==0 ? (error ?? "暂时无法连接检测接口") : "接口返回 HTTP \(status)"
                done(self.customProvider(id,name,"api",state,msg),[self.customAccount(id,name,"api",state,isLocalHost ? "本地模型服务" : "API 检测",msg,billingMode:bMode,monthlyCost:bCost,billingCurrency:bCur)])
                return
            }
            var detectedModels:[String]=[]
            var modelTotal=0
            if let body=body,let arr=body["models"] as? [[String:Any]],!arr.isEmpty {
                modelTotal=arr.count
                detectedModels=arr.compactMap{ $0["name"] as? String }.prefix(12).map{ $0 }
            } else if let body=body,let arr=body["data"] as? [Any],!arr.isEmpty {
                modelTotal=arr.count
                detectedModels=arr.compactMap{ ($0 as? [String:Any])?["id"] as? String }.prefix(12).map{ $0 }
            }
            if isLocalHost {
                let home=FileManager.default.homeDirectoryForCurrentUser.path
                let extra=endpoint.contains(":1234") ? self.scanLMStudioDiskModels(home:home) : (endpoint.contains(":11434") ? self.scanOllamaDiskModels(home:home) : [])
                for m in extra where !detectedModels.contains(m) { detectedModels.append(m) }
                modelTotal=max(modelTotal,detectedModels.count)
                detectedModels=Array(detectedModels.prefix(12))
            }
            if !balancePath.isEmpty,let body=body,let raw=self.jsonValue(in:body,path:balancePath),let total=uNum(raw) {
                let rounded=uRound(total)
                let avail=total>0
                let state=avail ? "ok" : "quota"
                let msg=avail ? "余额可用 · \(currency) \(String(format:"%.2f",total))" : "余额不足 · \(currency) \(String(format:"%.2f",total))"
                let row=self.customAccount(id,name,"api",state,"API 余额",msg,balance:rounded,currency:currency,available:avail,
                                           billingMode:bMode,monthlyCost:bCost,billingCurrency:bCur,models:detectedModels,modelCount:modelTotal)
                done(self.customProvider(id,name,"api",state,msg),[row])
                return
            }
            if !quotaPath.isEmpty,let body=body,let raw=self.jsonValue(in:body,path:quotaPath),let qVal=uNum(raw) {
                let clamped=uRound(max(0,min(100,qVal)))
                let state=clamped>0 ? "ok" : "quota"
                let msg="剩余额度 \(Int(clamped.rounded()))%"
                let row=self.customAccount(id,name,"api",state,"API 额度",msg,quota:clamped,quotaLabel:"剩余额度",
                                           billingMode:bMode,monthlyCost:bCost,billingCurrency:bCur,models:detectedModels,modelCount:modelTotal)
                done(self.customProvider(id,name,"api",state,msg),[row])
                return
            }
            var msg="API 连通正常（HTTP \(status)）"
            if !balancePath.isEmpty {
                msg="API 连通正常（HTTP \(status)，未读取到字段 \(balancePath)）"
            } else if modelTotal>0 {
                let preview=detectedModels.prefix(3).joined(separator:"、")+(modelTotal>3 ? " 等" : "")
                msg=(isLocalHost ? "发现 \(modelTotal) 个本机模型" : "API 连通正常 · 可见 \(modelTotal) 个模型")+(preview.isEmpty ? "" : "（\(preview)）")
            }
            let localQuota:Double?=(isLocalHost || bMode=="free_local") ? 100.0 : nil
            let localQuotaLabel:String?=(isLocalHost || bMode=="free_local") ? "本地不限" : nil
            let sub=(isLocalHost || bMode=="free_local") ? "本地免费模型" : "API 检测"
            let row=self.customAccount(id,name,"api","ok",sub,msg,quota:localQuota,quotaLabel:localQuotaLabel,
                                       billingMode:bMode,monthlyCost:bCost,billingCurrency:bCur,models:detectedModels,modelCount:modelTotal)
            done(self.customProvider(id,name,"api","ok",msg),[row])
        }
    }

    private func probeLocalJSON(_ urlString:String,_ done:@escaping ([String:Any]?)->Void) {
        guard let url=URL(string:urlString) else { done(nil);return }
        var req=URLRequest(url:url)
        req.timeoutInterval=1.2
        req.setValue("application/json",forHTTPHeaderField:"Accept")
        session.dataTask(with:req){ data,response,_ in
            guard (response as? HTTPURLResponse)?.statusCode==200,let data=data,data.count<2_000_000,
                  let obj=try? JSONSerialization.jsonObject(with:data) as? [String:Any] else {
                done(nil);return
            }
            done(obj)
        }.resume()
    }

    private func scanLMStudioDiskModels(home:String) -> [String] {
        var found:[String]=[]
        let fm=FileManager.default
        let lmsPath=home+"/.lmstudio/bin/lms"
        if fm.isExecutableFile(atPath:lmsPath) {
            let task=Process(),pipe=Pipe()
            task.executableURL=URL(fileURLWithPath:lmsPath)
            task.arguments=["ls","--json"]
            task.standardOutput=pipe;task.standardError=FileHandle.nullDevice;task.standardInput=FileHandle.nullDevice
            if (try? task.run()) != nil {
                let timer=DispatchWorkItem{ if task.isRunning { task.terminate() } }
                DispatchQueue.global().asyncAfter(deadline:.now()+4,execute:timer)
                let data=pipe.fileHandleForReading.readDataToEndOfFile()
                task.waitUntilExit();timer.cancel()
                if let arr=try? JSONSerialization.jsonObject(with:data) as? [[String:Any]] {
                    for item in arr {
                        if let key=item["modelKey"] as? String,!key.isEmpty,!found.contains(key) { found.append(key) }
                    }
                }
            }
        }
        let modelsRoot=home+"/.lmstudio/models"
        if let pubs=try? fm.contentsOfDirectory(atPath:modelsRoot) {
            for pub in pubs where !pub.hasPrefix(".") {
                let pubDir=(modelsRoot as NSString).appendingPathComponent(pub)
                if let repos=try? fm.contentsOfDirectory(atPath:pubDir) {
                    for repo in repos where !repo.hasPrefix(".") {
                        let name=pub+"/"+repo
                        if !found.contains(where:{ $0.lowercased()==name.lowercased() || $0.lowercased().contains(repo.lowercased().replacingOccurrences(of:"-mlx-4bit",with:"")) }) {
                            found.append(name)
                        }
                    }
                }
            }
        }
        return found
    }

    private func scanOllamaDiskModels(home:String) -> [String] {
        let fm=FileManager.default
        let root=home+"/.ollama/models/manifests"
        guard fm.fileExists(atPath:root),let enumerator=fm.enumerator(atPath:root) else { return [] }
        var found:[String]=[]
        while let rel=enumerator.nextObject() as? String {
            let full=(root as NSString).appendingPathComponent(rel)
            var isDir:ObjCBool=false
            if fm.fileExists(atPath:full,isDirectory:&isDir),!isDir.boolValue {
                let parts=rel.split(separator:"/").map(String.init)
                if parts.count>=2 {
                    let modelName=parts[parts.count-2]+":"+parts[parts.count-1]
                    if !found.contains(modelName) { found.append(modelName) }
                }
            }
        }
        return found
    }

    private func scanHuggingFaceModels(home:String) -> [String] {
        let fm=FileManager.default
        let hub=home+"/.cache/huggingface/hub"
        guard let entries=try? fm.contentsOfDirectory(atPath:hub) else { return [] }
        return entries.filter{ $0.hasPrefix("models--") }.sorted().map{ entry in
            String(entry.dropFirst("models--".count)).replacingOccurrences(of:"--",with:"/")
        }
    }

    private func scanDirModelFiles(_ dirs:[String]) -> [String] {
        let fm=FileManager.default
        let exts:Set<String>=["gguf","bin","safetensors","mlx"]
        var found:[String]=[]
        for dir in dirs where fm.fileExists(atPath:dir) {
            guard let items=try? fm.contentsOfDirectory(atPath:dir) else { continue }
            for item in items where !item.hasPrefix(".") {
                let ext=(item as NSString).pathExtension.lowercased()
                if exts.contains(ext),!found.contains(item) { found.append(item) }
            }
        }
        return found.sorted()
    }

    private func resolveCandidate(_ spec:String,home:String,env:[String:String]) -> Bool {
        let fm=FileManager.default
        if spec.hasPrefix("~/") {
            return fm.fileExists(atPath:home+"/"+String(spec.dropFirst(2)))
        }
        if spec.hasPrefix("/") {
            return fm.fileExists(atPath:spec)
        }
        guard !spec.isEmpty,!spec.contains("..") else { return false }
        var dirs=["/opt/homebrew/bin","/usr/local/bin",home+"/.local/bin",home+"/.lmstudio/bin",home+"/.npm-global/bin",home+"/.bun/bin","/usr/bin"]
        if let path=env["PATH"] {
            for dir in path.split(separator:":").map(String.init) where !dir.isEmpty && !dirs.contains(dir) {
                dirs.append(dir)
            }
        }
        return dirs.contains{ fm.isExecutableFile(atPath:($0 as NSString).appendingPathComponent(spec)) }
    }

    func discoverLocalAgents(homeOverride:String?=nil,appDirsOverride:[String]?=nil,envOverride:[String:String]?=nil,probeLocalPorts:Bool=true,
                             _ done:@escaping ([String:Any],[String],Int)->Void) {
        queue.async {
            if let fixture=self.fixture {
                let value=self.fixturePayload(fixture)
                DispatchQueue.main.async{ done(value,[],0) }
                return
            }
            let home=homeOverride ?? FileManager.default.homeDirectoryForCurrentUser.path
            let appDirs=appDirsOverride ?? ["/Applications",home+"/Applications"]
            let env=envOverride ?? ProcessInfo.processInfo.environment
            func appPaths(_ appName:String,_ clis:[String]) -> [String] {
                appDirs.map{ ($0 as NSString).appendingPathComponent(appName) }+clis
            }

            let group=DispatchGroup(),lock=NSLock()
            var ollamaBody:[String:Any]?
            var lmStudioBody:[String:Any]?
            if probeLocalPorts {
                group.enter()
                self.probeLocalJSON("http://127.0.0.1:11434/api/tags") { obj in
                    lock.lock();ollamaBody=obj;lock.unlock();group.leave()
                }
                group.enter()
                self.probeLocalJSON("http://127.0.0.1:1234/v1/models") { obj in
                    lock.lock();lmStudioBody=obj;lock.unlock();group.leave()
                }
            }

            group.notify(queue:self.queue) {
                var discovered:[[String:Any]]=[]

                // 1. Local model runtimes & local model caches (Ollama, LM Studio, Hugging Face/MLX, llama.cpp, whisper.cpp)
                let ollamaDisk=self.scanOllamaDiskModels(home:home)
                let ollamaInstalled=appPaths("Ollama.app",["ollama"]).contains{ self.resolveCandidate($0,home:home,env:env) }
                if ollamaBody != nil || ollamaInstalled || !ollamaDisk.isEmpty {
                    let apiModels=uRows(ollamaBody?["models"]).compactMap{ $0["name"] as? String }
                    let firstModel=apiModels.first ?? ollamaDisk.first ?? ""
                    discovered.append([
                        "id":"auto-ollama","name":"Ollama","mode":"api",
                        "endpoint":"http://127.0.0.1:11434/api/tags","authType":"none",
                        "headerName":"","extraHeader":"","balancePath":"","quotaPath":"","currency":"USD",
                        "billingMode":"free_local","monthlyCost":0.0,"billingCurrency":"USD",
                        "chatEndpoint":"http://127.0.0.1:11434/v1/chat/completions",
                        "chatModel":firstModel
                    ])
                }
                let lmsDisk=self.scanLMStudioDiskModels(home:home)
                let lmsInstalled=appPaths("LM Studio.app",["lms"]).contains{ self.resolveCandidate($0,home:home,env:env) }
                if lmStudioBody != nil || lmsInstalled || !lmsDisk.isEmpty {
                    let apiModels=uRows(lmStudioBody?["data"]).compactMap{ $0["id"] as? String }
                    let firstModel=apiModels.first ?? lmsDisk.first ?? ""
                    discovered.append([
                        "id":"auto-lmstudio","name":"LM Studio","mode":"api",
                        "endpoint":"http://127.0.0.1:1234/v1/models","authType":"none",
                        "headerName":"","extraHeader":"","balancePath":"","quotaPath":"","currency":"USD",
                        "billingMode":"free_local","monthlyCost":0.0,"billingCurrency":"USD",
                        "chatEndpoint":"http://127.0.0.1:1234/v1/chat/completions",
                        "chatModel":firstModel
                    ])
                }
                let hfModels=self.scanHuggingFaceModels(home:home)
                if !hfModels.isEmpty {
                    discovered.append([
                        "id":"auto-huggingface","name":"Hugging Face / MLX","mode":"local",
                        "appPath":"","credentialPath":"~/.cache/huggingface/hub",
                        "credentialKey":"","envVar":"",
                        "billingMode":"free_local","monthlyCost":0.0,"billingCurrency":"USD"
                    ])
                }
                let llamaInstalled=["llama-server","llama-cli"].first{ self.resolveCandidate($0,home:home,env:env) }
                let llamaFiles=self.scanDirModelFiles([home+"/.cache/llama.cpp",home+"/models",home+"/Models"])
                if llamaInstalled != nil || !llamaFiles.isEmpty {
                    discovered.append([
                        "id":"auto-llamacpp","name":"llama.cpp","mode":"local",
                        "appPath":llamaInstalled ?? "llama-server","credentialPath":llamaFiles.isEmpty ? "" : "~/.cache/llama.cpp",
                        "credentialKey":"","envVar":"",
                        "billingMode":"free_local","monthlyCost":0.0,"billingCurrency":"USD"
                    ])
                }
                let whisperInstalled=["whisper-cli","whisper"].first{ self.resolveCandidate($0,home:home,env:env) }
                let whisperFiles=self.scanDirModelFiles([home+"/.cache/whisper"])
                if whisperInstalled != nil || !whisperFiles.isEmpty {
                    discovered.append([
                        "id":"auto-whispercpp","name":"whisper.cpp","mode":"local",
                        "appPath":whisperInstalled ?? "whisper-cli","credentialPath":whisperFiles.isEmpty ? "" : "~/.cache/whisper",
                        "credentialKey":"","envVar":"",
                        "billingMode":"free_local","monthlyCost":0.0,"billingCurrency":"USD"
                    ])
                }

                // 2. Installed local AI Agents / IDEs / Desktop Clients / CLIs
                let localSpecs:[(id:String,name:String,apps:[String],creds:[String],credKey:String,envVar:String,requireCred:Bool)]=[
                    ("auto-minimax","MiniMax Code",appPaths("MiniMax Code.app",[])+appPaths("MiniMax.app",[])+appPaths("MiniMax Agent.app",[]),["~/Library/Application Support/MiniMax","~/.minimax"],"","MINIMAX_API_KEY",false),
                    ("auto-astrbot","AstrBot",appPaths("AstrBot.app",[]),["~/Library/Application Support/AstrBot","~/.astrbot"],"","",false),
                    ("auto-deepseek-app","DeepSeek Harness",appPaths("DeepSeek Harness.app",[]),["~/Library/Application Support/@deepseek-ai"],"","",false),
                    ("auto-claude-desktop","Claude Desktop",appPaths("Claude.app",[]),["~/Library/Application Support/Claude"],"","",false),
                    ("auto-chatgpt-desktop","ChatGPT Desktop",appPaths("ChatGPT.app",[]),["~/Library/Application Support/OpenAI"],"","",false),
                    ("auto-gemini","Gemini CLI",["gemini"],["~/.gemini/oauth_creds.json"],"access_token","GEMINI_API_KEY",false),
                    ("auto-cursor","Cursor",appPaths("Cursor.app",["cursor"]),["~/Library/Application Support/Cursor/User/globalStorage/state.vscdb","~/.cursor"],"","",false),
                    ("auto-windsurf","Windsurf",appPaths("Windsurf.app",["windsurf"]),["~/Library/Application Support/Windsurf","~/.codeium/windsurf"],"","",false),
                    ("auto-copilot","GitHub Copilot",["gh"],["~/.config/github-copilot/hosts.json","~/.config/github-copilot/apps.json"],"","",true),
                    ("auto-opencode","OpenCode",["opencode"],["~/.local/share/opencode","~/.config/opencode"],"","",false),
                    ("auto-aider","Aider",["aider"],["~/.aider.conf.yml"],"","",false),
                    ("auto-openclaw","OpenClaw",["openclaw"],["~/.openclaw"],"","",false),
                    ("auto-kiro","Kiro",appPaths("Kiro.app",["kiro"]),["~/Library/Application Support/Kiro"],"","",false),
                    ("auto-trae","Trae",appPaths("Trae.app",["trae"]),["~/Library/Application Support/Trae"],"","",false),
                    ("auto-zed","Zed AI",appPaths("Zed.app",["zed"]),["~/.config/zed/settings.json"],"","",false),
                    ("auto-cherrystudio","Cherry Studio",appPaths("Cherry Studio.app",[]),["~/Library/Application Support/CherryStudio"],"","",false),
                    ("auto-chatbox","Chatbox",appPaths("Chatbox.app",[]),["~/Library/Application Support/xyz.chatboxapp.app"],"","",false),
                    ("auto-jan","Jan",appPaths("Jan.app",[]),["~/Library/Application Support/Jan","~/jan"],"","",false),
                    ("auto-doubao","豆包",appPaths("豆包.app",[])+appPaths("Doubao.app",[]),["~/Library/Application Support/Doubao"],"","",false),
                    ("auto-kimi-app","Kimi Desktop",appPaths("Kimi.app",[]),["~/Library/Application Support/Kimi"],"","",false),
                    ("auto-yuanbao","腾讯元宝",appPaths("腾讯元宝.app",[])+appPaths("Yuanbao.app",[]),["~/Library/Application Support/Yuanbao"],"","",false),
                    ("auto-continue","Continue",[],["~/.continue/config.yaml","~/.continue/config.json"],"","",true)
                ]
                for spec in localSpecs {
                    let foundApp=spec.apps.first{ self.resolveCandidate($0,home:home,env:env) }
                    let foundCred=spec.creds.first{ self.resolveCandidate($0,home:home,env:env) }
                    let hasEnv=(!spec.envVar.isEmpty && !(env[spec.envVar]?.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ?? true))
                    if spec.requireCred {
                        guard foundCred != nil else { continue }
                    } else {
                        guard foundApp != nil || foundCred != nil || hasEnv else { continue }
                    }
                    let chosenApp=foundApp ?? ""
                    let chosenCred=foundCred ?? ""
                    let chosenKey=(chosenCred.hasSuffix("oauth_creds.json") ? spec.credKey : "")
                    let chosenEnv=hasEnv ? spec.envVar : ""
                    discovered.append([
                        "id":spec.id,"name":spec.name,"mode":"local",
                        "appPath":chosenApp,"credentialPath":chosenCred,
                        "credentialKey":chosenKey,"envVar":chosenEnv,
                        "billingMode":"subscription","billingCurrency":(spec.id=="auto-minimax"||spec.id=="auto-doubao"||spec.id=="auto-kimi-app"||spec.id=="auto-yuanbao"||spec.id=="auto-deepseek-app") ? "CNY" : "USD"
                    ])
                }

                // Clean up obsolete auto-antigravity (superseded by native agy collector) and false-positive auto-gemini
                self.customAgents.removeAll{ ($0["id"] as? String)=="auto-antigravity" }
                if !discovered.contains(where:{ ($0["id"] as? String)=="auto-gemini" }) {
                    self.customAgents.removeAll{ ($0["id"] as? String)=="auto-gemini" }
                }

                // 3. API keys already present in local environment
                let envSpecs:[(id:String,name:String,envVar:String,endpoint:String,auth:String,extra:String,bal:String,cur:String,chat:String,model:String)]=[
                    ("auto-openai","OpenAI API","OPENAI_API_KEY","https://api.openai.com/v1/models","bearer","","","USD","https://api.openai.com/v1/chat/completions","gpt-4o-mini"),
                    ("auto-anthropic","Anthropic API","ANTHROPIC_API_KEY","https://api.anthropic.com/v1/models","x-api-key","anthropic-version: 2023-06-01","","USD","",""),
                    ("auto-openrouter","OpenRouter","OPENROUTER_API_KEY","https://openrouter.ai/api/v1/key","bearer","","data.limit_remaining","USD","https://openrouter.ai/api/v1/chat/completions","openai/gpt-4o-mini"),
                    ("auto-kimi","Kimi · Moonshot","MOONSHOT_API_KEY","https://api.moonshot.cn/v1/users/me/balance","bearer","","data.available_balance","CNY","https://api.moonshot.cn/v1/chat/completions","moonshot-v1-8k"),
                    ("auto-zhipu","智谱 GLM","ZHIPU_API_KEY","https://open.bigmodel.cn/api/paas/v4/models","bearer","","","CNY","https://open.bigmodel.cn/api/paas/v4/chat/completions","glm-4-flash"),
                    ("auto-qwen","通义千问","DASHSCOPE_API_KEY","https://dashscope.aliyuncs.com/compatible-mode/v1/models","bearer","","","CNY","https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions","qwen-plus")
                ]
                for spec in envSpecs {
                    guard let val=env[spec.envVar],!val.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { continue }
                    discovered.append([
                        "id":spec.id,"name":spec.name,"mode":"api",
                        "endpoint":spec.endpoint,"authType":spec.auth,
                        "headerName":"","extraHeader":spec.extra,
                        "balancePath":spec.bal,"currency":spec.cur,
                        "chatEndpoint":spec.chat,"chatModel":spec.model,
                        "secretEnvVar":spec.envVar
                    ])
                }

                // Merge discovered entries into customAgents without duplicates
                var added:[String]=[]
                for item in discovered {
                    let id=item["id"] as? String ?? ""
                    let name=item["name"] as? String ?? ""
                    if let existingIdx=self.customAgents.firstIndex(where:{
                        ($0["id"] as? String)==id || ($0["name"] as? String)?.lowercased()==name.lowercased()
                    }) {
                        if let newModel=item["chatModel"] as? String,!newModel.isEmpty,
                           (self.customAgents[existingIdx]["chatModel"] as? String ?? "").isEmpty {
                            self.customAgents[existingIdx]["chatModel"]=newModel
                        }
                        continue
                    }
                    if self.customAgents.count>=30 { break }
                    self.customAgents.append(item)
                    added.append(name)
                }
                self.save()

                // Immediately check all custom agents + native Antigravity CLI quota so statuses and models appear right away
                let toCheck=self.customAgents
                let checkGroup=DispatchGroup(),checkLock=NSLock()
                var newProviders:[[String:Any]]=[]
                var newAccounts:[[String:Any]]=[]
                var agyProvider:[String:Any]?
                var agyAccounts:[[String:Any]]=[]
                if homeOverride == nil {
                    checkGroup.enter()
                    self.collectAntigravity { p,accs in
                        checkLock.lock();agyProvider=p;agyAccounts=accs;checkLock.unlock()
                        checkGroup.leave()
                    }
                }
                for agent in toCheck {
                    checkGroup.enter()
                    self.collectCustomAgent(agent) { p,accs in
                        checkLock.lock();newProviders.append(p);newAccounts.append(contentsOf:accs);checkLock.unlock()
                        checkGroup.leave()
                    }
                }
                checkGroup.notify(queue:self.queue) {
                    let customOrder=self.customAgents.compactMap{ ($0["id"] as? String).map{ "agent:"+$0 } }
                    let order=["codex","claude","antigravity","deepseek","life"]+customOrder
                    self.lastProviders.removeAll{ ($0["id"] as? String ?? "").hasPrefix("agent:") }
                    self.lastProviders.append(contentsOf:newProviders)
                    if let agyP=agyProvider {
                        self.lastProviders.removeAll{ ($0["id"] as? String)=="antigravity" }
                        self.lastProviders.append(agyP)
                    }
                    self.lastProviders.sort{ a,b in
                        let pa=order.firstIndex(of:a["id"] as? String ?? "") ?? 99
                        let pb=order.firstIndex(of:b["id"] as? String ?? "") ?? 99
                        return pa<pb
                    }
                    self.lastAccounts.removeAll{ ($0["provider"] as? String ?? "").hasPrefix("agent:") }
                    self.lastAccounts.append(contentsOf:newAccounts)
                    if agyProvider != nil {
                        self.lastAccounts.removeAll{ ($0["provider"] as? String)=="antigravity" }
                        self.lastAccounts.append(contentsOf:agyAccounts)
                    }
                    self.lastAccounts.sort{ a,b in
                        let pa=order.firstIndex(of:a["provider"] as? String ?? "") ?? 99
                        let pb=order.firstIndex(of:b["provider"] as? String ?? "") ?? 99
                        if pa != pb { return pa<pb }
                        return (a["title"] as? String ?? "") < (b["title"] as? String ?? "")
                    }
                    let now=Date()
                    self.record(newAccounts+agyAccounts,at:now)
                    self.lastAt=uISO(now)
                    self.save()
                    let value=self.payload(accounts:self.lastAccounts,providers:self.lastProviders,at:self.lastAt)
                    DispatchQueue.main.async{ done(value,added,discovered.count+(agyAccounts.isEmpty ? 0 : 1)) }
                }
            }
        }
    }
}

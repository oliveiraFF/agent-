import Cocoa
import Foundation
typealias Object = [String:Any]
func dict(_ any: Any?) -> Object { any as? Object ?? [:] }
func rows(_ any: Any?) -> [Object] { any as? [Object] ?? [] }
func keep(_ item:Object, _ keys:String) -> Object {
    let allowed = Set(keys.split(separator:" ").map(String.init))
    return item.filter { allowed.contains($0.key) }
}

// The dashboard also sends connection details and a write token. Neither belongs in the UI or its cache.
func projected(_ response:Object) -> Object? {
    let source = dict(response["snapshot"])
    guard let at = source["collectedAt"] as? String, !at.isEmpty else { return nil }
    var out:Object = ["at":at,"fresh":dict(response["freshness"])["state"] as? String ?? "unknown",
                      "errors":rows(source["errors"]).count, "failed":rows(source["failedUnits"]).map{keep($0,"Id Result ActiveState")},
                      "host":keep(dict(source["host"]),"system uptime kernel"), "health":dict(source["health"])]
    let resources = dict(source["resources"])
    out["resources"] = keep(resources,"load disk mounts memory")
    out["services"] = rows(source["services"]).map{keep($0,"Id ActiveState SubState Result NRestarts ExecMainStatus ExecMainExitTimestamp ExecMainStartTimestamp UnitFileState LastTriggerUSec NextElapseUSecRealtime MemoryCurrent MemoryMax")}
    out["containers"] = rows(source["containers"]).map { container in
        var item = keep(container,"Names Image State Status Ports")
        item["metrics"] = keep(dict(container["metrics"]),"cpu memory memoryPercent at")
        return item
    }
    out["findings"] = rows(response["findings"]).map{keep($0,"id severity title detail page")}
    out["history"] = rows(response["history"]).suffix(1440).map{keep($0,"at memory disk load")}
    out["checks"] = rows(response["tasks"]).map{keep($0,"id title cadence period checkedAt detail")}
    out["certs"] = rows(source["certificates"]).map{keep($0,"domain expiresAt")}
    out["projects"] = rows(response["projects"]).map{ item in
        var p = keep(item,"id name kind description service services containerPrefix port path backup")
        let path = item["path"] as? String ?? ""
        p["exists"] = dict(dict(source["paths"])[path])["exists"] as? Bool
        return p
    }
    out["db"] = rows(source["databaseServers"]).map{ item -> Object in
        var db = keep(item,"name checkedAt configured engine")
        db["cloud"] = keep(dict(item["cloudMonitoring"]),"status queriedAt sampledAt cpuPercent memoryPercent storagePercent storageTotalBytes storageUsedBytes vcpu memoryTotalBytes")
        db["databases"] = rows(item["databases"]).map{keep($0,"name status")}
        return db
    }
    out["backups"] = rows(source["backups"]).map{ item -> Object in
        var b=keep(item,"id count bytes latestAt oldestAt cleanup retentionDays")
        b["verification"]=keep(dict(item["verification"]),"ok checkedAt file")
        b["files"]=rows(item["files"]).map{keep($0,"name bytes modifiedAt")}
        return b
    }
    out["storageAt"]=dict(source["storage"])["checkedAt"]
    out["directories"]=rows(dict(source["storage"])["directories"]).map{keep($0,"path bytes")}
    return out
}

final class NoRedirect:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) { completionHandler(nil) }
}
final class Sources {
    let directory:URL
    let config:URL
    let cache:URL
    let library=KnowledgeBase()
    let lifeScript:URL?
    let session:URLSession
    let usage:UsageCenter
    init(folder:URL) {
        directory=folder
        config=folder.appendingPathComponent("workspace.json")
        cache=folder.appendingPathComponent("last-sample.json")
        let script=ProcessInfo.processInfo.environment["AGENT_CONSOLE_WORKBENCH_SCRIPT"]?.trimmingCharacters(in:.whitespacesAndNewlines)
        lifeScript=script.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath:($0 as NSString).expandingTildeInPath) }
        try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let c=URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies=false
        c.urlCache=nil
        c.timeoutIntervalForRequest=4
        c.timeoutIntervalForResource=6
        c.connectionProxyDictionary=[:]
        session=URLSession(configuration:c,delegate:NoRedirect(),delegateQueue:nil)
        usage=UsageCenter(folder:folder,lifeScript:lifeScript)
    }
    func load(_ file:URL) -> Object {
        guard let data=try? Data(contentsOf:file),let obj=try? JSONSerialization.jsonObject(with:data) else{return [:]}
        return dict(obj)
    }
    func save(_ object:Object, to file:URL) throws {
        let data=try JSONSerialization.data(withJSONObject:object,options:[.sortedKeys])
        try data.write(to:file,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
    }
    var dashboardURL:URL? {
        let input=load(config)["dashboardURL"] as? String ?? ProcessInfo.processInfo.environment["AGENT_CONSOLE_DASHBOARD_URL"] ?? ""
        guard let parts=URLComponents(string:input.trimmingCharacters(in:.whitespacesAndNewlines)),
              let host=parts.host, !host.isEmpty, parts.user==nil, parts.password==nil,
              parts.query==nil, parts.fragment==nil else { return nil }
        let scheme=parts.scheme?.lowercased()
        guard scheme=="https" || (scheme=="http" && ["127.0.0.1","localhost","::1","[::1]"].contains(host.lowercased())) else { return nil }
        return parts.url
    }
    func ops(_ done:@escaping (Object)->Void) {
        guard let base=dashboardURL else {
            done(["available":false,"fresh":"unconfigured","mac":localMachine()])
            return
        }
        let url=base.appendingPathComponent("api/state")
        session.dataTask(with:url){ data,response,_ in
            var result:Object=[:]
            if (response as? HTTPURLResponse)?.statusCode==200, let data=data, data.count<8_000_000,
               let obj=try? JSONSerialization.jsonObject(with:data),let snapshot=projected(dict(obj)) {
                if self.load(self.cache)["at"] as? String != snapshot["at"] as? String { try? self.save(snapshot,to:self.cache) }
                result=snapshot;result["available"]=true
            } else {result=self.load(self.cache);result["available"]=false;result["fresh"]="offline"}
            result["mac"]=self.localMachine()
            let payload=result
            DispatchQueue.main.async{done(payload)}
        }.resume()
    }
    func localMachine()->Object {
        let p=ProcessInfo.processInfo
        var o:Object=["cores":p.activeProcessorCount,"uptime":p.systemUptime,"ram":p.physicalMemory,
                      "version":p.operatingSystemVersionString]
        var st=vm_statistics64()
        var count=mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size/MemoryLayout<integer_t>.size)
        let kr=withUnsafeMutablePointer(to:&st){ptr in
            ptr.withMemoryRebound(to:integer_t.self,capacity:Int(count)){host_statistics64(mach_host_self(),HOST_VM_INFO64,$0,&count)}
        }
        if kr == KERN_SUCCESS {
            let used=UInt64(st.active_count)+UInt64(st.wire_count)+UInt64(st.compressor_page_count)
            o["ramUsed"]=min(p.physicalMemory,used*UInt64(vm_kernel_page_size))
        }
        if let attr=try? FileManager.default.attributesOfFileSystem(forPath:NSHomeDirectory()) {
            o["disk"]=attr[.systemSize]; o["free"]=attr[.systemFreeSize]
        }
        var load=[Double](repeating:0,count:3)
        if getloadavg(&load,3)==3 {o["load"]=load}
        return o
    }
    func knowledge(_ done:@escaping (Object)->Void) { library.scan(done) }
    func life(_ done:@escaping (Object)->Void) {
        workbench(["op":"overview"]) { response in
            var result=keep(response,"instances countries error")
            result["at"]=ISO8601DateFormatter().string(from:Date())
            result["state"]=(response["ok"] as? Bool==true) ? "ok" : (response["state"] as? String ?? "offline")
            done(result)
        }
    }
}

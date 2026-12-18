import Cocoa
import WebKit
extension App {
    func runQA() {
        Task { @MainActor in
            let dir=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("build")
            func wait(_ ms:UInt64) async { try? await Task.sleep(nanoseconds:ms*1_000_000) }
            func js(_ source:String) async throws -> String {
                let v=try await web.evaluateJavaScript("(()=>{\(source)})()")
                return String(describing:v ?? "nil")
            }
            func test(_ source:String) async throws {
                let v=try await js(source)
                print("TEST",v)
            }
            func screen(_ name:String,_ script:String) async throws {
                _=try await js(script)
                await wait(320)
                let log=try await js("return [page,document.querySelector('h1')?.innerText, main.clientWidth, main.scrollWidth,main.scrollHeight,document.querySelectorAll('[data-act]').length].join(' ')")
                print("SCREEN",name,log)
                let shot=try await web.takeSnapshot(configuration:nil)
                let png=NSBitmapImageRep(data:shot.tiffRepresentation!)!.representation(using:.png,properties:[:])!
                try png.write(to:dir.appendingPathComponent(name+".png"))
            }
            do {
                for _ in 0..<60 {
                    if try await js("return !!live.mac && life.state!=='loading' ? 'yes':'no'")=="yes" {break}
                    await wait(200)
                }
                for _ in 0..<60 {
                    if try await js("return kb.state!=='loading' ? 'yes':'no'")=="yes" {break}
                    await wait(200)
                }
                if ProcessInfo.processInfo.environment["CONSOLE_QA_BLANK"] == "1" {
                    try await test("""
                    if(!initialized || cfg.events.length || cfg.tasks.length || cfg.bills.length ||
                       usageInfo.accounts.length || usageInfo.agents.length || collab.runs.length ||
                       collab.executors.some(executor=>executor.canAutoRun) ||
                       kb.state!=='unconfigured' || live.fresh!=='unconfigured' || cfg.dashboardURL){
                      throw Error('First launch contains configured data');
                    }
                    go('models');
                    if(!document.querySelector('[data-act="agentDiscover"]'))throw Error('Missing Agent import');
                    go('knowledge');
                    if(!document.querySelector('[data-act="collabChooseKB"]'))throw Error('Missing knowledge folder chooser');
                    go('settings');
                    if(!document.querySelector('[data-act="editDashboard"]'))throw Error('Missing dashboard settings');
                    return 'Blank first launch and import controls';
                    """)
                    print("CLEAN START COMPLETE")
                    try? FileManager.default.removeItem(at:data.directory)
                    NSApp.terminate(nil)
                    return
                }
                for _ in 0..<60 {
                    if try await js("return (usageInfo.accounts||[]).length>0 ? 'yes':'no'")=="yes" {break}
                    await wait(200)
                }
                try await test("return JSON.stringify({initialized,live:live.available,fresh:live.fresh,source:sourceNote(),rds:cloudFresh(),services:live.services?.length,life:life.state,hosts:hostData().length,usage:(usageInfo.accounts||[]).length,providers:(usageInfo.providers||[]).length})")
                try await screen("live","go('home')")
                try await screen("usage-live","go('usage')")
                try await screen("models-live","go('models')")
                try await screen("usage-trend","go('usage');const p=document.querySelector('.plot');p&&p.scrollIntoView({block:'center'})")
                try await screen("manual","go('docs')")
                try await screen("map","act('tab:map')")
                try await screen("calendar","go('calendar')")
                try await screen("usage","go('usage')")
                try await screen("models","go('models')")
                try await screen("backup","go('backups')")
                try await screen("nodes","go('host','nodes')")
                try await screen("trends","go('host','trend')")
                try await screen("example-catalog","go('docs','catalog')")
                try await screen("example-status","go('docs','status')")
                try await screen("access","act('sub:access')")
                try await screen("changes","go('docs','changes')")
                try await screen("flow","go('flow')")
                try await screen("collaboration","go('flow','handbook')")
                try await screen("registry","go('services','registry')")
                try await screen("authorization","go('services','auth')")
                try await screen("instances","go('browsers')")
                try await screen("services","go('services')")
                try await screen("graph","go('graph')")
                openGraph()
                var available=false
                for _ in 0..<20 {
                    try? await Task.sleep(nanoseconds:120_000_000)
                    if let found=try? await graphWeb?.evaluateJavaScript("document.querySelectorAll('.entity-node').length"),
                       (found as? Int ?? 0)==2 {
                        available=true
                        break
                    }
                }
                guard available else {throw CoordinationError("Independent graph window did not render fixture nodes.")}
                let graphResult=try await graphWeb?.evaluateJavaScript("const field=document.getElementById('entity-query');field.value='孤立条目';field.focus();field.form.requestSubmit();document.querySelector('.entity-node.active')?.getAttribute('aria-label')") as? String
                guard graphResult=="孤立条目" else {throw CoordinationError("Independent graph search did not reveal the isolated node.")}
                print("INDEPENDENT GRAPH WINDOW OK")
                graphWindow?.close()
                try await screen("graph-dense", """
                const testWiki=kb;
                window.testWikiForGraph=testWiki;
                const themes=['文档','数据','流程','发布','界面','测试','本机','运营'];
                const notes=Array.from({length:75},(_,i)=>{
                  const group=Math.floor(i/10), item=i%10, dir=themes[group], title=dir+(item?'条目 '+item:'中心');
                  return {title,path:dir+'/'+title+'.md',dir,body:item?'依赖：[['+dir+'中心]]':'引用：[['+themes[(group+1)%8]+'中心]]'};
                });
                kb={...testWiki,notes};go('graph');
                """)
                _=try await js("kb=window.testWikiForGraph;delete window.testWikiForGraph")
                try await screen("knowledge","go('knowledge');KBSky.settle()")
                try await screen("knowledge-list","go('knowledge');act('kbview:list')")
                _=try await js("kbOpen(0)")
                await wait(260)
                let shot=try await web.takeSnapshot(configuration:nil)
                let png=NSBitmapImageRep(data:shot.tiffRepresentation!)!.representation(using:.png,properties:[:])!
                try png.write(to:dir.appendingPathComponent("knowledge-note.png"))
                _=try await js("closeBox()")
                let script=try String(contentsOf:dir.deletingLastPathComponent().appendingPathComponent("Tests/smoke.js"),encoding:.utf8)
                try await test(script)
                await wait(500)
                print("PERSISTED",rows(data.load(data.config)["events"]).count,rows(data.load(data.config)["tasks"]).count)
                window.setContentSize(NSSize(width:1010,height:715));await wait(250)
                try await screen("compact","go('home')")
                try await screen("compact-flow","go('flow')")
                try await test("return Object.keys(pages).map(k=>{go(k);return [k,main.scrollWidth-main.clientWidth]}).filter(x=>x[1]>1).join(',')||'compact OK'")
                window.setContentSize(NSSize(width:840,height:620));await wait(250)
                try await test("return Object.keys(pages).map(k=>{go(k);return [k,main.scrollWidth-main.clientWidth]}).filter(x=>x[1]>1).join(',')||'small OK'")
                print("QA COMPLETE")
            } catch { print("ERROR",error as NSError, (error as NSError).userInfo) }
            if data.directory.deletingLastPathComponent().standardizedFileURL==FileManager.default.temporaryDirectory.standardizedFileURL {try? FileManager.default.removeItem(at:data.directory)}
            NSApp.terminate(nil)
        }
    }
}

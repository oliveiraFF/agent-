import Cocoa
import WebKit
import UniformTypeIdentifiers

@MainActor final class App:NSObject, NSApplicationDelegate, WKScriptMessageHandler, WKNavigationDelegate, NSWindowDelegate {
    var window:NSWindow!
    var web:WKWebView!
    var data:Sources!
    var loading=false
    var fetchingLife=false
    var fetchingKB=false
    var fetchingUsage=false
    var graphWindow:NSWindow?
    var graphWeb:WKWebView?
    var workbenchBusy=false
    var collaboration:CollaborationStore!
    var reviewScreenshots = [String: ReviewPageCapture]()
    var reviewPreviewProcesses = [String: Process]()
    var hadLiveDispatchProgress = false
    var coordinatorTimer:Timer?
    let webRoot=Bundle.main.resourceURL!.appendingPathComponent("Web")
    func applicationDidFinishLaunching(_ note:Notification) {
        let base=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        #if QA
        data=Sources(folder:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        #else
        data=Sources(folder:base.appendingPathComponent("AgentConsole"))
        #endif
        let apiSessionConfig=URLSessionConfiguration.ephemeral
        apiSessionConfig.httpShouldSetCookies=false
        apiSessionConfig.urlCache=nil
        let apiSession=URLSession(configuration:apiSessionConfig,delegate:NoRedirect(),delegateQueue:nil)
        collaboration=CollaborationStore(directory:data.directory,guide:webRoot.appendingPathComponent("协同说明书.json"),deepSeekSession:apiSession)
        data.library.customRootPath = collaboration.preferences.knowledgeBasePath
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(self,name:"app")
        config.preferences.javaScriptCanOpenWindowsAutomatically=false
        web=WKWebView(frame:.zero,configuration:config)
        web.navigationDelegate=self
        web.underPageBackgroundColor = .black
        web.setValue(false,forKey:"drawsBackground")
        let area=NSScreen.main?.visibleFrame ?? NSRect(x:0,y:0,width:1440,height:900)
        let rect=NSRect(x:0,y:0,width:min(1500,area.width-28),height:min(1040,area.height-32))
        window=NSWindow(contentRect:rect,styleMask:[.titled,.resizable,.closable,.miniaturizable,.fullSizeContentView],backing:.buffered,defer:false)
        window.title="个人控制台"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent=true
        window.isMovableByWindowBackground=true
        window.backgroundColor = .black
        window.appearance=NSAppearance(named:.darkAqua)
        window.minSize=NSSize(width:840,height:595)
        window.contentView=web
        window.delegate=self
        window.center()
        #if QA
        window.setContentSize(NSSize(width:1440,height:960))
        #else
        window.setFrameAutosaveName("MainConsole")
        #endif
        buildMenu()
        web.loadFileURL(webRoot.appendingPathComponent("index.html"),allowingReadAccessTo:webRoot)
        window.makeKeyAndOrderFront(nil)
        coordinatorTimer=Timer.scheduledTimer(withTimeInterval:2,repeats:true) { [weak self] _ in
            Task { @MainActor in
                guard let self else {return}
                var updated = self.collaboration.reloadIfChangedOnDisk()
                if self.collaboration.consumeCLITasks({ id, request in
                    guard self.collaboration.runs.first(where: { $0.id == id })?.state == "draft" else { return }
                    try self.preparePlannedRun(id, request: request)
                }) { updated = true }
                if self.collaboration.collectCoordinatorReceipts(protectedCredentials:{self.data.usage.allSecretValues()},reviewCompleted:{[weak self] error in
                    guard let self else {return}
                    if let error {self.send("error",["message":error])}
                    self.send("collaboration",self.collabPayload())
                }) {
                    updated = true
                }
                if self.collaboration.advanceAutopilot(context: self.autopilotContext()) {
                    updated = true
                }
                if updated {
                    self.send("collaboration",self.collabPayload())
                }
                let progress = self.collaboration.liveDispatchProgress { self.data.usage.allSecretValues() }
                if !progress.isEmpty || self.hadLiveDispatchProgress { self.send("collabProgress", progress) }
                self.hadLiveDispatchProgress = !progress.isEmpty
            }
        }
        NSApp.activate(ignoringOtherApps:true)
    }
    private func detectedExecutors() -> [CollaborationStore.CollabExecutor] {
        let cached = data.usage.cached()
        let providers = rows(cached["providers"])
        func pState(_ id: String) -> (String, String) {
            let p = providers.first { ($0["id"] as? String) == id }
            return (p?["state"] as? String ?? "unconfigured", p?["message"] as? String ?? "未检测")
        }
        var list = [CollaborationStore.CollabExecutor]()

        let scanLocal = data.usage.localAccountsEnabled
        let agyCLI = scanLocal ? CollaborationStore.resolveCLI(["agy"]) : nil
        let agyStatus = pState("antigravity")
        list.append(.init(id: "antigravity", name: "Antigravity", kind: "cli",
                          ready: agyCLI != nil && (agyStatus.0 == "ok" || agyStatus.0 == "unconfigured"),
                          canAutoRun: agyCLI != nil, cliPath: agyCLI, apiConfig: nil,
                          strengths: ["统筹","前端","全栈"], statusText: agyCLI != nil ? (agyStatus.0 == "ok" ? agyStatus.1 : "本机 agy CLI 可用") : "未安装 agy CLI"))

        let codexCLI = scanLocal ? CollaborationStore.resolveCLI(["codex"], extraPaths: ["/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"]) : nil
        let codexStatus = pState("codex")
        list.append(.init(id: "codex", name: "Codex", kind: "cli",
                          ready: codexCLI != nil && (codexStatus.0 == "ok" || codexStatus.0 == "unconfigured"),
                          canAutoRun: codexCLI != nil, cliPath: codexCLI, apiConfig: nil,
                          strengths: ["独立审核","后端","测试"], statusText: codexCLI != nil ? (codexStatus.0 == "ok" ? codexStatus.1 : "本机 Codex CLI 可用") : "未安装 Codex CLI"))

        let claudeCLI = scanLocal ? CollaborationStore.resolveCLI(["claude"]) : nil
        let claudeStatus = pState("claude")
        list.append(.init(id: "claude", name: "Claude Code", kind: "cli",
                          ready: claudeCLI != nil && (claudeStatus.0 == "ok" || claudeStatus.0 == "unconfigured"),
                          canAutoRun: claudeCLI != nil, cliPath: claudeCLI, apiConfig: nil,
                          strengths: ["统筹","全栈","独立审核"], statusText: claudeCLI != nil ? (claudeStatus.0 == "ok" ? claudeStatus.1 : "本机 Claude CLI 可用") : "未安装 Claude CLI"))

        let geminiCLI = scanLocal ? CollaborationStore.resolveCLI(["gemini"]) : nil
        let geminiStatus = pState("agent:auto-gemini")
        if geminiCLI != nil || geminiStatus.0 == "ok" {
            list.append(.init(id: "gemini", name: "Gemini CLI", kind: "cli",
                              ready: geminiCLI != nil, canAutoRun: geminiCLI != nil,
                              cliPath: geminiCLI, apiConfig: nil,
                              strengths: ["查证","规划","全栈"], statusText: geminiCLI != nil ? "本机 Gemini CLI 可用" : geminiStatus.1))
        }

        let dsKey = data.usage.deepSeekCredential()
        let dsReady = !(dsKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let dsStatus = pState("deepseek")
        list.append(.init(id: "deepseek", name: "DeepSeek Flash", kind: "api",
                          ready: dsReady, canAutoRun: dsReady, cliPath: nil, apiConfig: nil,
                          strengths: ["后端","文档","快速执行"], statusText: dsReady ? (dsStatus.0 == "ok" ? dsStatus.1 : "API Key 已就绪") : "未配置 DeepSeek API Key"))

        let apiConfigs = readyCustomAgentConfigs()
        let apiById = Dictionary(uniqueKeysWithValues: apiConfigs.map { ($0.id, $0) })
        for agent in rows(cached["agents"]) {
            guard let aid = agent["id"] as? String, let name = agent["name"] as? String,
                  aid != "auto-gemini" else { continue }
            let st = pState("agent:" + aid)
            if let cfg = apiById[aid] {
                let isReady = (st.0 == "ok") || (cfg.authType == "none" && !cfg.model.isEmpty) || !(cfg.secret?.isEmpty ?? true)
                list.append(.init(id: "agent:" + aid, name: "\(name) (\(cfg.model))", kind: "api",
                                  ready: isReady, canAutoRun: isReady, cliPath: nil, apiConfig: cfg,
                                  strengths: ["本地/云端 API","并行执行"], statusText: st.0 == "ok" ? st.1 : "API 已配置"))
            } else {
                list.append(.init(id: "agent:" + aid, name: name, kind: "manual",
                                  ready: st.0 == "ok", canAutoRun: false, cliPath: nil, apiConfig: nil,
                                  strengths: ["人工接力"], statusText: st.1))
            }
        }
        return list
    }

    func collabPayload() -> Object {
        var base = collaboration.payload
        base["executors"] = detectedExecutors().map { e -> Object in
            ["id": e.id, "name": e.name, "kind": e.kind, "ready": e.ready,
             "canAutoRun": e.canAutoRun, "strengths": e.strengths, "statusText": e.statusText]
        }
        var isDir: ObjCBool = false
        let kbPath = data.library.root?.path ?? ""
        let kbExists = !kbPath.isEmpty && FileManager.default.fileExists(atPath: kbPath, isDirectory: &isDir) && isDir.boolValue
        base["knowledge"] = [
            "root": kbPath,
            "exists": kbExists,
            "customPath": collaboration.preferences.knowledgeBasePath
        ]
        return base
    }

    private func syncRunKnowledge(_ runId: String) {
        guard let run = collaboration.runs.first(where: { $0.id == runId }), run.useKnowledgeBase != false else { return }
        data.library.customRootPath = collaboration.preferences.knowledgeBasePath
        let result = data.library.retrieveForTask(goal: run.goal, scope: run.scope, acceptance: run.acceptance)
        try? collaboration.attachKnowledgeReference(runId, markdown: result.markdown, refs: result.refs,
                                                    skillCount: result.skillCount, rootPath: result.rootPath)
    }

    private func readyCustomAgentConfigs() -> [CustomAgentDispatchConfig] {
        let agents = rows(data.usage.cached()["agents"])
        return agents.compactMap { cfg -> CustomAgentDispatchConfig? in
            guard let id = cfg["id"] as? String,
                  let name = cfg["name"] as? String,
                  cfg["mode"] as? String == "api" else { return nil }
            let chatRaw = (cfg["chatEndpoint"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let model = (cfg["chatModel"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let chatURL = URL(string: chatRaw), let scheme = chatURL.scheme?.lowercased(),
                  let host = chatURL.host?.lowercased(), chatURL.user == nil,
                  (scheme == "https" || (scheme == "http" && ["127.0.0.1","localhost","::1"].contains(host))),
                  !model.isEmpty else { return nil }
            let authType = cfg["authType"] as? String ?? "bearer"
            let headerName = cfg["headerName"] as? String ?? ""
            let extraRaw = cfg["extraHeader"] as? String ?? ""
            let extras: [(String,String)] = extraRaw.components(separatedBy: CharacterSet(charactersIn: "\n;")).compactMap { line in
                guard let sep = line.firstIndex(of: ":") else { return nil }
                let k = line[..<sep].trimmingCharacters(in: .whitespaces)
                let v = line[line.index(after: sep)...].trimmingCharacters(in: .whitespaces)
                return (!k.isEmpty && !v.isEmpty) ? (k,v) : nil
            }
            return CustomAgentDispatchConfig(id: id, name: name, chatEndpoint: chatURL, model: model,
                                             authType: authType, headerName: headerName, extraHeaders: extras,
                                             secret: data.usage.agentSecret(id))
        }
    }
    private func autopilotContext() -> CollaborationStore.AutopilotContext {
        CollaborationStore.AutopilotContext(
            executors: { [weak self] in self?.detectedExecutors() ?? [] },
            deepSeekKey: { [weak self] in self?.data.usage.deepSeekCredential() },
            customAgents: { [weak self] in self?.readyCustomAgentConfigs() ?? [] },
            protectedCredentials: { [weak self] in self?.data.usage.allSecretValues() ?? [] },
            runSnapshot: { [weak self] runId, cardId in
                guard let self else { return }
                self.data.ops { [weak self] source in
                    guard let self else { return }
                    do {
                        try self.collaboration.snapshot(runId, card: cardId, source: source)
                        self.send("collaboration", self.collabPayload())
                    } catch {
                        self.send("error", ["message": error.localizedDescription])
                    }
                }
            },
            onAsyncUpdate: { [weak self] error in
                guard let self else { return }
                if let error { self.send("error", ["message": error]) }
                self.send("collaboration", self.collabPayload())
            },
            captureReviewScreenshot: { [weak self] id in
                guard let self else { return }
                try self.startReviewScreenshot(id)
            }
        )
    }
    func applicationWillTerminate(_ notice:Notification) {
        coordinatorTimer?.invalidate()
        collaboration.stop()
        for process in reviewPreviewProcesses.values { CollaborationStore.stopLocalProcess(process) }
    }
    private func preparePlannedRun(_ id: String, request: Object) throws {
        try collaboration.autoAssignRun(id, executors: detectedExecutors(),
                                        coordinatorOverride: request["coordinatorId"] as? String,
                                        reviewerOverride: request["reviewerId"] as? String)
        if collaboration.runs.first(where: { $0.id == id })?.useKnowledgeBase != false { syncRunKnowledge(id) }
        if request["startNow"] as? Bool == true {
            try collaboration.update(id) { run in
                try run.confirm("autopilot")
                run.autopilot = true
            }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {true}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {window.makeKeyAndOrderFront(nil);return true}
    func buildMenu() {
        let bar=NSMenu()
        func menu(_ title:String) -> NSMenu {
            let root=bar.addItem(withTitle:title,action:nil,keyEquivalent:"")
            let m=NSMenu(title:title); root.submenu=m;return m
        }
        let app=menu("个人控制台")
        app.addItem(withTitle:"关于个人控制台",action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
        app.addItem(.separator())
        app.addItem(withTitle:"设置…",action:#selector(settings),keyEquivalent:",").target=self
        app.addItem(withTitle:"隐藏个人控制台",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        app.addItem(.separator())
        app.addItem(withTitle:"退出个人控制台",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let edit=menu("编辑")
        for (name,sel,key) in [("撤销","undo:","z"),("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edit.addItem(withTitle:name,action:NSSelectorFromString(sel),keyEquivalent:key)
        }
        let view=menu("显示")
        for (name,sel,key) in [("搜索或跳转",#selector(search),"k"),("刷新数据",#selector(update),"r"),("返回概览",#selector(home),"1"),("显示或隐藏侧栏",#selector(sidebar),"b")] {
           view.addItem(withTitle:name,action:sel,keyEquivalent:key).target=self
        }
        let win=menu("窗口")
        win.addItem(withTitle:"最小化",action:#selector(NSWindow.miniaturize(_:)),keyEquivalent:"m")
        win.addItem(withTitle:"关闭",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        win.addItem(withTitle:"缩放",action:#selector(NSWindow.zoom(_:)),keyEquivalent:"")
        NSApp.windowsMenu=win;NSApp.mainMenu=bar
    }
    @objc func update(){send("refresh",[:])}
    @objc func search(){send("search",[:])}
    @objc func settings(){send("go",["page":"settings"])}
    @objc func home(){send("go",["page":"home"])}
    @objc func sidebar(){send("sidebar",[:])}
    func send(_ type:String,_ obj:Object) {
        web.callAsyncJavaScript("window.fromApp(type, value)",arguments:["type":type,"value":obj],in:nil,in:.page){ result in
            #if QA
            if case let .failure(error)=result {print("Bridge error",error)}
            #endif
        }
    }
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void) {
        guard action.targetFrame?.isMainFrame==true,let url=action.request.url,url.isFileURL,
              url.standardizedFileURL.path==webRoot.appendingPathComponent(webView === graphWeb ? "graph-window.html" : "index.html").standardizedFileURL.path else {decisionHandler(.cancel);return}
        decisionHandler(.allow)
    }
    func webViewWebContentProcessDidTerminate(_ webView:WKWebView){webView.reload()}
    func userContentController(_ controller:WKUserContentController,didReceive message:WKScriptMessage) {
        guard message.frameInfo.isMainFrame, message.frameInfo.request.url?.isFileURL==true,
              let request=message.body as? Object,let action=request["action"] as? String else{return}
        if message.webView === graphWeb {
            if action=="ready" || action=="kb" {sendGraph()}
            return
        }
        switch action {
        case "ready":
            var settings=data.load(data.config)
            settings["dashboardURL"]=data.dashboardURL?.absoluteString
            send("init",settings)
            send("usage",data.usage.cached())
            send("collaboration",collabPayload())
            #if QA
            runQA()
            #endif
        case "ops":
            guard !loading else{return}
            loading=true
            data.ops{ [weak self] obj in self?.loading=false;self?.send("ops",obj) }
        case "usage":
            guard !fetchingUsage else{return}
            fetchingUsage=true
            data.usage.refresh{ [weak self] obj in self?.fetchingUsage=false;self?.send("usage",obj) }
        case "usageSecret":
            guard let request=request["value"] as? Object,let key=request["key"] as? String else{return}
            data.usage.setDeepSeekKey(key){ [weak self] error in
                guard let self=self else{return}
                if let error=error {self.send("error",["message":error])}
                else {self.send("saved",[:]);self.send("usage",data.usage.cached());self.fetchingUsage=true;data.usage.refresh{[weak self] obj in self?.fetchingUsage=false;self?.send("usage",obj)}}
            }
        case "usageClear":
            data.usage.clearDeepSeekKey()
            fetchingUsage=true
            data.usage.refresh{ [weak self] obj in self?.fetchingUsage=false;self?.send("usage",obj) }
        case "usageAgentSave":
            guard let payload=request["value"] as? Object else{return}
            data.usage.saveAgent(payload){ [weak self] id,error in
                guard let self=self else{return}
                if let error=error { self.send("error",["message":error]) }
                else if let id=id {
                    self.send("saved",[:])
                    self.send("usage",self.data.usage.cached())
                    self.data.usage.checkAgent(id){ [weak self] obj in self?.send("usage",obj) }
                }
            }
        case "usageAgentDelete":
            guard let id=request["value"] as? String else{return}
            data.usage.deleteAgent(id)
            send("usage",data.usage.cached())
        case "usageAgentCheck":
            guard let id=request["value"] as? String else{return}
            data.usage.checkAgent(id){ [weak self] obj in self?.send("usage",obj) }
        case "usageAgentDiscover":
            data.usage.enableLocalAccounts()
            data.usage.discoverLocalAgents{ [weak self] obj,added,matched in
                guard let self=self else{return}
                self.send("usage",obj)
                self.send("collaboration",self.collabPayload())
                self.send("agentDiscover",["added":added,"matched":matched])
            }
        case "life":
            guard !fetchingLife else{return}
            fetchingLife=true
            data.life{ [weak self] obj in self?.fetchingLife=false;self?.send("life",obj) }
        case "collaboration":
            guard let value=request["value"] as? Object else{return}
            let op=value["op"] as? String ?? "",id=value["id"] as? String ?? ""
            if op=="deepSeekDispatch",let card=value["card"] as? String {
                do {
                    guard let key=data.usage.deepSeekCredential() else {
                        throw CoordinationError("请先在通用设置配置 DeepSeek API Key。")
                    }
                    try collaboration.startDeepSeek(id,card:card,material:value["material"] as? String ?? "",key:key,protectedCredentials:data.usage.allSecretValues()){ [weak self] error in
                        guard let self else{return}
                        if let error { self.send("error",["message":error]) }
                        self.send("collaboration",self.collabPayload())
                    }
                    send("collaboration",collabPayload())
                }catch {send("error",["message":error.localizedDescription])}
            }else if op=="agentDispatch",let card=value["card"] as? String,let agentId=value["agentId"] as? String {
                do {
                    guard let cfg=data.usage.agentConfig(agentId),
                          let name=cfg["name"] as? String,
                          cfg["mode"] as? String=="api" else {
                        throw CoordinationError("未找到可用的 API Agent 配置。")
                    }
                    let chatRaw=(cfg["chatEndpoint"] as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
                    let model=(cfg["chatModel"] as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
                    guard let chatURL=URL(string:chatRaw),let scheme=chatURL.scheme?.lowercased(),
                          let host=chatURL.host?.lowercased(),chatURL.user==nil,
                          (scheme=="https" || (scheme=="http" && ["127.0.0.1","localhost","::1"].contains(host))),
                          !model.isEmpty else {
                        throw CoordinationError("请先在「\(name)」检测配置中填写协同对话接口与模型名称。")
                    }
                    let authType=cfg["authType"] as? String ?? "bearer"
                    let headerName=cfg["headerName"] as? String ?? ""
                    let extraRaw=cfg["extraHeader"] as? String ?? ""
                    let extras:[(String,String)]=extraRaw.components(separatedBy:CharacterSet(charactersIn:"\n;")).compactMap{ line in
                        guard let sep=line.firstIndex(of:":") else { return nil }
                        let k=line[..<sep].trimmingCharacters(in:.whitespaces)
                        let v=line[line.index(after:sep)...].trimmingCharacters(in:.whitespaces)
                        return (!k.isEmpty && !v.isEmpty) ? (k,v) : nil
                    }
                    let target=CustomAgentDispatchConfig(id:agentId,name:name,chatEndpoint:chatURL,model:model,
                                                         authType:authType,headerName:headerName,extraHeaders:extras,
                                                         secret:data.usage.agentSecret(agentId))
                    try collaboration.startCustomAgent(id,card:card,material:value["material"] as? String ?? "",
                                                       target:target,protectedCredentials:data.usage.allSecretValues()){ [weak self] error in
                        guard let self else{return}
                        if let error { self.send("error",["message":error]) }
                        self.send("collaboration",self.collabPayload())
                    }
                    send("collaboration",collabPayload())
                }catch {send("error",["message":error.localizedDescription])}
            }else if op=="startCoordinator",let card=value["card"] as? String {
                do {
                    try collaboration.startCoordinator(id,card:card,protectedCredentials:data.usage.allSecretValues())
                    send("collaboration",collabPayload())
                }catch {send("error",["message":error.localizedDescription])}
            }else if op=="openStageEvidence",let index=value["index"] as? Int {
                do {
                    let file=try collaboration.openStageEvidence(id,index:index)
                    guard NSWorkspace.shared.open(file) else {throw CoordinationError("无法打开交接证据。")}
                }catch {send("error",["message":error.localizedDescription])}
            }else if op=="openWorkspace" {
                do {
                    let folder=try collaboration.workspaceFolder(id)
                    guard NSWorkspace.shared.open(folder) else {throw CoordinationError("无法打开任务文件夹。")}
                    _ = try collaboration.openWorkspace(id)
                }catch {send("error",["message":error.localizedDescription])}
            }else if op=="copyDispatch",let text=value["text"] as? String,text.utf8.count<=48_000,
                     let card=value["card"] as? String,let dispatch=value["dispatch"] as? String {
                do {
                    try CollaborationStore.validateOutgoing(text,credentials:data.usage.allSecretValues())
                    try collaboration.prepareHandoff(id,card:card,dispatch:dispatch)
                }
                catch {send("error",["message":error.localizedDescription]);return}
                NSPasteboard.general.clearContents()
                if NSPasteboard.general.setString(text,forType:.string) {
                    send("saved",[:])
                } else {
                    send("error",["message":"无法复制派发包。"])
                }
            }else if op=="attachEvidence",let card=value["card"] as? String,let dispatch=value["dispatch"] as? String {
                let picker=NSOpenPanel()
                picker.prompt="登记证据"
                picker.allowsMultipleSelection=true
                picker.canChooseDirectories=false
                do {picker.directoryURL=try collaboration.workspaceFolder(id)}
                catch {send("error",["message":error.localizedDescription]);return}
                picker.beginSheetModal(for:window) { [weak self] result in
                    guard let self,result == .OK else{return}
                    do {
                        try self.collaboration.attachEvidence(id,card:card,dispatch:dispatch,paths:picker.urls)
                        self.send("collaboration",self.collabPayload())
                    }catch {self.send("error",["message":error.localizedDescription])}
                }
            }else if op=="auditEvidence",let card=value["card"] as? String,let dispatch=value["dispatch"] as? String,
                     let index=value["index"] as? Int {
                do {
                    try collaboration.attachRecordedPatch(id,card:card,dispatch:dispatch,index:index)
                    send("collaboration",collabPayload())
                }catch {send("error",["message":error.localizedDescription])}
            }else if op=="exportEvidence",let card=value["card"] as? String,let dispatch=value["dispatch"] as? String,
                       let index=value["index"] as? Int {
                do {
                    let (item,contents)=try collaboration.exportEvidence(id,card:card,dispatch:dispatch,index:index)
                    let picker=NSSavePanel()
                    picker.nameFieldStringValue=item.name
                    picker.beginSheetModal(for:window){ [weak self] result in
                        guard let self,result == .OK,let path=picker.url else{return}
                        do {try contents.write(to:path,options:.atomic);self.send("saved",[:])}
                        catch {self.send("error",["message":error.localizedDescription])}
                    }
                }catch {send("error",["message":error.localizedDescription])}
            }else if op=="savePreferences" {
                do {
                    let coord = (value["coordinatorId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "auto"
                    let rev = (value["reviewerId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "auto"
                    let auto = value["defaultAutopilot"] as? Bool ?? true
                    let kbPath = (value["knowledgeBasePath"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? collaboration.preferences.knowledgeBasePath
                    let attachKB = value["attachKnowledgeByDefault"] as? Bool ?? collaboration.preferences.attachKnowledgeByDefault
                    var preferences = collaboration.preferences
                    preferences.coordinatorId = coord.isEmpty ? "auto" : coord
                    preferences.reviewerId = rev.isEmpty ? "auto" : rev
                    preferences.defaultAutopilot = auto
                    preferences.knowledgeBasePath = kbPath
                    preferences.attachKnowledgeByDefault = attachKB
                    try collaboration.savePreferences(preferences)
                    data.library.customRootPath = kbPath
                    if !id.isEmpty, let run = collaboration.runs.first(where: { $0.id == id }), ["draft","active"].contains(run.state) {
                        try? collaboration.autoAssignRun(id, executors: detectedExecutors(), coordinatorOverride: coord, reviewerOverride: rev)
                    }
                    send("collaboration",collabPayload())
                    send("saved",[:])
                }catch {send("error",["message":error.localizedDescription])}
            }else if op=="chooseKnowledgeFolder" {
                let picker = NSOpenPanel()
                picker.prompt = "设为知识库目录"
                picker.message = "选择包含 Skill、代码规范或笔记的 Markdown / Obsidian 文件夹（只读，不改动原文件）。"
                picker.canChooseDirectories = true
                picker.canChooseFiles = false
                picker.allowsMultipleSelection = false
                picker.directoryURL = data.library.root
                picker.beginSheetModal(for: window) { [weak self] result in
                    guard let self, result == .OK, let folder = picker.url else { return }
                    do {
                        var prefs = self.collaboration.preferences
                        prefs.knowledgeBasePath = folder.path
                        try self.collaboration.savePreferences(prefs)
                        self.data.library.customRootPath = folder.path
                        if !id.isEmpty { self.syncRunKnowledge(id) }
                        self.send("collaboration", self.collabPayload())
                        self.data.knowledge { [weak self] obj in self?.send("kb", obj) }
                        self.send("saved", [:])
                    } catch { self.send("error", ["message": error.localizedDescription]) }
                }
            }else if op=="refreshKnowledge" {
                syncRunKnowledge(id)
                send("collaboration", collabPayload())
                send("saved", [:])
            }else if op=="openKnowledgeRef" {
                do {
                    let target = try collaboration.openKnowledgeReference(id)
                    guard NSWorkspace.shared.open(target) else { throw CoordinationError("无法打开知识库参考文件。") }
                } catch { send("error", ["message": error.localizedDescription]) }
            }else if op=="chooseRepoFolder" {
                let picker = NSOpenPanel()
                picker.prompt = "绑定 Git 仓库"
                picker.message = "选择目标项目 Git 仓库；派发执行卡时将自动创建独立 git worktree 并通过 APFS 零拷贝克隆共享缓存目录。"
                picker.canChooseDirectories = true
                picker.canChooseFiles = false
                picker.allowsMultipleSelection = false
                picker.beginSheetModal(for: window) { [weak self] result in
                    guard let self, result == .OK, let folder = picker.url else { return }
                    do {
                        try self.collaboration.bindRepoPath(id, repoPath: folder.path)
                        self.send("collaboration", self.collabPayload())
                        self.send("saved", [:])
                    } catch { self.send("error", ["message": error.localizedDescription]) }
                }
            }else if op=="prepareWorktree", let card = value["card"] as? String {
                do {
                    _ = try collaboration.prepareWorktree(runID: id, cardID: card)
                    _ = try collaboration.ensureWorktreeSetup(id, cardID: card, done: autopilotContext().onAsyncUpdate)
                    send("collaboration", collabPayload())
                    send("saved", [:])
                } catch { send("error", ["message": error.localizedDescription]) }
            }else if op=="extractWorktreePatch", let card = value["card"] as? String {
                do {
                    _ = try collaboration.extractWorktreePatch(runID: id, cardID: card, bindToRun: true)
                    send("collaboration", collabPayload())
                    send("saved", [:])
                } catch { send("error", ["message": error.localizedDescription]) }
            }else if op=="cleanupWorktrees" {
                do {
                    _ = try collaboration.cleanupWorktrees(runID: id, cardID: value["card"] as? String)
                    send("collaboration", collabPayload())
                    send("saved", [:])
                } catch { send("error", ["message": error.localizedDescription]) }
            }else if op=="openWorktree", let card = value["card"] as? String {
                if let wt = collaboration.runs.first(where: { $0.id == id })?.cards.first(where: { $0.id == card })?.worktree,
                   FileManager.default.fileExists(atPath: wt.path) {
                    NSWorkspace.shared.open(URL(fileURLWithPath: wt.path, isDirectory: true))
                } else {
                    send("error", ["message": "该卡片的 worktree 目录不存在或已清理。"])
                }
            }else if op=="setHandoffMode", let card = value["card"] as? String, let mode = value["mode"] as? String {
                do {
                    try collaboration.setCardHandoffMode(id, card: card, mode: mode)
                    send("collaboration", collabPayload())
                } catch { send("error", ["message": error.localizedDescription]) }
            }else if op=="handoffCard", let card = value["card"] as? String {
                do {
                    let owner = value["owner"] as? String ?? ""
                    try collaboration.handoffWithWorktreeSetup(id, card: card, owner: owner, done: autopilotContext().onAsyncUpdate)
                    send("collaboration", collabPayload())
                    send("saved", [:])
                } catch { send("error", ["message": error.localizedDescription]) }
            }else if op=="openBriefReport", let card = value["card"] as? String {
                do {
                    let folder = try collaboration.workspaceFolder(id)
                    if let rel = collaboration.runs.first(where: { $0.id == id })?.cards.first(where: { $0.id == card })?.briefReceipt?.fullReport,
                       !rel.isEmpty {
                        let target = rel.hasPrefix("/") ? URL(fileURLWithPath: rel) : folder.appendingPathComponent(rel)
                        guard FileManager.default.fileExists(atPath: target.path), NSWorkspace.shared.open(target) else {
                            throw CoordinationError("找不到完整报告文件：\(rel)")
                        }
                    } else {
                        throw CoordinationError("该卡片尚未生成完整报告文件。")
                    }
                } catch { send("error", ["message": error.localizedDescription]) }
            }else if op=="configureWorktreeHooks" {
                do {
                    try collaboration.configureWorktreeHooks(id, values: value)
                    send("collaboration", collabPayload())
                    send("saved", [:])
                } catch { send("error", ["message": error.localizedDescription]) }
            }else if op=="cleanupArchivedWorktrees" {
                guard value["confirmed"] as? Bool == true else { return }
                let result = collaboration.cleanupArchivedWorktrees()
                send("collaboration", collabPayload())
                send("cleanupArchivedResult", result)
            }else if op=="verifyWorktree" {
                do {
                    try collaboration.startWorktreeVerification(id, done: autopilotContext().onAsyncUpdate)
                    send("collaboration", collabPayload())
                } catch { send("error", ["message": error.localizedDescription]) }
            }else if op=="captureReviewScreenshot" {
                do { try startReviewScreenshot(id) }
                catch { send("error", ["message": error.localizedDescription]) }
            }else if op=="showReviewScreenshot" {
                do { send("reviewScreenshot", try collaboration.capturedScreenshot(id)) }
                catch { send("error", ["message": error.localizedDescription]) }
            }else if op=="previewApplyPatch" {
                let preview = collaboration.previewApplyPatchToRepo(id)
                send("applyPatchPreview", preview)
            }else if op=="previewReviewDiff" {
                do { send("applyPatchPreview", try collaboration.previewReviewDiff(id)) }
                catch { send("error", ["message": error.localizedDescription]) }
            }else if op=="returnReviewAnnotations" {
                do {
                    let encoded = try JSONSerialization.data(withJSONObject: value["annotations"] ?? [])
                    let annotations = try JSONDecoder().decode([ReviewAnnotation].self, from: encoded)
                    let cards = try collaboration.returnReviewAnnotations(id, hash: value["patchSHA256"] as? String ?? "",
                                                                            annotations: annotations)
                    let context = autopilotContext()
                    var failures = [String]()
                    for card in cards {
                        do { _ = try collaboration.dispatchCardAuto(id, card: card, context: context) }
                        catch { failures.append(error.localizedDescription) }
                    }
                    send("collaboration", collabPayload())
                    send("reviewAnnotationsReturned", ["message": failures.isEmpty ? "行级批注已退回原作者。" : failures.joined(separator: "\n")])
                } catch { send("error", ["message": error.localizedDescription]) }
            }else if op=="applyPatchToRepo" {
                do {
                    let confirmed = value["confirmed"] as? Bool ?? false
                    _ = try collaboration.applyPatchToRepo(id, confirmed: confirmed)
                    send("collaboration", collabPayload())
                    send("saved", [:])
                } catch { send("error", ["message": error.localizedDescription]) }
            }else if op=="syncRealTokens" {
                do {
                    let updated = try collaboration.syncRealTokenUsage(for: id)
                    send("collaboration", collabPayload())
                    if updated > 0 {
                        send("saved", [:])
                    } else {
                        send("error", ["message": "本机派发日志中没有可补录的 Token 用量。"])
                    }
                } catch { send("error", ["message": error.localizedDescription]) }
            }else if op=="autoAssign" {
                do {
                    try collaboration.autoAssignRun(id, executors: detectedExecutors(),
                                                    coordinatorOverride: value["coordinatorId"] as? String,
                                                    reviewerOverride: value["reviewerId"] as? String)
                    send("collaboration",collabPayload())
                    send("saved",[:])
                }catch {send("error",["message":error.localizedDescription])}
            }else if op=="assignCard",let card=value["card"] as? String {
                do {
                    let agentId = value["agentId"] as? String ?? ""
                    let exec = detectedExecutors().first { $0.id == agentId }
                    try collaboration.assignCard(id, card: card, agentId: agentId, agentName: exec?.name ?? (agentId.isEmpty ? "自动分配" : agentId))
                    send("collaboration",collabPayload())
                }catch {send("error",["message":error.localizedDescription])}
            }else if op=="autoDispatchCard",let card=value["card"] as? String {
                do {
                    _ = try collaboration.dispatchCardAuto(id, card: card, context: autopilotContext())
                    send("collaboration",collabPayload())
                }catch {send("error",["message":error.localizedDescription])}
            }else if op=="autoPrepareReview" {
                do {
                    _ = try collaboration.autoPrepareReview(id)
                    send("collaboration",collabPayload())
                    send("saved",[:])
                }catch {send("error",["message":error.localizedDescription])}
            }else if op=="setAutopilot" {
                do {
                    let enabled=value["enabled"] as? Bool ?? true
                    try collaboration.setAutopilot(id,enabled:enabled)
                    if enabled {
                        _ = try? collaboration.autoStep(id,context:autopilotContext())
                    }
                    send("collaboration",collabPayload())
                }catch {send("error",["message":error.localizedDescription])}
            }else if op=="confirmAndAuto" {
                do {
                    if let run = collaboration.runs.first(where: { $0.id == id }) {
                        if run.cards.allSatisfy({ $0.assignedAgent == nil }) {
                            try? collaboration.autoAssignRun(id, executors: detectedExecutors())
                        }
                        if run.useKnowledgeBase != false && (run.knowledgeRefs?.isEmpty ?? true) {
                            syncRunKnowledge(id)
                        }
                    }
                    try collaboration.operate(["op":"confirm","id":id])
                    try collaboration.setAutopilot(id,enabled:true)
                    _ = try? collaboration.autoStep(id,context:autopilotContext())
                    send("collaboration",collabPayload())
                }catch {send("error",["message":error.localizedDescription])}
            }else if op=="autoStep" {
                do {
                    _ = try collaboration.autoStep(id,context:autopilotContext())
                    send("collaboration",collabPayload())
                }catch {send("error",["message":error.localizedDescription])}
            }else if op=="attachPatch" || op=="attachReviewSupplement" || op=="reconsiderRejectedPatch" {
                do {try collaboration.checkReview(id)}
                catch {send("error",["message":error.localizedDescription]);return}
                let picker=NSOpenPanel()
                let supplement=op != "attachPatch"
                let reconsider=op=="reconsiderRejectedPatch"
                picker.message=supplement ? "选择当前版本的编译/回归记录（最多 8 份文本）或界面截图（最多 4 张 PNG/JPG），Codex 可直接看图核验。" : "把实际交付的 Git 差异登记到任务，后续审核使用这份文件。"
                picker.prompt=supplement ? "登记审核证据" : "登记交付差异"
                let extensions=supplement ? ["md","txt","json","log","png","jpg","jpeg","webp"] : ["patch","diff"]
                picker.allowedContentTypes=extensions.map{UTType(filenameExtension:$0) ?? .plainText}
                picker.allowsMultipleSelection=supplement
                picker.canChooseDirectories=false
                do {picker.directoryURL=try collaboration.workspaceFolder(id)}
                catch {send("error",["message":error.localizedDescription]);return}
                picker.beginSheetModal(for:window) { [weak self] result in
                    guard let self,result == .OK else{return}
                    do {
                        if supplement {try self.collaboration.attachReviewSupplement(id,paths:picker.urls,reconsiderRejected:reconsider)}
                        else if let file=picker.url {try self.collaboration.attachPatch(id,path:file)}
                        self.send("collaboration",self.collabPayload())
                    }catch {self.send("error",["message":error.localizedDescription])}
                }
            }else if op=="review" {
                do {
                    let accounts=rows(data.usage.cached()["accounts"])
                    let now=Date(), clock=ISO8601DateFormatter()
                    let local=accounts.first { ($0["key"] as? String ?? "").hasPrefix("codex:") && $0["state"] as? String=="ok" }
                    if let local,let at=clock.date(from:local["collectedAt"] as? String ?? ""),
                       now.timeIntervalSince(at)<900,now>=at,
                       let reset=clock.date(from:local["shortReset"] as? String ?? ""),reset>now,
                       let short=local["short"] as? Double, let threshold=collaboration.guide?.quotaFloor,
                       short<Double(threshold) {
                        throw CoordinationError("Codex 短时额度低于 \(threshold)%，等待重置后可继续审核。")
                    }
                    try collaboration.reviewWithExecutor(id,context:autopilotContext())
                    send("collaboration",collabPayload())
                } catch {send("error",["message":error.localizedDescription])}
            }else if op=="snapshot",let card=value["card"] as? String {
                data.ops { [weak self] source in
                    guard let self else{return}
                    do {
                        try self.collaboration.snapshot(id,card:card,source:source)
                        self.send("collaboration",self.collabPayload())
                    }catch {self.send("error",["message":error.localizedDescription])}
                }
            }else {
                do {
                    try collaboration.operate(value)
                    if op=="plan", let created = collaboration.runs.first {
                        try preparePlannedRun(created.id, request: value)
                        if value["startNow"] as? Bool == true {
                            _ = try? collaboration.autoStep(created.id, context: autopilotContext())
                        }
                    } else if op=="confirm", let current = collaboration.runs.first(where: { $0.id == id }),
                              current.useKnowledgeBase != false && (current.knowledgeRefs?.isEmpty ?? true) {
                        syncRunKnowledge(id)
                    }
                    send("collaboration",collabPayload())
                }catch {send("error",["message":error.localizedDescription])}
            }
        case "graphWindow": openGraph()
        case "unitLog":
            if let id=request["value"] as? String, id.utf8.count<200 {
                data.unitLog(id) { [weak self] payload in self?.send("unitLog",payload) }
            }
        case "browserAction":
            guard let value=request["value"] as? Object, let op=value["op"] as? String,
                  ["start","stop","rename","switch","lines","preview","ip","portal","research","researchCheck","researchResume","researchOpen"].contains(op) else{return}
            if workbenchBusy {
                send("browserAction",["error":"工作台正在处理上一项操作","request":value["request"] ?? ""])
                return
            }
            workbenchBusy=true
            data.workbench(value) { [weak self] result in
                guard let self else{return}
                self.workbenchBusy=false
                if op=="portal", let raw=result["url"] as? String, let url=URL(string:raw),
                   ["http","https"].contains(url.scheme ?? ""),url.user==nil,url.host != nil {
                    NSWorkspace.shared.open(url)
                }
                self.send("browserAction",result)
                if result["submitted"] as? Bool==true {
                    self.data.life { [weak self] payload in self?.send("life",payload) }
                }
            }
        case "kb":
            guard !fetchingKB else{return}
            fetchingKB=true
            data.knowledge{ [weak self] obj in self?.fetchingKB=false;self?.send("kb",obj) }
        case "openExternal":
            guard let value=request["value"] as? String,value.utf8.count<2048,
                  let url=URL(string:value),let scheme=url.scheme?.lowercased(),
                  (scheme=="http"||scheme=="https"),url.host?.isEmpty==false else{return}
            NSWorkspace.shared.open(url)
        case "save":
            if let obj=request["value"] as? Object {
                do {try data.save(obj,to:data.config);send("saved",[:])}catch{send("error",["message":"无法保存，请检查本机存储权限"])}
            }
        case "dashboard":
            if let url=data.dashboardURL { NSWorkspace.shared.open(url) }
            else { send("error",["message":"请先在通用设置接入运维看板"]) }
        case "dataFolder":NSWorkspace.shared.open(data.directory)
        case "loginCommand":
            guard let script=data.lifeScript else {
                send("error",["message":"请先设置工作台接入脚本"])
                return
            }
            let path=script.path.replacingOccurrences(of:"'",with:"'\"'\"'")
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("python3 '\(path)' login",forType:.string)
        case "export":
            guard let csv=request["text"] as? String,csv.utf8.count<=4_000_000 else{return}
            let panel=NSSavePanel();panel.nameFieldStringValue="控制台资源趋势.csv";panel.allowedContentTypes=[.commaSeparatedText]
            panel.beginSheetModal(for:window){[weak self] response in
                if response == .OK,let file=panel.url {
                    do{try ("\u{feff}"+csv).write(to:file,atomically:true,encoding:.utf8)}catch{self?.send("error",["message":"导出失败"])}
                }
            }
        case "quit": NSApp.terminate(nil)
        default:break
        }
    }
}
MainActor.assumeIsolated {
let app=NSApplication.shared
let delegate=App()
app.setActivationPolicy(.regular)
app.delegate=delegate
withExtendedLifetime(delegate) { app.run() }
}

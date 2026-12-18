import Cocoa
import WebKit

@MainActor final class ReviewPageCapture: NSObject, WKNavigationDelegate {
    private let web: WKWebView
    private let url: URL
    private let deadline = Date().addingTimeInterval(35)
    private var completion: ((Result<Data, Error>) -> Void)?

    init(url: URL, completion: @escaping (Result<Data, Error>) -> Void) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800), configuration: config)
        self.url = url
        self.completion = completion
        super.init()
        web.navigationDelegate = self
    }

    func start() {
        web.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8))
        DispatchQueue.main.asyncAfter(deadline: .now() + 35) { [weak self] in
            self?.finish(.failure(CoordinationError("本地预览页在 35 秒内未能完成截图。")))
        }
    }

    private func finish(_ result: Result<Data, Error>) {
        guard let completion else { return }
        self.completion = nil
        web.stopLoading()
        completion(result)
    }

    private func retry() {
        guard Date() < deadline, completion != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self, self.completion != nil else { return }
            self.web.load(URLRequest(url: self.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8))
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let target = action.request.url
        if action.targetFrame?.isMainFrame == false {
            decisionHandler(.allow)
        } else if target?.scheme == url.scheme, target?.host == url.host, target?.port == url.port {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
            finish(.failure(CoordinationError("预览页导航离开了本地 Worktree 服务。")))
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if response.isForMainFrame, let http = response.response as? HTTPURLResponse,
           !(200...299).contains(http.statusCode) {
            decisionHandler(.cancel)
            if http.statusCode >= 500 { retry() }
            else { finish(.failure(CoordinationError("本地预览返回 HTTP \(http.statusCode)。"))) }
        } else { decisionHandler(.allow) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { retry() }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { retry() }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Allow the first client-side render to settle after navigation completes.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self, self.completion != nil else { return }
            let config = WKSnapshotConfiguration()
            config.rect = self.web.bounds
            config.snapshotWidth = 1280
            self.web.takeSnapshot(with: config) { [weak self] image, error in
                guard let self else { return }
                if let tiff = image?.tiffRepresentation, let pixels = NSBitmapImageRep(data: tiff),
                   let jpeg = pixels.representation(using: .jpeg, properties: [.compressionFactor: 0.78]) {
                    self.finish(.success(jpeg))
                } else { self.finish(.failure(error ?? CoordinationError("WebKit 未返回有效截图。"))) }
            }
        }
    }
}

private func reviewPreviewPort() throws -> UInt16 {
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    guard descriptor >= 0 else { throw CoordinationError("无法为预览服务分配本地端口。") }
    defer { close(descriptor) }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
    var size = socklen_t(MemoryLayout<sockaddr_in>.size)
    let port = withUnsafeMutablePointer(to: &address) { addressPointer in
        addressPointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { pointer in
            guard bind(descriptor, pointer, size) == 0, getsockname(descriptor, pointer, &size) == 0 else { return UInt16(0) }
            return UInt16(bigEndian: addressPointer.pointee.sin_port)
        }
    }
    guard port > 0 else { throw CoordinationError("无法为预览服务分配本地端口。") }
    return port
}

@MainActor extension App {
    func startReviewScreenshot(_ id: String) throws {
        try collaboration.checkReview(id)
        guard !collaboration.screenshotChecks.contains(id), !collaboration.reviewChecks.contains(id),
              let run = collaboration.runs.first(where: { $0.id == id }), collaboration.isFrontendRun(run),
              let patch = run.patchDigest, let repo = run.repoPath, let base = CollaborationStore.repoHead(repo) else {
            throw CoordinationError("请在前端任务收集差异后启动截图。")
        }
        let hooks = collaboration.worktreeHooks(for: run)
        guard let preview = hooks.previewCmd else { throw CoordinationError("请先在仓库 Hook 中保存预览命令。") }
        let attempt = UUID().uuidString
        let log = try collaboration.taskLog(id, attempt: attempt, name: "preview.log")
        let patchFile = log.deletingLastPathComponent().appendingPathComponent("待验收.patch")
        try collaboration.publishCopy(collaboration.boundPatch(patch), to: patchFile)
        let checkout = try collaboration.workspaceDirectory(id).appendingPathComponent("工作/preview-\(attempt)", isDirectory: true)
        collaboration.screenshotChecks.insert(id)
        send("collaboration", collabPayload())
        let settle: (Error?) -> Void = { [weak self] error in
            guard let self else { return }
            self.reviewScreenshots.removeValue(forKey: id)
            self.reviewPreviewProcesses.removeValue(forKey: id)
            self.collaboration.screenshotChecks.remove(id)
            if let error {
                try? self.collaboration.update(id) { draft in
                    if draft.patchDigest == patch {
                        draft.screenshotAttemptDigest = patch
                        draft.log("自动截图未完成 · " + error.localizedDescription)
                    }
                }
                self.send("error", ["message": error.localizedDescription])
            }
            self.send("collaboration", self.collabPayload())
        }
        DispatchQueue.global(qos: .utility).async {
            var prepared: CollaborationStore.ReviewCheckout?
            do {
                let snapshot = try CollaborationStore.prepareReviewCheckout(repo: repo, base: base, directory: checkout, patch: patchFile)
                prepared = snapshot
                if let setup = hooks.setupCmd {
                    let result = CollaborationStore.runWorktreeHook(setup, in: checkout,
                        log: log.deletingLastPathComponent().appendingPathComponent("setup.log"))
                    guard result.0 == 0 else { throw CoordinationError("截图 Worktree 的 setup 退出码 \(result.0)。") }
                }
                guard snapshot.unchanged() else { throw CoordinationError("setup 修改了待截图的交付文件。") }
                let port = try reviewPreviewPort()
                guard let url = URL(string: "http://127.0.0.1:\(port)" + (hooks.previewPath ?? "/")), url.port == Int(port) else {
                    throw CoordinationError("预览页面路径无效。")
                }
                try Data().write(to: log, options: .withoutOverwriting)
                let handle = try FileHandle(forWritingTo: log)
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/sh")
                process.arguments = ["-c", preview]
                process.currentDirectoryURL = checkout
                process.environment = CollaborationStore.hookEnvironment().merging([
                    "HOST": "127.0.0.1", "PORT": String(port), "CONSOLE_PREVIEW_PORT": String(port)
                ]) { _, value in value }
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = handle
                process.standardError = handle
                try process.run()
                DispatchQueue.main.async {
                    let capture = ReviewPageCapture(url: url) { result in
                        DispatchQueue.global(qos: .utility).async {
                            let isCurrent = process.isRunning && snapshot.unchanged() && CollaborationStore.repoHead(repo) == base
                            CollaborationStore.stopLocalProcess(process)
                            process.waitUntilExit()
                            try? handle.close()
                            snapshot.remove()
                            DispatchQueue.main.async {
                                do {
                                    let data = try result.get()
                                    guard isCurrent, let run = self.collaboration.runs.first(where: { $0.id == id }),
                                          self.collaboration.worktreeHooks(for: run) == hooks else {
                                        throw CoordinationError("预览服务、仓库基准或截图配置已变更。")
                                    }
                                    try self.collaboration.attachCapturedScreenshot(id, patch: patch, jpeg: data)
                                    settle(nil)
                                } catch { settle(error) }
                            }
                        }
                    }
                    self.reviewScreenshots[id] = capture
                    self.reviewPreviewProcesses[id] = process
                    capture.start()
                }
            } catch {
                prepared?.remove()
                DispatchQueue.main.async { settle(error) }
            }
        }
    }
}

extension Sources {
    func workbench(_ payload: Object, _ done: @escaping (Object) -> Void) {
        guard let lifeScript, let helper = Bundle.main.resourceURL?.appendingPathComponent("Web/workbench.py"),
              FileManager.default.fileExists(atPath: lifeScript.path),
              let input = try? JSONSerialization.data(withJSONObject: payload),
              input.count < 8192 else {
            done(["error":"找不到工作台接入脚本或请求过大",
                  "op":payload["op"] ?? "", "request":payload["request"] ?? ""]); return
        }
        DispatchQueue.global(qos: .utility).async {
            let task = Process(), output = Pipe(), stdin = Pipe()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            task.arguments = ["-B", helper.path, lifeScript.path]
            task.standardInput = stdin
            task.standardOutput = output
            task.standardError = FileHandle.nullDevice
            var answer: Object = ["error":"工作台未返回结果，请核对连接"]
            if payload["op"] as? String == "research" {
                answer = ["state":"unknown", "error":"未收到查询编号。请先在工作台核对是否已受理。"]
            }
            do {
                try task.run()
                DispatchQueue.global().asyncAfter(deadline: .now() + 32) {
                    if task.isRunning {task.terminate()}
                }
                stdin.fileHandleForWriting.write(input)
                try stdin.fileHandleForWriting.close()
                let content = output.fileHandleForReading.readDataToEndOfFile()
                task.waitUntilExit()
                if content.count < 4_300_000, let value = try? JSONSerialization.jsonObject(with: content) as? Object {
                    answer = value
                }
            } catch {}
            answer["op"] = payload["op"]
            answer["id"] = payload["id"]
            answer["request"] = payload["request"]
            let result = answer
            DispatchQueue.main.async { done(result) }
        }
    }

    func unitLog(_ id: String, _ done: @escaping (Object) -> Void) {
        func complete(_ value: Object) {
            var result = value
            result["id"] = id
            let message = result
            DispatchQueue.main.async { done(message) }
        }
        guard let base=dashboardURL else {
            complete(["error":"请先在通用设置接入运维看板"])
            return
        }
        session.dataTask(with: base.appendingPathComponent("api/state")) { data, _, _ in
            guard let data, data.count < 8_000_000,
                  let auth = try? JSONSerialization.jsonObject(with: data) as? Object,
                  let token = auth["csrfToken"] as? String else {
                complete(["error":"运维看板连接不可用"]); return
            }
            var request = URLRequest(url: base.appendingPathComponent("api/unit-log"), timeoutInterval: 16)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(token, forHTTPHeaderField: "x-ops-token")
            request.httpBody = try? JSONSerialization.data(withJSONObject: ["id": id])
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForResource = 17
            config.httpShouldSetCookies = false
            config.connectionProxyDictionary = [:]
            let scoped = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
            scoped.dataTask(with: request) { data, response, _ in
                defer { scoped.finishTasksAndInvalidate() }
                if (response as? HTTPURLResponse)?.statusCode == 404 {
                    complete(["error":"当前看板版本尚未提供日志接口"]); return
                }
                guard let data, data.count < 512_000,
                      let value = try? JSONSerialization.jsonObject(with: data) as? Object else {
                    complete(["error":"读取日志超时或连接失败"]); return
                }
                complete(keep(value, "log error at"))
            }.resume()
        }.resume()
    }
}

@MainActor extension App {
    func sendGraph() {
        data.knowledge { [weak self] payload in
            self?.graphWeb?.callAsyncJavaScript("window.fromApp('kb', value)", arguments:["value":payload],in:nil,in:.page,completionHandler:nil)
        }
    }

    func openGraph() {
        if let graphWindow { graphWindow.makeKeyAndOrderFront(nil); return }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(self, name:"app")
        let view = WKWebView(frame:.zero, configuration:configuration)
        view.navigationDelegate = self
        view.underPageBackgroundColor = .black
        let graph = NSWindow(contentRect:NSRect(x:0,y:0,width:1080,height:760),
                             styleMask:[.titled,.closable,.resizable,.miniaturizable],
                             backing:.buffered,defer:false)
        graph.title = "知识图谱"
        graph.appearance = NSAppearance(named:.darkAqua)
        graph.isReleasedWhenClosed = false
        graph.contentView = view
        graph.center()
        graphWindow = graph
        graphWeb = view
        view.loadFileURL(webRoot.appendingPathComponent("graph-window.html"),allowingReadAccessTo:webRoot)
        graph.makeKeyAndOrderFront(nil)
    }
}

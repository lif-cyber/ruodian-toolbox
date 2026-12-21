import SwiftUI
import UIKit
import WebKit

// MARK: - 应用内设备网页浏览器（自动探测管理页 + 账号密码弹窗）

final class WebBox: ObservableObject {
    weak var webView: WKWebView?
    func load(_ url: URL) {
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.timeoutInterval = 15
        webView?.load(req)
    }
    func reload() { webView?.reload() }
    func goBack() { webView?.goBack() }
    func goForward() { webView?.goForward() }
}

/// 打开一台设备网页时传入的请求
struct DeviceWebRequest: Identifiable {
    let id = UUID()
    let ip: String
    let ports: [UInt16]
    var vendor: String? = nil
    var model: String? = nil
    var source: String = ""
}

/// 处理 WKWebView 的 HTTP Basic / Digest 认证挑战，交给 SwiftUI 弹窗输入账号密码
final class WebAuthBox: ObservableObject {
    struct Prompt: Identifiable {
        let id = UUID()
        let host: String
        let realm: String
        let previousFailure: Bool
    }

    @Published var prompt: Prompt?
    private var pending: ((URLCredential?) -> Void)?
    var cache: [String: URLCredential] = [:]

    func begin(host: String, realm: String, previousFailure: Bool, completion: @escaping (URLCredential?) -> Void) {
        if let old = pending { old(nil) }
        pending = completion
        prompt = Prompt(host: host, realm: realm, previousFailure: previousFailure)
    }

    func submit(user: String, password: String) {
        let cred = URLCredential(user: user, password: password, persistence: .forSession)
        let cb = pending
        pending = nil
        prompt = nil
        cb?(cred)
    }

    func cancel() {
        let cb = pending
        pending = nil
        prompt = nil
        cb?(nil)
    }
}

struct WebViewRepresentable: UIViewRepresentable {
    let url: URL
    let box: WebBox
    let authBox: WebAuthBox
    let onLoading: (Bool) -> Void
    let onError: (String?) -> Void
    let onNav: (Bool, Bool) -> Void
    let onInspect: (String, String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.allowsInlineMediaPlayback = true
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.navigationDelegate = context.coordinator
        wv.allowsBackForwardNavigationGestures = true
        wv.allowsLinkPreview = false
        box.webView = wv
        context.coordinator.lastRequested = url.absoluteString
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.timeoutInterval = 15
        wv.load(req)
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.parent = self
        let target = url.absoluteString
        if context.coordinator.lastRequested != target {
            context.coordinator.lastRequested = target
            var req = URLRequest(url: url)
            req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            req.timeoutInterval = 15
            uiView.load(req)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: WebViewRepresentable
        var lastRequested: String?

        init(_ parent: WebViewRepresentable) {
            self.parent = parent
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            parent.onLoading(true)
            parent.onError(nil)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.onLoading(false)
            parent.onError(nil)
            parent.onNav(webView.canGoBack, webView.canGoForward)
            inspect(webView)
            // 有些后台（Vue/React 单页）在 didFinish 之后才渲染出内容，补查两次
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self, weak webView] in
                guard let self = self, let webView = webView else { return }
                self.inspect(webView)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) { [weak self, weak webView] in
                guard let self = self, let webView = webView else { return }
                self.inspect(webView)
            }
        }

        private func inspect(_ webView: WKWebView) {
            let js = "(function(){try{return (document.title||'') + '\\n' + ((document.body && document.body.innerText) ? document.body.innerText.slice(0,1200) : '');}catch(e){return '';}})()"
            webView.evaluateJavaScript(js) { [weak self] res, _ in
                guard let self = self, let s = res as? String else { return }
                let parts = s.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
                let title = parts.first.map(String.init) ?? ""
                let text = parts.count > 1 ? String(parts[1]) : ""
                self.parent.onInspect(title, text)
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            handle(error, webView: webView)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            handle(error, webView: webView)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            parent.onLoading(false)
            parent.onError("网页进程被系统回收，请点重试")
        }

        /// 局域网设备很多用自签 HTTPS 证书，这里放行；http 页面的本地网络权限沿用应用的授权
        func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            let space = challenge.protectionSpace
            if space.authenticationMethod == NSURLAuthenticationMethodServerTrust, let trust = space.serverTrust {
                completionHandler(.useCredential, URLCredential(trust: trust))
                return
            }
            let authMethods = [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodNTLM]
            if authMethods.contains(space.authenticationMethod) {
                let key = "\(space.host):\(space.port):\(space.realm)"
                if challenge.previousFailureCount > 0 {
                    parent.authBox.cache[key] = nil
                }
                if challenge.previousFailureCount == 0, let cached = parent.authBox.cache[key] {
                    completionHandler(.useCredential, cached)
                    return
                }
                let authBox = parent.authBox
                let hostText = (space.port == 80 || space.port == 443) ? space.host : "\(space.host):\(space.port)"
                let realm = space.realm ?? ""
                let failed = challenge.previousFailureCount > 0
                DispatchQueue.main.async {
                    authBox.begin(host: hostText, realm: realm, previousFailure: failed) { [weak self] cred in
                        guard let cred = cred else {
                            completionHandler(.cancelAuthenticationChallenge, nil)
                            return
                        }
                        if let box = self?.parent.authBox {
                            box.cache[key] = cred
                        }
                        completionHandler(.useCredential, cred)
                    }
                }
                return
            }
            completionHandler(.performDefaultHandling, nil)
        }

        private func handle(_ error: Error, webView: WKWebView) {
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
            if ns.domain == "WebKitErrorDomain" && ns.code == 102 { return }
            parent.onLoading(false)
            parent.onError(Self.message(for: ns))
            parent.onNav(webView.canGoBack, webView.canGoForward)
        }

        static func message(for ns: NSError) -> String {
            if ns.domain == NSURLErrorDomain {
                switch ns.code {
                case NSURLErrorCannotConnectToHost: return "连接被拒绝（端口没开，或这个端口不是网页服务）"
                case NSURLErrorTimedOut: return "连接超时（设备不在线、网段不通，或这个端口不是网页服务）"
                case NSURLErrorCannotFindHost: return "找不到该主机地址"
                case NSURLErrorNetworkConnectionLost: return "网络连接中断"
                case NSURLErrorNotConnectedToInternet: return "当前没有网络连接"
                case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted: return "HTTPS 加密连接失败，可以换 http:// 地址试试"
                case NSURLErrorUnsupportedURL, NSURLErrorBadURL: return "地址格式不支持"
                default: break
                }
            }
            return ns.localizedDescription
        }
    }
}

struct DeviceWebView: View {
    let host: String
    let ports: [UInt16]
    let vendor: String?
    let model: String?
    let source: String

    init(host: String, ports: [UInt16], vendor: String? = nil, model: String? = nil, source: String = "") {
        self.host = host
        self.ports = ports
        self.vendor = vendor
        self.model = model
        self.source = source
    }

    @Environment(\.dismiss) private var dismiss
    @StateObject private var box = WebBox()
    @StateObject private var authBox = WebAuthBox()

    @State private var phase: Phase = .discovering
    @State private var discovery: WebDiscovery? = nil
    @State private var urls: [URL] = []
    @State private var currentURL: URL? = nil
    @State private var isLoading = false
    @State private var errorMessage: String? = nil
    @State private var canBack = false
    @State private var canForward = false
    @State private var webErrorDetected = false
    @State private var pluginRequired = false
    @State private var pluginBannerDismissed = false
    @State private var showLive = false
    @State private var reviewRawPage = false
    @State private var authUser = ""
    @State private var authPass = ""

    private enum Phase { case discovering, browsing }

    private var titleText: String {
        if let u = currentURL, let h = u.host {
            if let p = u.port { return "\(h):\(p)" }
            return h
        }
        return host
    }

    var body: some View {
        NavigationStack {
            ZStack {
                if phase == .discovering {
                    discoveringView
                } else if let url = currentURL {
                    VStack(spacing: 0) {
                        if isLoading {
                            ProgressView().progressViewStyle(.linear).tint(AppTheme.accent)
                        }
                        ZStack {
                            WebViewRepresentable(
                                url: url,
                                box: box,
                                authBox: authBox,
                                onLoading: { isLoading = $0 },
                                onError: { msg in
                                    errorMessage = msg
                                    if msg != nil { webErrorDetected = false }
                                },
                                onNav: { back, forward in
                                    canBack = back
                                    canForward = forward
                                },
                                onInspect: { title, text in
                                    let bad = WebPageClassifier.isEmbeddedErrorPage(title: title, text: text)
                                    if bad != webErrorDetected { webErrorDetected = bad }
                                    let needsPlugin = WebPageClassifier.requiresPlugin(title: title, text: text)
                                    if needsPlugin != pluginRequired {
                                        pluginRequired = needsPlugin
                                        if needsPlugin { pluginBannerDismissed = false }
                                    }
                                }
                            )
                            if let msg = errorMessage {
                                errorOverlay(msg)
                            } else if shouldShowDiagnostic {
                                diagnosticOverlay
                            } else if shouldShowPluginBanner {
                                pluginBanner
                            }
                        }
                    }
                }
            }
            .navigationTitle(phase == .discovering ? host : titleText)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                if phase == .browsing {
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button {
                            box.goBack()
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                        .disabled(!canBack)

                        Button {
                            box.goForward()
                        } label: {
                            Image(systemName: "chevron.right")
                        }
                        .disabled(!canForward)

                        Spacer()

                        Button {
                            retry()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }

                        Spacer()

                        if urls.count > 1 {
                            Menu {
                                ForEach(urls, id: \.absoluteString) { u in
                                    Button {
                                        switchTo(u)
                                    } label: {
                                        if u == currentURL {
                                            Label(menuTitle(u), systemImage: "checkmark")
                                        } else {
                                            Text(menuTitle(u))
                                        }
                                    }
                                }
                            } label: {
                                Image(systemName: "list.bullet")
                            }
                        }

                        Button {
                            if let u = currentURL { UIApplication.shared.open(u) }
                        } label: {
                            Image(systemName: "safari")
                        }
                    }
                }
            }
        }
        .task { await startDiscovery() }
        .onDisappear { authBox.cancel() }
        .onChange(of: authBox.prompt?.id) { _ in
            authPass = ""
        }
        .alert("需要登录", isPresented: authAlertBinding) {
            TextField("用户名", text: $authUser)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("密码", text: $authPass)
            Button("登录") {
                let user = authUser.trimmingCharacters(in: .whitespaces)
                authBox.submit(user: user, password: authPass)
                authPass = ""
            }
            Button("取消", role: .cancel) {
                authBox.cancel()
            }
        } message: {
            Text(authMessage)
        }
        .sheet(isPresented: $showLive) {
            NavigationStack {
                RtspPlayerView(initialURL: liveURL, username: "admin", prefillName: liveTemplateName,
                               vendor: vendor, model: model, source: source, autoStart: false)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { showLive = false }
                        }
                    }
            }
        }
    }

    // MARK: - 需要浏览器插件提示

    private var shouldShowPluginBanner: Bool {
        phase == .browsing && errorMessage == nil && pluginRequired && !pluginBannerDismissed
    }

    private var livePath: String {
        let raw = RtspTemplates.path(for: vendor, source: source, model: model)
        return RtspTemplates.applyPlaceholders(raw, username: "admin", password: "")
    }

    private var liveURL: String {
        "rtsp://\(host):554\(livePath)"
    }

    private var liveTemplateName: String {
        RtspTemplates.name(for: vendor, source: source, model: model)
    }

    /// 摄像头网页提示“下载浏览器插件”时的引导卡片：iPhone 装不了插件，一键切到 App 内原生 RTSP 实时画面
    private var pluginBanner: some View {
        VStack {
            Spacer()
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "puzzlepiece.extension.fill")
                        .font(.title3)
                        .foregroundStyle(AppTheme.orange)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("这个网页需要电脑浏览器插件")
                            .font(.headline)
                        Text("iPhone / iPad 装不了这种插件，网页里看不到画面。改用 App 内的原生实时画面，不需要插件。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Button {
                        pluginBannerDismissed = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    showLive = true
                } label: {
                    Label("改用 App 实时画面", systemImage: "play.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Text("将打开 \(liveURL)（\(liveTemplateName)），输入摄像头密码后点「连接画面」。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            .padding(16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.16), radius: 12, y: 4)
            .padding(14)
        }
    }

    // MARK: - 子视图

    private var discoveringView: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
            Text("正在探测管理页…")
                .font(.headline)
            Text(host)
                .font(.system(.body, design: .monospaced).weight(.semibold))
            Text("自动尝试 HTTP / HTTPS 和常见登录路径，最多等待几秒")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.pageBG)
    }

    private var shouldShowDiagnostic: Bool {
        guard phase == .browsing, errorMessage == nil, !reviewRawPage else { return false }
        if webErrorDetected { return true }
        if let d = discovery, d.goodURL == nil, d.reachable { return true }
        return false
    }

    private var diagnosisText: String {
        let kind = discovery?.bestErrorKind
        if webErrorDetected || kind == .errorPage || kind == .notFound {
            return "这台设备的网页服务能连上，但返回的是“页面未找到”错误页。常见原因：\n① 摄像头/录像机没有本地网页管理，只能用厂商 App 或电脑客户端配置；\n② 真正的管理端口不是这个，可回工具箱用「端口检测」扫一遍；\n③ 设备网页文件损坏或被固件禁用。\n已自动试过常见网页端口和登录路径。"
        }
        if kind == .nonHTML {
            return "这个端口有服务响应，但返回的不是网页（可能是接口或 SDK 服务）。可以在底部「地址」菜单里换其他端口试试。"
        }
        if kind == .serverError {
            return "设备返回了服务器错误，网页服务可能异常。可以点重试，或在底部换个地址试试。"
        }
        return "设备有响应，但没找到可用的管理页面。可以在底部「地址」菜单里手动切换其他地址。"
    }

    private var diagnosticOverlay: some View {
        VStack(spacing: 10) {
            Image(systemName: "questionmark.circle")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("这台设备没有可用的本地管理页")
                .font(.headline)
                .multilineTextAlignment(.center)
            Text(host)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(.secondary)
            Text(diagnosisText)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            if let server = discovery?.server, !server.isEmpty {
                Text("网页服务：\(server)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Button {
                reviewRawPage = true
            } label: {
                Text("仍然查看原页面").padding(.horizontal, 10)
            }
            .buttonStyle(.bordered)
        }
        .padding(20)
        .frame(maxWidth: 330)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(20)
    }

    @ViewBuilder
    private func errorOverlay(_ msg: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "wifi.exclamationmark")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("打不开这个地址").font(.headline)
            Text(currentURL?.absoluteString ?? "http://\(host)")
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Text(msg)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                retry()
            } label: {
                Text("重试").padding(.horizontal, 10)
            }
            .buttonStyle(.borderedProminent)

            if urls.count > 1 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("换个地址试试：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(urls.filter { $0 != currentURL }, id: \.absoluteString) { u in
                        Button(u.absoluteString) { switchTo(u) }
                            .font(.footnote)
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(22)
        .frame(maxWidth: 320)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(20)
    }

    // MARK: - 登录弹窗

    private var authAlertBinding: Binding<Bool> {
        Binding(
            get: { authBox.prompt != nil },
            set: { newValue in
                if !newValue { authBox.cancel() }
            }
        )
    }

    private var authMessage: String {
        guard let p = authBox.prompt else { return "" }
        var s = "\(p.host) 要求输入账号密码"
        if !p.realm.isEmpty { s += "（\(p.realm)）" }
        if p.previousFailure { s += "\n上次输入的账号或密码不对，请重试。" }
        return s
    }

    // MARK: - 动作

    @MainActor
    private func startDiscovery() async {
        guard phase == .discovering else { return }
        let result = await WebEntryFinder.discover(ip: host, openPorts: ports)
        guard !Task.isCancelled else { return }
        discovery = result
        urls = result.rankedURLs
        let start = result.goodURL ?? result.rankedURLs.first ?? URL(string: "http://\(host)")!
        currentURL = start
        errorMessage = nil
        webErrorDetected = false
        pluginRequired = false
        pluginBannerDismissed = false
        reviewRawPage = false
        isLoading = true
        phase = .browsing
    }

    private func menuTitle(_ u: URL) -> String {
        if let good = discovery?.goodURL, good == u { return "\(u.absoluteString)（推荐）" }
        return u.absoluteString
    }

    private func retry() {
        authBox.cancel()
        errorMessage = nil
        webErrorDetected = false
        pluginRequired = false
        pluginBannerDismissed = false
        reviewRawPage = false
        isLoading = true
        if let u = currentURL { box.load(u) }
    }

    private func switchTo(_ u: URL) {
        guard u != currentURL else { return }
        authBox.cancel()
        errorMessage = nil
        webErrorDetected = false
        pluginRequired = false
        pluginBannerDismissed = false
        reviewRawPage = false
        isLoading = true
        currentURL = u
    }
}
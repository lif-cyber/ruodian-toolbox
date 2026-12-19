import SwiftUI
import UIKit
import WebKit

// MARK: - 应用内设备网页浏览器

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

struct DeviceWebTarget: Identifiable {
    let id = UUID()
    let host: String
    let urls: [URL]
}

struct WebViewRepresentable: UIViewRepresentable {
    let url: URL
    let box: WebBox
    let onLoading: (Bool) -> Void
    let onError: (String?) -> Void
    let onNav: (Bool, Bool) -> Void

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
    let target: DeviceWebTarget
    @Environment(\.dismiss) private var dismiss
    @StateObject private var box = WebBox()
    @State private var currentURL: URL
    @State private var isLoading = true
    @State private var errorMessage: String? = nil
    @State private var canBack = false
    @State private var canForward = false

    init(target: DeviceWebTarget) {
        self.target = target
        _currentURL = State(initialValue: target.urls[0])
    }

    private var titleText: String {
        if let host = currentURL.host {
            if let port = currentURL.port { return "\(host):\(port)" }
            return host
        }
        return target.host
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if isLoading {
                    ProgressView().progressViewStyle(.linear).tint(AppTheme.accent)
                }
                ZStack {
                    WebViewRepresentable(
                        url: currentURL,
                        box: box,
                        onLoading: { isLoading = $0 },
                        onError: { errorMessage = $0 },
                        onNav: { back, forward in
                            canBack = back
                            canForward = forward
                        }
                    )
                    if let msg = errorMessage {
                        errorOverlay(msg)
                    }
                }
            }
            .navigationTitle(titleText)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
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

                    if target.urls.count > 1 {
                        Menu {
                            ForEach(target.urls, id: \.absoluteString) { u in
                                Button {
                                    switchTo(u)
                                } label: {
                                    if u == currentURL {
                                        Label(u.absoluteString, systemImage: "checkmark")
                                    } else {
                                        Text(u.absoluteString)
                                    }
                                }
                            }
                        } label: {
                            Image(systemName: "list.bullet")
                        }
                    }

                    Button {
                        UIApplication.shared.open(currentURL)
                    } label: {
                        Image(systemName: "safari")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func errorOverlay(_ msg: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "wifi.exclamationmark")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("打不开这个地址").font(.headline)
            Text(currentURL.absoluteString)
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

            if target.urls.count > 1 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("换个地址试试：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(target.urls.filter { $0 != currentURL }, id: \.absoluteString) { u in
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

    private func retry() {
        errorMessage = nil
        isLoading = true
        box.load(currentURL)
    }

    private func switchTo(_ u: URL) {
        guard u != currentURL else { return }
        errorMessage = nil
        isLoading = true
        currentURL = u
    }
}
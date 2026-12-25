import Foundation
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
    var plateVendorKey: String? = nil
    var autoTryDefaults: Bool = false
    var preferredPath: String? = nil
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

/// 自动尝试公开出厂默认账号：同时处理 HTTP Basic/Digest 认证弹窗和普通网页登录表单。
/// 最多尝试 3 个候选、总时长约 38 秒；不保存密码，只用于当前这次打开后台的会话。
final class WebAutoLoginBox: ObservableObject {
    @Published private(set) var statusText: String? = nil
    @Published private(set) var matched: PlateGateCredential? = nil
    @Published private(set) var failureMessage: String? = nil
    @Published private(set) var matchedBannerDismissed = false

    let vendorName: String
    let candidates: [PlateGateCredential]
    private var active = false
    private var startedAt: Date? = nil
    private var challengeIndex = 0
    private var formIndex = 0
    private var formInFlight = false
    private(set) var currentFormCandidate: PlateGateCredential? = nil
    private var lastChallengeCredential: PlateGateCredential? = nil
    private var lastFormCredential: PlateGateCredential? = nil
    private let budget: TimeInterval = 38

    init(credentials: [PlateGateCredential], vendorName: String) {
        self.candidates = Array(credentials.prefix(PlateGateVendors.maxCredentialAttempts))
        self.vendorName = vendorName.isEmpty ? "设备" : vendorName
    }

    var hasCandidates: Bool { !candidates.isEmpty }
    var isMatchedVisible: Bool { matched != nil && !matchedBannerDismissed }

    func beginIfNeeded() {
        guard !candidates.isEmpty, matched == nil, startedAt == nil else { return }
        startedAt = Date()
        active = true
        statusText = "准备自动尝试 \(vendorName) 公开默认账号（共 \(candidates.count) 个）…"
    }

    private func withinBudget() -> Bool {
        guard let s = startedAt else { return true }
        return Date().timeIntervalSince(s) < budget
    }

    private func finishSuccess(_ c: PlateGateCredential) {
        matched = c
        matchedBannerDismissed = false
        failureMessage = nil
        statusText = nil
        active = false
        formInFlight = false
        currentFormCandidate = nil
    }

    private func finishFailure(_ message: String) {
        failureMessage = message
        statusText = nil
        active = false
        formInFlight = false
        currentFormCandidate = nil
    }

    // MARK: HTTP Basic / Digest 认证挑战

    func nextChallengeCredential() -> PlateGateCredential? {
        beginIfNeeded()
        guard active, withinBudget(), challengeIndex < candidates.count else { return nil }
        let c = candidates[challengeIndex]
        challengeIndex += 1
        lastChallengeCredential = c
        statusText = "需要登录，正在自动尝试 \(vendorName) 默认账号（\(challengeIndex)/\(candidates.count)）：\(c.display)"
        return c
    }

    func markChallengeSuccessIfPending() {
        guard active, matched == nil, let c = lastChallengeCredential else { return }
        finishSuccess(c)
    }

    /// WebKit 有时再次收到同一认证挑战时 previousFailureCount 仍为 0；若缓存的正是刚试过的自动候选，应换下一个而不是反复重试
    func shouldReplaceCachedChallenge(_ cred: URLCredential) -> Bool {
        guard active, matched == nil, !formInFlight, let last = lastChallengeCredential else { return false }
        return last.username == (cred.user ?? "") && last.password == (cred.password ?? "")
    }

    func challengeExhausted() {
        guard active, matched == nil, challengeIndex >= candidates.count else { return }
        let last = lastChallengeCredential?.display ?? "-"
        finishFailure("已自动尝试 \(candidates.count) 个 \(vendorName) 公开默认账号仍无法登录（最后一次：\(last)）。请手动输入账号密码，或检查设备是否改过密码/被锁定。")
    }

    // MARK: 网页登录表单

    func nextFormCandidate() -> PlateGateCredential? {
        beginIfNeeded()
        guard active, matched == nil, !formInFlight, withinBudget(), formIndex < candidates.count else { return nil }
        let c = candidates[formIndex]
        formIndex += 1
        formInFlight = true
        currentFormCandidate = c
        lastFormCredential = c
        statusText = "正在自动填写 \(vendorName) 默认账号（\(formIndex)/\(candidates.count)）：\(c.display)…"
        return c
    }

    func isCurrentFormAttempt(_ c: PlateGateCredential) -> Bool {
        formInFlight && currentFormCandidate == c
    }

    func formAttemptSucceeded(_ c: PlateGateCredential) {
        guard currentFormCandidate == c else { return }
        finishSuccess(c)
    }

    @discardableResult
    func formAttemptFailed(_ c: PlateGateCredential) -> Bool {
        guard currentFormCandidate == c else { return false }
        formInFlight = false
        currentFormCandidate = nil
        guard active, matched == nil else { return false }
        if !withinBudget() || formIndex >= candidates.count {
            let last = lastFormCredential?.display ?? c.display
            finishFailure("已自动尝试 \(candidates.count) 个 \(vendorName) 公开默认账号仍未登录成功（最后一次：\(last)）。请手动输入账号密码，或检查设备是否改过密码/被锁定。")
            return false
        }
        statusText = "默认账号 \(c.display) 未登录成功，尝试下一个…"
        return true
    }

    func abortForCaptcha() {
        guard active, matched == nil else { return }
        finishFailure("登录页需要验证码，已停止自动尝试，请手动输入账号密码和验证码。")
    }

    func abortForLock() {
        guard active, matched == nil else { return }
        finishFailure("页面提示账号已锁定或尝试次数过多，已停止自动尝试。请等待解锁或联系管理员，不要继续重试。")
    }

    func abortUnknownForm() {
        guard active, matched == nil else { return }
        finishFailure("登录页结构未识别（找不到用户名/密码输入框），请手动登录。公开默认账号：\(candidates.map { $0.display }.joined(separator: "、"))")
    }

    func pauseIfNothingTried() {
        guard active, matched == nil, formIndex == 0, challengeIndex == 0, !formInFlight else { return }
        active = false
        statusText = nil
    }

    func dismissFailure() {
        failureMessage = nil
    }

    func dismissMatchedBanner() {
        matchedBannerDismissed = true
    }
}

struct WebViewRepresentable: UIViewRepresentable {
    let url: URL
    let box: WebBox
    let authBox: WebAuthBox
    let autoLogin: WebAutoLoginBox?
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
            parent.autoLogin?.markChallengeSuccessIfPending()
            inspect(webView)
            // 有些后台（Vue/React 单页）在 didFinish 之后才渲染出内容，补查两次
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self, weak webView] in
                guard let self = self, let webView = webView else { return }
                self.attemptFormAutoLogin(webView, delay: 0)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self, weak webView] in
                guard let self = self, let webView = webView else { return }
                self.inspect(webView)
                self.attemptFormAutoLogin(webView, delay: 0)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) { [weak self, weak webView] in
                guard let self = self, let webView = webView else { return }
                self.inspect(webView)
                self.attemptFormAutoLogin(webView, delay: 0)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.6) { [weak self] in
                guard let self = self else { return }
                self.parent.autoLogin?.pauseIfNothingTried()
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

        // MARK: - 表单自动填充默认账号

        private static let formInfoJS = """
        (function(){
          function vis(el){
            if(!el) return false;
            var r = el.getBoundingClientRect();
            if(r.width <= 2 || r.height <= 2) return false;
            var s = window.getComputedStyle(el);
            if(!s) return true;
            return s.display !== 'none' && s.visibility !== 'hidden' && parseFloat(s.opacity || '1') > 0;
          }
          function isUser(i){
            if(!vis(i)) return false;
            var t = (i.getAttribute('type') || 'text').toLowerCase();
            if(!(t === 'text' || t === 'email' || t === 'tel' || t === 'number' || t === '')) return false;
            var hint = ((i.placeholder || '') + ' ' + (i.name || '') + ' ' + (i.id || '') + ' ' + (i.getAttribute('autocomplete') || '')).toLowerCase();
            return !/验证码|captcha|verify|checkcode/.test(hint);
          }
          var pws = Array.prototype.slice.call(document.querySelectorAll('input[type=password]')).filter(vis);
          if(pws.length === 0) return JSON.stringify({hasPw:false, hasUser:false, captcha:false});
          var pw = pws[0];
          var scope = pw.form || document;
          var users = Array.prototype.slice.call(scope.querySelectorAll('input')).filter(function(i){ return i !== pw && isUser(i); });
          if(users.length === 0){
            users = Array.prototype.slice.call(document.querySelectorAll('input')).filter(function(i){ return i !== pw && isUser(i); });
          }
          var captcha = Array.prototype.slice.call(document.querySelectorAll('input')).some(function(i){
            if(!vis(i)) return false;
            var hint = ((i.placeholder || '') + ' ' + (i.name || '') + ' ' + (i.id || '')).toLowerCase();
            return /验证码|captcha|verifycode|checkcode/.test(hint);
          });
          return JSON.stringify({hasPw:true, hasUser: users.length > 0, captcha: captcha});
        })()
        """

        private static let loginStateJS = """
        (function(){
          function vis(el){
            if(!el) return false;
            var r = el.getBoundingClientRect();
            if(r.width <= 2 || r.height <= 2) return false;
            var s = window.getComputedStyle(el);
            if(!s) return true;
            return s.display !== 'none' && s.visibility !== 'hidden' && parseFloat(s.opacity || '1') > 0;
          }
          var pws = Array.prototype.slice.call(document.querySelectorAll('input[type=password]')).filter(vis);
          var txt = ((document.body && document.body.innerText) || '').slice(0, 3000);
          var err = /(密码错误|用户名或密码.{0,4}(错误|不正确|有误)|账号或密码.{0,4}(错误|不正确|有误)|密码不正确|登录失败|登录超时|账号不存在|用户不存在|invalid password|incorrect password|wrong password|login failed|authentication failed)/i.test(txt);
          var lock = /(已被?锁定|已被?冻结|已锁定|已冻结|禁止登录|禁止访问|尝试次数过多|错误次数过多|失败次数过多|请.{0,10}分钟后再试|请.{0,10}分钟后再登录|locked out|account.{0,12}locked|too many attempts)/i.test(txt);
          return JSON.stringify({hasPw: pws.length > 0, err: err, lock: lock, url: location.href || ''});
        })()
        """

        private static func fillLoginJS(_ c: PlateGateCredential) -> String {
            let payload: [String: String] = ["u": c.username, "p": c.password]
            let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
            let json = String(data: data, encoding: .utf8) ?? "{}"
            return """
            (function(c){
              function vis(el){
                if(!el) return false;
                var r = el.getBoundingClientRect();
                if(r.width <= 2 || r.height <= 2) return false;
                var s = window.getComputedStyle(el);
                if(!s) return true;
                return s.display !== 'none' && s.visibility !== 'hidden' && parseFloat(s.opacity || '1') > 0;
              }
              function setv(el, val){
                try {
                  var proto = (el.tagName === 'TEXTAREA') ? window.HTMLTextAreaElement.prototype : window.HTMLInputElement.prototype;
                  var desc = Object.getOwnPropertyDescriptor(proto, 'value');
                  if(desc && desc.set){ desc.set.call(el, val); } else { el.value = val; }
                } catch(e) { el.value = val; }
                el.dispatchEvent(new Event('input', {bubbles:true}));
                el.dispatchEvent(new Event('change', {bubbles:true}));
                el.dispatchEvent(new Event('blur', {bubbles:true}));
              }
              var pws = Array.prototype.slice.call(document.querySelectorAll('input[type=password]')).filter(vis);
              if(pws.length === 0) return 'nopw';
              var pw = pws[0];
              var scope = pw.form || document;
              function isUser(i){
                if(i === pw || !vis(i)) return false;
                var t = (i.getAttribute('type') || 'text').toLowerCase();
                if(!(t === 'text' || t === 'email' || t === 'tel' || t === 'number' || t === '')) return false;
                var hint = ((i.placeholder || '') + ' ' + (i.name || '') + ' ' + (i.id || '')).toLowerCase();
                return !/验证码|captcha|verify|checkcode/.test(hint);
              }
              var users = Array.prototype.slice.call(scope.querySelectorAll('input')).filter(isUser);
              if(users.length === 0){
                users = Array.prototype.slice.call(document.querySelectorAll('input')).filter(isUser);
              }
              if(users.length === 0) return 'nouser';
              var user = users[0];
              try { user.focus(); } catch(e) {}
              setv(user, c.u);
              try { pw.focus(); } catch(e) {}
              setv(pw, c.p);
              var btn = null;
              try { btn = scope.querySelector ? scope.querySelector('button[type=submit], input[type=submit]') : null; } catch(e) {}
              if(!btn){
                var root = (scope === document) ? document : scope;
                var cands = Array.prototype.slice.call(root.querySelectorAll('button, input[type=button], input[type=submit], a, div, span')).filter(vis);
                btn = cands.find(function(el){
                  var text = ((el.innerText || el.value || '') + '').replace(/\\s+/g, '').trim();
                  return /^(登录|登陆|登入|login|signin|进入系统|立即登录|确认登录)$/i.test(text);
                });
              }
              if(btn){
                try { btn.focus(); } catch(e) {}
                btn.click();
                return 'clicked';
              }
              if(pw.form && pw.form.requestSubmit){
                try { pw.form.requestSubmit(); return 'form'; } catch(e) {}
              }
              if(pw.form){
                try { pw.form.submit(); return 'submit'; } catch(e) {}
              }
              try {
                pw.dispatchEvent(new KeyboardEvent('keydown', {key:'Enter', code:'Enter', keyCode:13, which:13, bubbles:true}));
              } catch(e) {}
              return 'enter';
            })(\(json))
            """
        }

        private func attemptFormAutoLogin(_ webView: WKWebView, delay: TimeInterval) {
            guard let box = parent.autoLogin, box.hasCandidates else { return }
            guard box.matched == nil, box.failureMessage == nil else { return }
            let work = DispatchWorkItem { [weak self, weak webView] in
                guard let self = self, let webView = webView, let box = self.parent.autoLogin else { return }
                guard box.matched == nil, box.failureMessage == nil else { return }
                webView.evaluateJavaScript(Self.formInfoJS) { [weak self, weak webView] res, err in
                    guard let self = self, let webView = webView, let box = self.parent.autoLogin else { return }
                    guard box.matched == nil, box.failureMessage == nil else { return }
                    guard err == nil, let json = res as? String, let data = json.data(using: .utf8),
                          let parsed = try? JSONSerialization.jsonObject(with: data),
                          let obj = parsed as? [String: Any] else { return }
                    let hasPw = (obj["hasPw"] as? Bool) ?? false
                    let hasUser = (obj["hasUser"] as? Bool) ?? false
                    let captcha = (obj["captcha"] as? Bool) ?? false
                    guard hasPw else { return }
                    if captcha {
                        box.abortForCaptcha()
                        return
                    }
                    guard hasUser else {
                        box.abortUnknownForm()
                        return
                    }
                    guard let cand = box.nextFormCandidate() else { return }
                    webView.evaluateJavaScript(Self.fillLoginJS(cand)) { [weak self, weak webView] _, _ in
                        guard let self = self, let webView = webView else { return }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { [weak self, weak webView] in
                            guard let self = self, let webView = webView else { return }
                            self.verifyFormLogin(webView: webView, candidate: cand, retriesLeft: 1)
                        }
                    }
                }
            }
            if delay > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            } else {
                work.perform()
            }
        }

        private func verifyFormLogin(webView: WKWebView, candidate: PlateGateCredential, retriesLeft: Int) {
            guard let box = parent.autoLogin, box.isCurrentFormAttempt(candidate) else { return }
            webView.evaluateJavaScript(Self.loginStateJS) { [weak self, weak webView] res, err in
                guard let self = self, let webView = webView, let box = self.parent.autoLogin else { return }
                guard box.isCurrentFormAttempt(candidate) else { return }
                guard err == nil, let json = res as? String, let data = json.data(using: .utf8),
                      let parsed = try? JSONSerialization.jsonObject(with: data),
                      let obj = parsed as? [String: Any] else {
                    if retriesLeft > 0 {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self, weak webView] in
                            guard let self = self, let webView = webView else { return }
                            self.verifyFormLogin(webView: webView, candidate: candidate, retriesLeft: retriesLeft - 1)
                        }
                    } else if box.formAttemptFailed(candidate) {
                        self.attemptFormAutoLogin(webView, delay: 0.5)
                    }
                    return
                }
                let hasPw = (obj["hasPw"] as? Bool) ?? false
                let errFlag = (obj["err"] as? Bool) ?? false
                let lock = (obj["lock"] as? Bool) ?? false
                if lock {
                    box.abortForLock()
                    return
                }
                if !hasPw && !errFlag {
                    box.formAttemptSucceeded(candidate)
                    return
                }
                if !errFlag && retriesLeft > 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self, weak webView] in
                        guard let self = self, let webView = webView else { return }
                        self.verifyFormLogin(webView: webView, candidate: candidate, retriesLeft: retriesLeft - 1)
                    }
                    return
                }
                if box.formAttemptFailed(candidate) {
                    self.attemptFormAutoLogin(webView, delay: 0.5)
                }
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
                    if let auto = parent.autoLogin, auto.shouldReplaceCachedChallenge(cached) {
                        parent.authBox.cache[key] = nil
                    } else {
                        completionHandler(.useCredential, cached)
                        return
                    }
                }
                if let auto = parent.autoLogin, auto.hasCandidates {
                    if let cand = auto.nextChallengeCredential() {
                        let cred = URLCredential(user: cand.username, password: cand.password, persistence: .forSession)
                        parent.authBox.cache[key] = cred
                        completionHandler(.useCredential, cred)
                        return
                    } else {
                        auto.challengeExhausted()
                    }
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
    let plateVendorKey: String?
    let autoTryDefaults: Bool
    let preferredPaths: [String]

    init(host: String, ports: [UInt16], vendor: String? = nil, model: String? = nil, source: String = "",
         plateVendorKey: String? = nil, autoTryDefaults: Bool = false, preferredPath: String? = nil) {
        self.host = host
        self.ports = ports
        self.vendor = vendor
        self.model = model
        self.source = source
        self.plateVendorKey = plateVendorKey
        self.autoTryDefaults = autoTryDefaults

        var paths: [String] = []
        if let raw = preferredPath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            let p = raw.hasPrefix("/") ? raw : "/" + raw
            paths.append(p)
        }
        if let key = plateVendorKey, let prof = PlateGateVendors.profile(for: key) {
            for p in prof.loginPaths where !paths.contains(p) { paths.append(p) }
        }
        self.preferredPaths = paths

        let creds: [PlateGateCredential]
        if autoTryDefaults {
            creds = PlateGateVendors.credentials(for: plateVendorKey ?? PlateGateVendors.genericKey)
        } else {
            creds = []
        }
        let vendorLabel: String
        if let v = vendor, !v.isEmpty {
            vendorLabel = v
        } else if let key = plateVendorKey {
            vendorLabel = PlateGateVendors.displayName(for: key)
        } else {
            vendorLabel = "设备"
        }
        _autoLogin = StateObject(wrappedValue: WebAutoLoginBox(credentials: creds, vendorName: vendorLabel))
    }

    @Environment(\.dismiss) private var dismiss
    @StateObject private var box = WebBox()
    @StateObject private var authBox = WebAuthBox()
    @StateObject private var autoLogin: WebAutoLoginBox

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
    @State private var showSnapshot = false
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
                                autoLogin: autoLogin,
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
            .safeAreaInset(edge: .top, spacing: 0) {
                if shouldShowAutoLoginBanner {
                    autoLoginBannerCard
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
        .onChange(of: autoLogin.matched) { m in
            if let m = m {
                authUser = m.username
                authPass = m.password
            }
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
            let saved = CameraCredentialVault.shared.camera(ip: host)
            let port = saved?.rtspPort ?? 554
            let rawPath = saved?.rtspPath ?? livePath
            let u = saved?.username ?? "admin"
            let pw = saved?.password ?? ""
            let path = RtspTemplates.applyPlaceholders(rawPath, username: u, password: pw)
            NavigationStack {
                RtspPlayerView(initialURL: "rtsp://\(host):\(port)\(path)", username: u, password: pw,
                               prefillName: liveTemplateName,
                               vendor: vendor, model: model, source: source,
                               autoStart: saved != nil, deviceIP: host)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { showLive = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showSnapshot) {
            let snapPort: UInt16 = ports.first(where: { $0 != 443 }) ?? 80
            let snapHost = currentURL?.host ?? host
            let note = [model, vendor].compactMap { $0 }.joined(separator: " · ")
            let saved = CameraCredentialVault.shared.camera(ip: snapHost)
            NavigationStack {
                SnapshotView(prefill: SnapshotPrefill(
                    ip: snapHost,
                    port: snapPort,
                    username: saved?.username ?? autoLogin.matched?.username ?? "admin",
                    password: saved?.password ?? autoLogin.matched?.password ?? authPass,
                    vendor: vendor,
                    model: model,
                    source: source,
                    autoStart: true,
                    originNote: note.isEmpty ? nil : note
                ), autoStart: true)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { showSnapshot = false }
                        }
                    }
            }
        }
    }

    // MARK: - 自动尝试默认账号提示条

    private var shouldShowAutoLoginBanner: Bool {
        phase == .browsing && errorMessage == nil && (autoLogin.isMatchedVisible || autoLogin.failureMessage != nil || autoLogin.statusText != nil)
    }

    private var autoLoginBannerCard: some View {
        HStack(alignment: .top, spacing: 10) {
            bannerIcon
                .font(.subheadline)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                if let m = autoLogin.matched, autoLogin.isMatchedVisible {
                    Text("已自动匹配默认账号：\(m.display)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.green)
                    Text("已用 \(autoLogin.vendorName) 的公开出厂默认账号登录，成功后请尽快到后台修改密码。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let f = autoLogin.failureMessage {
                    Text("自动登录未完成")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.orange)
                    Text(f)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let s = autoLogin.statusText {
                    HStack(alignment: .center, spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text(s)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 4)
            if autoLogin.isMatchedVisible || autoLogin.failureMessage != nil {
                Button {
                    if autoLogin.isMatchedVisible {
                        autoLogin.dismissMatchedBanner()
                    } else {
                        autoLogin.dismissFailure()
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(bannerTint.opacity(0.4), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private var bannerTint: Color {
        if autoLogin.isMatchedVisible { return AppTheme.green }
        if autoLogin.failureMessage != nil { return AppTheme.orange }
        return AppTheme.accent
    }

    @ViewBuilder
    private var bannerIcon: some View {
        if autoLogin.isMatchedVisible {
            Image(systemName: "checkmark.shield.fill")
                .foregroundStyle(AppTheme.green)
        } else if autoLogin.failureMessage != nil {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(AppTheme.orange)
        } else {
            Image(systemName: "key.fill")
                .foregroundStyle(AppTheme.accent)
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
                        Text("iPhone / iPad 装不了这种插件，网页里看不到画面。改用 App 内的原生实时画面，不需要插件；如果 RTSP 554 没开，也可以先抓一张 HTTP 快照。")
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
                Button {
                    showSnapshot = true
                } label: {
                    Label("抓 HTTP 快照（单帧兜底）", systemImage: "camera.fill")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Text("实时画面：将打开 \(liveURL)（\(liveTemplateName)），已记住密码的摄像头会自动带入并直接连接；否则输入摄像头密码后点「连接画面」。")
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
        autoLogin.beginIfNeeded()
        let result = await WebEntryFinder.discover(ip: host, openPorts: ports, preferredPaths: preferredPaths)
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
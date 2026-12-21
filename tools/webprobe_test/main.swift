import Foundation

func check(_ name: String, _ cond: Bool) -> Bool {
    print((cond ? "PASS " : "FAIL ") + name)
    return cond
}

var allOK = true

// 1. 识别摄像头常见的 goAhead 404 错误页（HTTP 200 也可能返回这种页面）
let errBody = """
<html><head><title>Document Error: Site or Page Not Found</title></head>
<body><h2>Access Error: Site or Page Not Found</h2>
<p>Cannot open URL</p></body></html>
"""
allOK = check("goAhead error page classified as errorPage",
              WebPageClassifier.classify(status: 200, contentType: "text/html", body: errBody) == .errorPage) && allOK
allOK = check("isEmbeddedErrorPage detects goAhead text",
              WebPageClassifier.isEmbeddedErrorPage(title: "Document Error: Site or Page Not Found", text: "Access Error: Site or Page Not Found\nCannot open URL")) && allOK

// 2. 正常登录页判为 ok
let loginBody = """
<!DOCTYPE html><html><head><title>登录</title></head>
<body><form action="/login" method="post"><input type="text" name="user"><input type="password" name="pwd"><button>登录</button></form><script src="/js/app.js"></script></body></html>
"""
allOK = check("normal login page classified as ok",
              WebPageClassifier.classify(status: 200, contentType: "text/html; charset=utf-8", body: loginBody) == .ok) && allOK
allOK = check("normal login page not flagged as error",
              !WebPageClassifier.isEmbeddedErrorPage(title: "登录", text: "用户名 密码 登录")) && allOK

// 3. 401 视为需要登录（有效管理页）
allOK = check("HTTP 401 classified as authRequired",
              WebPageClassifier.classify(status: 401, contentType: "text/html", body: loginBody, wwwAuthenticate: "Basic realm=\"cam\"") == .authRequired) && allOK

// 4. JSON / SDK 服务返回判为非网页
allOK = check("JSON response classified as nonHTML",
              WebPageClassifier.classify(status: 200, contentType: "application/json", body: "{\"status\":\"ok\",\"device\":\"ipc\"}") == .nonHTML) && allOK

// 5. 404 状态码
allOK = check("HTTP 404 classified as notFound",
              WebPageClassifier.classify(status: 404, contentType: "text/html", body: loginBody) == .notFound) && allOK

// 6. 候选地址排序：80 在前，已知 8000 也在列表里，且包含 http/https 兜底
let bases = WebEntryFinder.baseCandidates(ip: "192.168.1.245", openPorts: [80, 554, 8000]).map { $0.absoluteString }
allOK = check("base candidates start with http://ip", bases.first == "http://192.168.1.245") && allOK
allOK = check("base candidates include port 8000 and https", bases.contains("http://192.168.1.245:8000") && bases.contains("https://192.168.1.245")) && allOK
let customBases = WebEntryFinder.baseCandidates(ip: "192.168.1.50", openPorts: [8888]).map { $0.absoluteString }
allOK = check("custom reported port 8888 is probed first", customBases.first == "http://192.168.1.50:8888") && allOK

// 7. 摄像头“需要下载浏览器插件”提示页识别（水星 MIPC3286W-4 / TP-LINK 等）
let pluginText = "预览 信息 设置 admin 帮助 本地文件 退出\n点击此处下载浏览器插件，安装后请重新进入该页面\n主码流 实时"
allOK = check("MIPC web plugin prompt detected",
              WebPageClassifier.requiresPlugin(title: "水星安防 | MIPC3286W-4 5.0", text: pluginText)) && allOK
allOK = check("plugin prompt detected in english",
              WebPageClassifier.requiresPlugin(title: "IP Camera", text: "Please download the plugin and re-open this page")) && allOK
allOK = check("normal live preview page not flagged as plugin prompt",
              !WebPageClassifier.requiresPlugin(title: "水星安防 | MIPC3286W-4 5.0", text: "预览 信息 设置 主码流 子码流 正在播放 实时画面")) && allOK
allOK = check("empty page not flagged as plugin prompt",
              !WebPageClassifier.requiresPlugin(title: "", text: "")) && allOK
allOK = check("goAhead 404 page not flagged as plugin prompt",
              !WebPageClassifier.requiresPlugin(title: "Document Error: Site or Page Not Found", text: "Access Error: Site or Page Not Found Cannot open URL")) && allOK

// 8. 标题提取
allOK = check("title extraction", WebPageClassifier.title(in: "<html><head><TITLE> 登录页 </TITLE></head></html>") == "登录页") && allOK

print(allOK ? "ALL PASS" : "SOME FAILED")
exit(allOK ? 0 : 1)

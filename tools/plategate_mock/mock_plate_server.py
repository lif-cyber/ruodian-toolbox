#!/usr/bin/env python3
"""本地 mock 车牌识别相机后台，用于模拟器验证「车牌道闸识别 → 自动填表登录」。

用法：
  python3 -u mock_plate_server.py --port 18080 --user admin --pass 123456
  python3 -u mock_plate_server.py --port 18081 --basic --user admin --pass admin
"""
import argparse
import base64
import http.server
import socketserver
import sys
import urllib.parse


LOGIN_HTML = """<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title>
<style>
  body {{ font-family: -apple-system, "PingFang SC", sans-serif; background: #f2f4f7; margin: 0; padding: 28px 18px; }}
  .card {{ background: #fff; border-radius: 16px; padding: 22px; box-shadow: 0 4px 18px rgba(0,0,0,.08); max-width: 420px; margin: 24px auto; }}
  h1 {{ font-size: 20px; margin: 0 0 6px; }}
  p.sub {{ color: #667085; font-size: 13px; margin: 0 0 18px; }}
  label {{ display: block; font-size: 13px; color: #475467; margin: 12px 0 6px; }}
  input {{ width: 100%; box-sizing: border-box; padding: 11px 12px; font-size: 16px; border: 1px solid #d0d5dd; border-radius: 10px; }}
  button {{ margin-top: 18px; width: 100%; padding: 12px; font-size: 16px; font-weight: 600; color: #fff; background: #1677ff; border: 0; border-radius: 10px; }}
  .err {{ background: #fff1f0; color: #cf1322; border-radius: 8px; padding: 9px 11px; font-size: 13px; margin-bottom: 10px; }}
  .foot {{ color: #98a2b3; font-size: 12px; margin-top: 14px; text-align: center; }}
</style>
</head>
<body>
<div class="card">
  <h1>{title}</h1>
  <p class="sub">车牌识别相机 · 设备管理后台</p>
  {error}
  <form method="post" action="/login" autocomplete="off">
    <label for="username">用户名</label>
    <input id="username" name="username" type="text" placeholder="请输入用户名" autocomplete="off">
    <label for="password">密码</label>
    <input id="password" name="password" type="password" placeholder="请输入密码" autocomplete="off">
    <button type="submit">登录</button>
  </form>
  <div class="foot">臻识科技 车牌识别一体机 · 默认管理地址 192.168.1.100</div>
</div>
</body>
</html>
"""

DASHBOARD_HTML = """<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>臻识科技 车牌识别相机 - 设备管理</title>
<style>
  body {{ font-family: -apple-system, "PingFang SC", sans-serif; background: #f2f4f7; margin: 0; padding: 22px 16px; }}
  .hero {{ background: #1677ff; color: #fff; border-radius: 16px; padding: 18px; }}
  .hero h1 {{ margin: 0 0 4px; font-size: 20px; }}
  .hero p {{ margin: 0; opacity: .88; font-size: 13px; }}
  .grid {{ display: grid; grid-template-columns: 1fr 1fr; gap: 12px; margin-top: 14px; }}
  .tile {{ background: #fff; border-radius: 14px; padding: 14px; box-shadow: 0 3px 12px rgba(0,0,0,.06); }}
  .tile b {{ display: block; font-size: 17px; margin-bottom: 4px; }}
  .tile span {{ color: #667085; font-size: 12px; }}
  .list {{ background: #fff; border-radius: 14px; padding: 14px; margin-top: 12px; }}
  .list h2 {{ font-size: 15px; margin: 0 0 8px; }}
  .row {{ display: flex; justify-content: space-between; padding: 8px 0; border-top: 1px solid #f0f2f5; font-size: 14px; }}
</style>
</head>
<body>
  <div class="hero">
    <h1>臻识科技 车牌识别相机</h1>
    <p>设备管理 · 已登录管理员 admin</p>
  </div>
  <div class="grid">
    <div class="tile"><b>在线</b><span>设备状态</span></div>
    <div class="tile"><b>192.168.1.100</b><span>管理地址</span></div>
    <div class="tile"><b>VZ-C5R5L</b><span>设备型号</span></div>
    <div class="tile"><b>开放</b><span>道闸控制</span></div>
  </div>
  <div class="list">
    <h2>车牌白名单</h2>
    <div class="row"><span>京A·12345</span><span>月租车 · 有效</span></div>
    <div class="row"><span>沪B·88888</span><span>月租车 · 有效</span></div>
    <div class="row"><span>粤C·66666</span><span>临时车</span></div>
  </div>
</body>
</html>
"""

BASIC_HTML = """<!DOCTYPE html>
<html lang="zh-CN">
<head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>科拓停车管理平台</title></head>
<body style="font-family:-apple-system,'PingFang SC',sans-serif;background:#f4f6fa;padding:24px;">
  <div style="background:#0b5fff;color:#fff;border-radius:16px;padding:18px;">
    <h1 style="margin:0 0 4px;font-size:20px;">科拓停车管理平台</h1>
    <p style="margin:0;font-size:13px;opacity:.9;">HTTP Basic 认证已通过 · 岗亭管理后台</p>
  </div>
  <div style="background:#fff;border-radius:14px;padding:16px;margin-top:14px;">
    <h2 style="font-size:16px;margin:0 0 10px;">停车场设备管理</h2>
    <p style="font-size:14px;color:#475467;margin:6px 0;">车牌识别相机：在线</p>
    <p style="font-size:14px;color:#475467;margin:6px 0;">道闸控制器：在线</p>
    <p style="font-size:14px;color:#475467;margin:6px 0;">剩余车位：128</p>
  </div>
</body>
</html>
"""


class Handler(http.server.BaseHTTPRequestHandler):
    server_version = "Zhenshi-Web/2.4"
    protocol_version = "HTTP/1.1"
    args = None

    def log_message(self, fmt, *args):
        sys.stdout.write("HTTP_LOG " + (fmt % args) + "\n")
        sys.stdout.flush()

    def _send(self, status, body, ctype="text/html; charset=utf-8", extra=None):
        data = body.encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Connection", "close")
        if extra:
            for k, v in extra:
                self.send_header(k, v)
        self.end_headers()
        self.wfile.write(data)
        sys.stdout.flush()

    def _login_page(self, error=""):
        err_html = f'<div class="err">{error}</div>' if error else ""
        title = "科拓 停车管理平台 登录" if self.args.basic else "臻识科技 车牌识别相机 登录"
        return LOGIN_HTML.format(title=title, error=err_html)

    def _check_basic(self):
        hdr = self.headers.get("Authorization", "")
        if not hdr.startswith("Basic "):
            return None
        try:
            raw = base64.b64decode(hdr.split(" ", 1)[1]).decode("utf-8")
            user, _, pw = raw.partition(":")
        except Exception:
            return None
        print(f"BASIC_CRED user={user} pass={pw}", flush=True)
        if user == self.args.user and pw == self.args.pass_:
            print(f"BASIC_SUCCESS user={user} pass={pw}", flush=True)
            return (user, pw)
        return (user, pw)

    def do_GET(self):
        path = urllib.parse.urlparse(self.path).path
        if self.args.basic:
            cred = self._check_basic()
            if cred is None or cred != (self.args.user, self.args.pass_):
                self._send(401, "<html><body>Unauthorized</body></html>",
                           extra=[("WWW-Authenticate", 'Basic realm="Keytop Parking Admin"')])
                return
            self._send(200, BASIC_HTML)
            return

        if path == "/dashboard":
            cookie = self.headers.get("Cookie", "")
            if "rd_session=ok" in cookie:
                print("DASHBOARD_OK", flush=True)
                self._send(200, DASHBOARD_HTML)
            else:
                self._send(302, "", extra=[("Location", "/")])
            return
        # 根路径 / 登录页
        self._send(200, self._login_page())

    def do_POST(self):
        path = urllib.parse.urlparse(self.path).path
        if self.args.basic or path != "/login":
            self._send(404, "<html><body>Not Found</body></html>")
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            length = 0
        raw = self.rfile.read(length).decode("utf-8", errors="replace")
        form = urllib.parse.parse_qs(raw)
        user = (form.get("username") or [""])[0]
        pw = (form.get("password") or [""])[0]
        print(f"FORM_LOGIN_ATTEMPT user={user} pass={pw}", flush=True)
        if user == self.args.user and pw == self.args.pass_:
            print(f"LOGIN_SUCCESS user={user} pass={pw}", flush=True)
            self._send(302, "", extra=[("Location", "/dashboard"), ("Set-Cookie", "rd_session=ok; Path=/")])
        else:
            print(f"LOGIN_FAIL user={user} pass={pw}", flush=True)
            self._send(200, self._login_page("用户名或密码错误，请重新输入"))


class ReuseServer(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=18080)
    ap.add_argument("--user", default="admin")
    ap.add_argument("--pass", dest="pass_", default="123456")
    ap.add_argument("--basic", action="store_true")
    args = ap.parse_args()
    # 避免 args.pass 与关键字冲突，转存到独立命名空间
    ns = argparse.Namespace(user=args.user, pass_=args.pass_, basic=args.basic)
    ns.pass_ = args.pass_

    class H(Handler):
        pass

    # Handler 内通过 self.args.pass_ 访问，补上 pass 属性
    setattr(ns, "pass", args.pass_)
    H.args = ns
    socketserver.TCPServer.allow_reuse_address = True
    with ReuseServer(("127.0.0.1", args.port), H) as httpd:
        print(f"MOCK_PLATE_READY port={args.port} basic={args.basic} user={args.user}", flush=True)
        httpd.serve_forever()


if __name__ == "__main__":
    main()
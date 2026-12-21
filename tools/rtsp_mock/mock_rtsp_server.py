#!/usr/bin/env python3
"""模拟海康/大华风格 RTSP 摄像头（RTP over TCP 交织 + H.264）。

用于本地 Linux 端到端自测和 CI 模拟器播放验证：
  python3 mock_rtsp_server.py --port 18554 --auth digest --user admin --password admin123

支持：OPTIONS / DESCRIBE / SETUP / PLAY / TEARDOWN，Digest（qop=auth）或 Basic 认证，
真实 H.264 码流（fixture.h264，ffmpeg testsrc2 480x270@12fps），SPS+PPS 用 STAP-A 封包，
大 NAL 用 FU-A 分片，RTP 交织通道 0，RTCP 占位包走通道 1。
"""
import argparse
import base64
import hashlib
import os
import re
import select
import socket
import sys
import threading
import time
from urllib.parse import urlsplit

MTU_PAYLOAD = 1200
CHANNEL_RTP = 0
CHANNEL_RTCP = 1
PAYLOAD_TYPE = 96
SSRC = 0x11223344
REALM = "MockCam"
NONCE = "3f4a9c2b7e1d5a6089abcdef01234567"


def log(msg):
    print(f"[mock-rtsp] {msg}", flush=True)


def split_annexb(data):
    starts = [m.start() for m in re.finditer(b"\x00\x00\x01", data)]
    nals = []
    for i, s in enumerate(starts):
        st = s + 3
        if st >= len(data):
            continue
        end = starts[i + 1] if i + 1 < len(starts) else len(data)
        nal = data[st:end]
        if i + 1 < len(starts):
            nal = nal.rstrip(b"\x00")
        if nal:
            nals.append(nal)
    return nals


def nal_type(nal, codec):
    if codec == "h265":
        return (nal[0] >> 1) & 0x3F
    return nal[0] & 0x1F


def load_access_units(path, codec="h264"):
    with open(path, "rb") as f:
        nals = split_annexb(f.read())
    aus, cur = [], []
    for nal in nals:
        t = nal_type(nal, codec)
        if codec == "h265":
            # 新访问单元：遇到 VCL（type 0..31），前面的 VPS/SPS/PPS/SEI 属于同一帧
            if t == 32 and cur:
                aus.append(cur)
                cur = []
            cur.append(nal)
            if t <= 31:
                aus.append(cur)
                cur = []
        else:
            cur.append(nal)
            if t in (1, 5):
                aus.append(cur)
                cur = []
    if cur:
        aus.append(cur)
    if not aus:
        raise RuntimeError("fixture 里没有解析出视频帧")
    return aus


def parse_digest(header):
    body = header[len("Digest"):].strip()
    out = {}
    for m in re.finditer(r'([A-Za-z0-9_-]+)\s*=\s*(?:"([^"]*)"|([^,\s]*))', body):
        out[m.group(1).lower()] = m.group(2) if m.group(2) is not None else m.group(3)
    return out


def check_auth(method, headers, auth_mode, user, password):
    """返回 (ok, error_reason)。"""
    if auth_mode == "none":
        return True, ""
    h = headers.get("authorization", "")
    if auth_mode == "basic":
        expect = "Basic " + base64.b64encode(f"{user}:{password}".encode()).decode()
        return (h == expect), "Basic"
    if not h.lower().startswith("digest "):
        return False, "Digest"
    p = parse_digest(h)
    if p.get("username") != user:
        return False, "Digest"
    uri = p.get("uri", "")
    ha1 = hashlib.md5(f"{user}:{REALM}:{password}".encode()).hexdigest()
    ha2 = hashlib.md5(f"{method}:{uri}".encode()).hexdigest()
    qop = p.get("qop", "")
    if qop == "auth":
        expect = hashlib.md5(
            f"{ha1}:{NONCE}:{p.get('nc','')}:{p.get('cnonce','')}:{qop}:{ha2}".encode()
        ).hexdigest()
    else:
        expect = hashlib.md5(f"{ha1}:{NONCE}:{ha2}".encode()).hexdigest()
    return (p.get("response") == expect), "Digest"


class MockCamera:
    def __init__(self, port, auth_mode, user, password, fixture, fps, codec="h264", allowed_path=None):
        self.port = port
        self.auth_mode = auth_mode
        self.user = user
        self.password = password
        self.codec = codec
        self.allowed_path = allowed_path
        self.aus = load_access_units(fixture, codec)
        self.fps = fps
        self.ticks_per_frame = 90000 // fps
        # SDP sprop 参数集用第一帧前面的 VPS/SPS/PPS（H.264 为 SPS/PPS）
        if codec == "h265":
            vps = next(n for n in self.aus[0] if nal_type(n, codec) == 32)
            sps = next(n for n in self.aus[0] if nal_type(n, codec) == 33)
            pps = next(n for n in self.aus[0] if nal_type(n, codec) == 34)
            params = f"sprop-vps={base64.b64encode(vps).decode()};sprop-sps={base64.b64encode(sps).decode()};sprop-pps={base64.b64encode(pps).decode()}"
            media_line = "a=rtpmap:96 H265/90000\r\n"
            fmtp_line = f"a=fmtp:96 {params}\r\n"
        else:
            sps = next(n for n in self.aus[0] if (n[0] & 0x1F) == 7)
            pps = next(n for n in self.aus[0] if (n[0] & 0x1F) == 8)
            params = f"sprop-parameter-sets={base64.b64encode(sps).decode()},{base64.b64encode(pps).decode()}"
            media_line = "a=rtpmap:96 H264/90000\r\n"
            fmtp_line = f"a=fmtp:96 packetization-mode=1;profile-level-id=42C01F;{params}\r\n"
        self.sdp = (
            "v=0\r\n"
            "o=- 0 0 IN IP4 127.0.0.1\r\n"
            "s=Mock Camera\r\n"
            "c=IN IP4 0.0.0.0\r\n"
            "t=0 0\r\n"
            "a=tool:RuoDian Mock RTSP\r\n"
            "a=control:*\r\n"
            "m=video 0 RTP/AVP 96\r\n"
            + media_line
            + fmtp_line
            + "a=control:trackID=1\r\n"
            "m=audio 0 RTP/AVP 0\r\n"
            "a=rtpmap:0 PCMU/8000\r\n"
            "a=control:trackID=2\r\n"
        )

    def serve(self):
        srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        srv.bind(("127.0.0.1", self.port))
        srv.listen(8)
        log(f"listening on 127.0.0.1:{self.port} auth={self.auth_mode} fps={self.fps} frames={len(self.aus)}")
        while True:
            conn, addr = srv.accept()
            threading.Thread(target=self.handle_conn, args=(conn, addr), daemon=True).start()

    # ---------- RTSP 请求处理 ----------

    def send_response(self, sock, cseq, status, reason, headers=None, body=b""):
        if isinstance(body, str):
            body = body.encode()
        lines = [f"RTSP/1.0 {status} {reason}", f"CSeq: {cseq}", "Server: MockCam/1.0"]
        for k, v in (headers or {}).items():
            lines.append(f"{k}: {v}")
        if body:
            lines.append(f"Content-Length: {len(body)}")
        raw = ("\r\n".join(lines) + "\r\n\r\n").encode() + body
        sock.sendall(raw)

    def unauthorized(self, sock, cseq):
        if self.auth_mode == "basic":
            chal = f'Basic realm="{REALM}"'
        else:
            chal = f'Digest realm="{REALM}", nonce="{NONCE}", qop="auth", algorithm=MD5'
        self.send_response(sock, cseq, 401, "Unauthorized", {"WWW-Authenticate": chal})

    def handle_conn(self, sock, addr):
        log(f"client connected {addr}")
        buf = b""
        streaming = False
        try:
            sock.settimeout(None)
            while True:
                # 先尝试从缓冲区取一条完整请求
                req = self.try_pop_request(buf)
                if req is None:
                    if streaming:
                        # 边发流边监听保活 / TEARDOWN
                        r, _, _ = select.select([sock], [], [], 0.0)
                        if r:
                            chunk = sock.recv(4096)
                            if not chunk:
                                log("client closed during streaming")
                                return
                            buf += chunk
                        continue
                    chunk = sock.recv(4096)
                    if not chunk:
                        log("client disconnected")
                        return
                    buf += chunk
                    continue

                while req is None:
                    chunk = sock.recv(4096)
                    if not chunk:
                        log("client disconnected")
                        return
                    buf += chunk
                    req = self.try_pop_request(buf)
                raw_len, req = req
                buf = buf[raw_len:]
                lines = req.decode("utf-8", "replace").split("\r\n")
                parts = lines[0].split(" ")
                if len(parts) < 3:
                    continue
                method, url = parts[0], parts[1]
                headers = {}
                for line in lines[1:]:
                    if ":" in line:
                        k, v = line.split(":", 1)
                        headers[k.strip().lower()] = v.strip()
                cseq = headers.get("cseq", "0")
                log(f"{method} {url}")

                if method == "OPTIONS":
                    self.send_response(sock, cseq, 200, "OK", {"Public": "OPTIONS, DESCRIBE, SETUP, PLAY, TEARDOWN"})
                    continue

                ok, mode = check_auth(method, headers, self.auth_mode, self.user, self.password)
                if not ok:
                    log(f"  -> 401 need {mode} auth")
                    self.unauthorized(sock, cseq)
                    continue

                if method == "DESCRIBE":
                    req_path = urlsplit(url).path or "/"
                    if self.allowed_path and req_path != self.allowed_path:
                        log(f"  -> 404 path {req_path} != {self.allowed_path}")
                        self.send_response(sock, cseq, 404, "Not Found")
                        continue
                    base = f"rtsp://127.0.0.1:{self.port}{self.allowed_path or '/live/'}"
                    if not base.endswith("/"):
                        base += "/"
                    self.send_response(sock, cseq, 200, "OK", {
                        "Content-Base": base,
                        "Content-Type": "application/sdp",
                    }, self.sdp)
                elif method == "SETUP":
                    transport = headers.get("transport", "")
                    if "TCP" not in transport.upper() or "interleaved" not in transport.lower():
                        self.send_response(sock, cseq, 461, "Unsupported Transport")
                        continue
                    self.send_response(sock, cseq, 200, "OK", {
                        "Transport": "RTP/AVP/TCP;unicast;interleaved=0-1;ssrc=11223344",
                        "Session": "12345678;timeout=60",
                    })
                elif method == "PLAY":
                    self.send_response(sock, cseq, 200, "OK", {
                        "Session": "12345678;timeout=60",
                        "Range": "npt=0.000-",
                    })
                    log("  -> streaming started")
                    streaming = True
                    buf += self.stream_loop(sock, buf)
                    streaming = False
                elif method == "TEARDOWN":
                    self.send_response(sock, cseq, 200, "OK", {"Session": "12345678"})
                    log("  -> teardown")
                    return
                else:
                    self.send_response(sock, cseq, 405, "Method Not Allowed")
        except (ConnectionResetError, BrokenPipeError, OSError) as e:
            log(f"connection {addr} ended: {e}")
        finally:
            try:
                sock.close()
            except OSError:
                pass

    @staticmethod
    def try_pop_request(buf):
        idx = buf.find(b"\r\n\r\n")
        if idx < 0:
            return None
        head = buf[:idx].decode("utf-8", "replace")
        content_length = 0
        for line in head.split("\r\n")[1:]:
            if line.lower().startswith("content-length:"):
                try:
                    content_length = int(line.split(":", 1)[1].strip())
                except ValueError:
                    content_length = 0
        total = idx + 4 + content_length
        if len(buf) < total:
            return None
        return total, buf[:total]

    def stream_loop(self, sock, buf):
        """持续发送 RTP 交织包，同时处理保活（OPTIONS）与 TEARDOWN。返回退出前剩余的 buf。"""
        seq = 1
        timestamp = 0
        frame_idx = 0
        packet_count = 0
        next_send = time.monotonic()
        interval = 1.0 / self.fps

        while True:
            au = self.aus[frame_idx % len(self.aus)]
            for pkt in self.packetize_au(au, seq, timestamp):
                seq = (seq + 1) & 0xFFFF
                frame = b"$" + bytes([CHANNEL_RTP]) + len(pkt).to_bytes(2, "big") + pkt
                sock.sendall(frame)
                packet_count += 1
            # 每 24 帧发一个假的 RTCP 包到通道 1，验证客户端会跳过
            if frame_idx % 24 == 23:
                rtcp = b"\x80\xc8\x00\x06" + b"\x11\x22\x33\x44" + b"\x00" * 20
                sock.sendall(b"$" + bytes([CHANNEL_RTCP]) + len(rtcp).to_bytes(2, "big") + rtcp)

            frame_idx += 1
            timestamp = (timestamp + self.ticks_per_frame) & 0xFFFFFFFF

            next_send += interval
            while True:
                wait = next_send - time.monotonic()
                if wait <= 0:
                    break
                r, _, _ = select.select([sock], [], [], wait)
                if not r:
                    break
                chunk = sock.recv(4096)
                if not chunk:
                    log("client closed while streaming")
                    return b""
                buf += chunk
                while True:
                    req = self.try_pop_request(buf)
                    if req is None:
                        break
                    raw_len, raw = req
                    buf = buf[raw_len:]
                    lines = raw.decode("utf-8", "replace").split("\r\n")
                    parts = lines[0].split(" ")
                    method = parts[0] if parts else ""
                    headers = {}
                    for line in lines[1:]:
                        if ":" in line:
                            k, v = line.split(":", 1)
                            headers[k.strip().lower()] = v.strip()
                    cseq = headers.get("cseq", "0")
                    log(f"(stream) {method} {parts[1] if len(parts) > 1 else ''}")
                    if method == "OPTIONS":
                        self.send_response(sock, cseq, 200, "OK", {"Session": "12345678;timeout=60"})
                    elif method == "GET_PARAMETER":
                        self.send_response(sock, cseq, 200, "OK", {"Session": "12345678;timeout=60"})
                    elif method == "TEARDOWN":
                        self.send_response(sock, cseq, 200, "OK", {"Session": "12345678"})
                        return buf
                    else:
                        self.send_response(sock, cseq, 200, "OK", {"Session": "12345678;timeout=60"})
            if frame_idx % 60 == 0:
                log(f"streamed {frame_idx} frames ({packet_count} RTP packets)")

    def rtp_header(self, marker, seq, timestamp):
        return bytes([
            0x80,
            (0x80 if marker else 0) | PAYLOAD_TYPE,
            (seq >> 8) & 0xFF, seq & 0xFF,
            (timestamp >> 24) & 0xFF, (timestamp >> 16) & 0xFF, (timestamp >> 8) & 0xFF, timestamp & 0xFF,
            (SSRC >> 24) & 0xFF, (SSRC >> 16) & 0xFF, (SSRC >> 8) & 0xFF, SSRC & 0xFF,
        ])

    def packetize_au(self, au, seq, timestamp):
        """把一个访问单元封成若干 RTP 包：H.264 STAP-A/FU-A；H.265 AP/FU。"""
        if self.codec == "h265":
            return self.packetize_au_h265(au, seq, timestamp)
        payloads = []  # [(payload, is_last_of_nal)] 先展开成按 NAL 的包列表，最后给最后一个包打 marker

        # 把相邻的 SPS(7) + PPS(8) 合并为一个 STAP-A 包
        i = 0
        while i < len(au):
            nal = au[i]
            t = nal[0] & 0x1F
            if t == 7 and i + 1 < len(au) and (au[i + 1][0] & 0x1F) == 8:
                sps, pps = nal, au[i + 1]
                payload = bytes([0x78]) + len(sps).to_bytes(2, "big") + sps + len(pps).to_bytes(2, "big") + pps
                payloads.append(payload)
                i += 2
                continue
            if len(nal) <= MTU_PAYLOAD:
                payloads.append(nal)
            else:
                # FU-A 分片
                nal_type = nal[0] & 0x1F
                indicator = (nal[0] & 0xE0) | 28
                body = nal[1:]
                offset = 0
                while offset < len(body):
                    chunk = body[offset:offset + MTU_PAYLOAD]
                    start = offset == 0
                    end = offset + len(chunk) >= len(body)
                    fh = (0x80 if start else 0) | (0x40 if end else 0) | nal_type
                    payloads.append(bytes([indicator, fh]) + chunk)
                    offset += len(chunk)
            i += 1

        packets = []
        for idx, payload in enumerate(payloads):
            marker = idx == len(payloads) - 1
            packets.append(self.rtp_header(marker, seq, timestamp) + payload)
            seq = (seq + 1) & 0xFFFF
        return packets

    def packetize_au_h265(self, au, seq, timestamp):
        """H.265（RFC 7798）：VPS+SPS+PPS 用 AP 合并，大 NAL 用 FU（PayloadHdr type=49）。"""
        payloads = []
        i = 0
        while i < len(au):
            nal = au[i]
            t = nal_type(nal, self.codec)
            if t == 32 and i + 2 < len(au) and nal_type(au[i + 1], self.codec) == 33 and nal_type(au[i + 2], self.codec) == 34:
                payload = bytes([0x60, 0x01])  # PayloadHdr: type 48 (Aggregation Packet)
                for p in (nal, au[i + 1], au[i + 2]):
                    payload += len(p).to_bytes(2, "big") + p
                payloads.append(payload)
                i += 3
                continue
            if len(nal) <= MTU_PAYLOAD:
                payloads.append(nal)
            else:
                # FU: PayloadHdr（保留 layerId/tid 低位，type 改为 49）+ FU header + 数据
                hdr0 = (nal[0] & 0x81) | (49 << 1)
                hdr1 = nal[1]
                body = nal[2:]
                offset = 0
                while offset < len(body):
                    chunk = body[offset:offset + MTU_PAYLOAD - 3]
                    start = offset == 0
                    end = offset + len(chunk) >= len(body)
                    fh = (0x80 if start else 0) | (0x40 if end else 0) | t
                    payloads.append(bytes([hdr0, hdr1, fh]) + chunk)
                    offset += len(chunk)
            i += 1
        packets = []
        for idx, payload in enumerate(payloads):
            marker = idx == len(payloads) - 1
            packets.append(self.rtp_header(marker, seq, timestamp) + payload)
            seq = (seq + 1) & 0xFFFF
        return packets


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=18554)
    ap.add_argument("--auth", choices=["none", "basic", "digest"], default="digest")
    ap.add_argument("--user", default="admin")
    ap.add_argument("--password", default="admin123")
    ap.add_argument("--fixture", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "fixture.h264"))
    ap.add_argument("--codec", choices=["h264", "h265"], default="h264")
    ap.add_argument("--fps", type=int, default=12)
    ap.add_argument("--path", default=None, help="只接受该路径的 DESCRIBE（其它路径返回 404），用于测试自动试路径")
    args = ap.parse_args()
    fixture = args.fixture
    if args.codec == "h265" and args.fixture.endswith("fixture.h264"):
        fixture = os.path.join(os.path.dirname(os.path.abspath(__file__)), "fixture_h265.h264")
    cam = MockCamera(args.port, args.auth, args.user, args.password, fixture, args.fps, codec=args.codec, allowed_path=args.path)
    try:
        cam.serve()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
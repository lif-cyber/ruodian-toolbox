# 弱电工具箱（RuoDianToolbox）iOS

给监控、WiFi 和网络现场工作准备的一站式小工具，SwiftUI 原生，iOS 16+，iPhone 竖屏。

## 功能

- **网络诊断**：我的 IP / 归属地、端口检测、局域网扫描（ICMP Ping + UDP 端口不可达 + TCP 端口三合一发现，手机/电脑/打印机等都会列出；内置常用扫描方案端口预设）、扫描记录（自动保存最近 20 次，可重扫、可删除/清空；两次记录对比新增/下线/端口变化；结果导出/分享纯文本）、设备管理页自动探测（点设备后在应用内打开：自动尝试常见 Web 端口与登录路径，支持自签 HTTPS 和 HTTP 账号密码弹窗登录，遇到“页面未找到”错误页会给出中文诊断）、DNS 多服务器查询、HTTP 检测、网站可用性、Whois(RDAP)
- **监控专项**：摄像头密码库（本机记住成功出过画面 / RTSP 测试成功 / HTTP 快照成功的摄像头账号密码与 RTSP 路径，按 MAC 优先、IP 兜底匹配；再次扫描到同一台直接显示「已记密码」并一键直达画面；按品牌统计密码成功/尝试次数，自动尝试时优先成功率高的已验证密码，再试公开出厂默认账号；支持查看、单条删除和一键清空，密码只存本机不上传）、摄像头专属识别（ONVIF WS-Discovery / 海康 SADP / 大华 DHDiscover，组播+广播+逐台单播兜底，同一设备合并显示型号、品牌、MAC、HTTP 端口、私有端口、固件；可直接用识别出的端口打开管理网页，或一键跳转 RTSP 测试 / 实时画面；网页后台提示“下载/安装浏览器插件”时自动在页面底部弹出「改用 App 实时画面」入口，点击设备卡片也直接进入实时画面）、RTSP 取流测试（OPTIONS + DESCRIBE 握手，Basic / Digest 认证，纯 Swift MD5，解析 SDP 显示视频/音频编码、时钟、轨道；内置海康、大华、水星/TP-LINK、宇视、萤石、乐橙、雄迈/乔安、天视通、天地伟业、有看头/ONVIF、Reolink 等 11 类常见摄像头模板）、RTSP 实时画面（直连摄像头 RTSP over TCP 拉流，纯 Swift 解 RTP / H.264 / H.265，VideoToolbox 硬件解码 + AVSampleBufferDisplayLayer 显示；按识别到的品牌自动选模板，模板不对时自动逐个尝试常见品牌地址并显示进度，出画面后回填实际取流地址；需要登录或账号密码不对时，按识别到的品牌优先尝试密码库里成功率高的已验证密码，再尝试公开的出厂默认账号（每品牌最多 3 个，命中后回填账号密码并在画面下方提醒修改默认密码，失败则给出品牌密码提示；萤石/乐橙无固定默认密码不盲试）；成功出画面后记住账号密码，下次扫描直接带入；网页后台提示“下载浏览器插件”时自动弹出「改用 App 实时画面」入口；不依赖网页插件、不录音不录像）、HTTP 快照兜底（实时画面报 554 Connection refused 或 RTSP 模板不对时，抓一张单帧图片：按品牌自动尝试海康/萤石 ISAPI `/ISAPI/Streaming/channels/101|102/picture`、`/cgi-bin/snapshot.cgi`、大华/乐橙 `snapshot.cgi?channel=1&subtype=0|1`、水星/TP-LINK `snapshot.cgi` / `/snapshot` 等常见 HTTP 快照路径，支持 Basic / Digest 认证、密码库已验证密码与公开默认账号自动尝试（最多 3 个，萤石/乐橙不盲试）、自定义快照路径、保存到相册和分享；成功后同样记住摄像头密码；从摄像头识别卡片、实时画面失败卡片、网页插件提示和首页「HTTP 快照」工具都能进入；识别 ONVIF 型号 `CS-` 开头自动归类为萤石并提示开启本地服务）
- **计算工具**：子网计算器（IPv4/IPv6）、VLSM 划分、IP 范围↔CIDR、IP 转换、MAC 厂商查询（离线 4 万条 OUI）、监控存储容量计算、PoE 功率计算
- **车牌与停车**：车牌识别（拍照 / 相册选图，系统 Vision 本机离线 OCR；`PlateParser` 按省份简称 + 字母规则提取 7 位普通蓝 / 黄牌、8 位新能源小型绿牌 / 大型黄绿牌、警 / 学 / 挂 / 港 / 澳 / 领等特殊车牌，自动纠正 OCR 易混字符 O→0、I→1，支持手动输入校验、一键复制和最近 50 条本机车牌记录；不联网、不上传照片）、车牌道闸识别（连现场 Wi-Fi 扫局域网网页端口，按网页标题 / 正文关键字 / Server 头 / 端口指纹识别臻识 VZ、华夏智信、芊熠、信路通、中控智慧、海康、大华、科拓、捷顺等车牌识别相机、道闸和停车管理后台，列出常见默认 IP / 端口 / 公开出厂默认账号；点「打开后台并自动尝试默认账号」会在应用内打开对应厂家登录页，自动处理 HTTP Basic/Digest 登录框或普通网页登录表单（含说明后台登录路径，如科拓 `/kt_login/index.aspx`），按厂家顺序最多尝试 3 个公开出厂默认账号，命中后顶部提示并回填账号、提醒改密码；加验证码、账号锁定或失败超时自动停止并可手动登录；仅用于自己负责的设备，不修改设备配置）
- **现场助手**：摄像头密码库（已记摄像头与品牌已验证密码、成功率统计，可删除/清空）、WiFi 二维码、编码转换（Base64 / URL / HEX / 时间戳 / JSON / JWT）
- **速查**：常用端口、WiFi 信道、子网掩码表、私有地址段、DHCP 选项

## 出 IPA

没有 Mac：推到 GitHub，Actions 里手动跑 `build-ipa`（或 push 到 main 自动跑），产物在 artifacts 里下载。

macOS 本地：

```bash
brew install xcodegen
xcodegen generate
# 或执行 build.sh
```

产物为**未签名 IPA**，用 SideStore / AltStore / Sideloadly 自签安装。

## 说明

- 所有计算类工具离线可用；探测类功能需联网或本地网络权限。
- iOS 无法读取其他设备 MAC 地址，局域网扫描只显示 IP、发现方式与开放端口。
- 局域网扫描原理：① 对网段发 ICMP Echo；② 对没回 Ping 的地址发 UDP 包并等待 ICMP 端口不可达；③ 对填写的端口做 TCP 连接探测；三种结果合并去重。扫描结果自动保存到本机（最近 20 条）。
- 打开设备管理页原理：先用短超时 HTTP 请求探测常见网页端口（80/443/8080/8443/8001/8081/81/88/8899/8000）与常见登录路径（如海康 `/doc/page/login.asp`、`/index.html` 等），识别嵌入式 goAhead 错误页（Access Error: Site or Page Not Found / Cannot open URL）；找到可用页面优先打开，找不到则显示中文原因。
- 摄像头识别原理：向 239.255.255.250:3702（ONVIF）、239.255.255.250:37020（海康 SADP）、37810（大华 DHDiscover）发组播/广播探测，同时对扫描范围内每个 IP 做单播兜底；iOS 对组播/广播有限制（无 multicast entitlement 时可能发不出去），所以单播兜底很重要，只响应组播的设备可能识别不到。
- RTSP 测试原理：用 POSIX TCP 直连摄像头 RTSP 端口，发 OPTIONS 探测认证方式，再发 DESCRIBE 取 SDP；支持 Basic 与 Digest（MD5 / MD5-sess / qop=auth）；只握手不拉流。
- RTSP 实时画面原理：DESCRIBE → SETUP（`RTP/AVP/TCP;unicast;interleaved=0-1`，TCP 交织，不支持 UDP-only 设备）→ PLAY，解析 SDP sprop 参数集与流内 SPS/PPS/VPS，按 RFC 6184 / RFC 7798 解 H.264 / H.265（单 NAL / STAP-A / AP / FU-A / FU），每 20 秒 OPTIONS 保活；VideoToolbox 建格式描述并硬解，AVSampleBufferDisplayLayer 显示。只显示视频（不播放音频），只支持 H.264 / H.265，不支持加密码流；iPhone 浏览器看不了摄像头网页后台画面是因为厂商网页插件（ActiveX/OCX）或 MSE/私有协议不被 Safari/WKWebView 支持，所以改用通用 RTSP 直连取流；App 会自动识别网页里的“下载浏览器插件 / 安装插件 / download plugin”等提示（`WebPageClassifier.requiresPlugin`），弹出「改用 App 实时画面」并带上识别到的品牌模板。常见品牌模板与凭据：海康 `/Streaming/Channels/101|102`（旧固件 `/h264/ch1/main|sub/av_stream`）；大华/乐橙 `/cam/realmonitor?channel=1&subtype=0|1`（乐橙 WiFi 款备用 `/av0_0|1`）；水星/TP-LINK/Mercusys/Tapo `/stream1|stream2`（双摄 `&channel=1|2`）；宇视 IPC `/media/video1|2`、NVR `/unicast/c1/s0|s1/live`；萤石 `/h264/ch1/main|sub/av_stream`（需在萤石云视频 App 本地服务里开启 RTSP，密码是机身验证码）；雄迈/乔安 `/user={user}&password={pass}&channel=1&stream=0|1.sdp?real_stream`（自动替换账号密码并 URL 编码）；天视通 `/mpeg4` `/mpeg4cif`；天地伟业 `/h264/ch01/main|sub/av_stream`；有看头/通用 ONVIF `/onvif1|2`；Reolink `/h264Preview_01_main|sub`。实时画面只对“路径/模板不对”类错误（DESCRIBE 404、无视频轨、SETUP/PLAY 失败、无数据）自动逐个尝试其他品牌模板（40 秒预算），设备连不上、UDP-only 等直接报错不空等；对 401 认证类错误（要求输入用户名密码 / 用户名或密码不对），会自动按品牌尝试 `RtspTemplates.defaultCredentials` 里公开的出厂默认账号（海康 admin/12345、大华 admin/admin、水星/TP-LINK admin/admin、宇视 admin/123456、雄迈/乔安 admin+空密码、天视通 admin+空密码、天地伟业 admin/111111、有看头 admin/123456、Reolink admin+空密码，未知品牌只试 admin 常见组合；萤石/乐橙返回空并给出机身验证码/RTSP 密码提示；每品牌最多 3 个，且跳过用户已经输入过的组合），命中后 `matchedCredential` 回填到界面并提醒改密码，全部失败则展示已试组合和品牌提示，不无限重试。
- HTTP 快照原理：用 POSIX TCP 直连摄像头 HTTP 管理端口（常见 80/8080），只读 GET 请求单帧抓拍路径；收到 401 后解析 `WWW-Authenticate`，支持 Basic 与 Digest（纯 Swift MD5）；校验响应头/正文是否为 JPEG/PNG/BMP/GIF/WebP 魔数，网页登录页/JSON/HTML 不当作图片；一个路径 404/非图片时自动换下一个常见路径，401 时按品牌最多试 3 个公开默认账号，遇到 403/锁定提示或网络不可达立即停止，不会拿多个密码反复打同一路径。萤石 / 乐橙没有固定默认密码，只发一次不带密码的探测并提示机身验证码或 RTSP 密码。快照只抓单帧、不拉流、不录像、不上传，仅用于自有或已获授权设备。
- 摄像头密码库原理：`CameraCredentialVault` 纯 Foundation，`UserDefaults` 本机 JSON 持久化；摄像头记录优先按归一化 MAC 存储/匹配，没有 MAC 时按 IP，记录 IP、MAC、型号、账号密码、验证方式、成功次数、最近成功时间和 RTSP 端口/路径（快照成功不会覆盖之前已存的 RTSP 路径）；品牌密码库记录每个品牌下密码的尝试次数、成功次数、最近成功时间，自动尝试候选由「已验证自定义密码 + 内置公开默认密码」合并，按成功率 → 成功次数 → 最近成功时间 → 内置顺序排序，最多尝试 3 个；只统计内置默认密码或已在密码库里的密码的尝试，输错一次的临时密码不会入库；实时画面、RTSP 测试、HTTP 快照成功后都会写入。密码仅保存当前手机本机，不上传、不联网同步，可在「摄像头密码库」页面查看/删除/清空。
- 自测：`tools/vault_test`（密码库保存/按 MAC 或 IP 合并/RTSP 路径保留/按品牌成功率排序/3 条候选上限/输错不入库/删除与清空，72 条断言）、`tools/probe_test`（ICMP/UDP）、`tools/webprobe_test`（网页诊断分类）、`tools/scan_test`（ONVIF/SADP/大华解析、合并、MD5/Digest、SDP、对比、导出）、`tools/rtsp_media_test`（SDP 明细 / RTP / H.264 / H.265 解包 / 认证状态 / SETUP URL 候选 / 品牌识别与自动试连候选 / 账号密码占位符）、`tools/rtsp_live_test` + `tools/rtsp_mock/mock_rtsp_server.py`（模拟摄像头 + 真实 H.264 / H.265 fixture + 路径过滤，验证 Digest/Basic/无认证/错密码、AP/FU 分片重组、关键帧间隔、保活/RTCP 跳过）、`tools/snapshot_test` + `tools/snapshot_mock/mock_snapshot_server.py`（品牌快照路径/CS- 萤石识别/图片魔数/HTTP 状态分类/Challenge 解析 + Basic/Digest/默认账号/路径回退真实 HTTP 端到端），均在 GitHub Actions 构建前强制运行；另有模拟器内 RTSP 实时画面播放冒烟测试（`-screen rtsplive`，含 `-rtspvault 1` 密码库记忆二次直连验证）、HTTP 快照冒烟测试（`-screen snapshot`，验证默认账号自动匹配并显示图片、554/端口拒绝错误界面）、模拟器 App 容器持久化校验（确认 `ruodian.camera.credentials.v1` 已落盘且含成功记录）和 `-screen credvault` 密码库页面截图。
- 车牌道闸识别原理：对扫描范围内每台主机并发 TCP 探测网页端口（默认 80/443/8000/8080/81/88/8001/8081/19099/8899，可自行修改），对开放端口发起只读 GET 并读取前 96KB 网页，按厂家关键词、标题、Server 头、登录路径（如海康 `/doc/page/login.asp`、科拓 `/kt_login/index.aspx`）和端口（如臻识 19099）打分识别；同一台设备多个网页端口会分别列出。自动尝试默认账号仅使用各厂家公开的出厂 / IPC 常见值（每厂家最多 3 个、总预算约 38 秒），表单登录通过注入原生 `value` setter 填写用户名/密码并点击登录，随后检测密码框是否消失及“密码错误 / 登录失败 / 账号锁定”等文案；遇到验证码或锁定提示立即停止，全部失败后保留手动登录弹窗。不会保存明文密码，也不会修改设备配置。
- 自测：`tools/plategate_test/main.swift`（9 家车牌/道闸厂家指纹识别、19099 端口兜底、科拓登录路径、路由器/官网不误报、凭据去重上限、URL 拼接，65 条断言）。CI 中还包括本地 mock 车牌相机后台的模拟器扫描 + 自动填表登录实测。
- OUI 数据来自 Wireshark manuf / IEEE OUI 注册表。

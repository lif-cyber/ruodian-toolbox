import Foundation

func check(_ cond: Bool, _ name: String) {
    if cond { print("PASS \(name)") } else { print("FAIL \(name)"); exit(1) }
}

// MARK: MD5 / Digest
check(MD5Hash.hex("") == "d41d8cd98f00b204e9800998ecf8427e", "md5 empty")
check(MD5Hash.hex("abc") == "900150983cd24fb0d6963f7d28e17f72", "md5 abc")
check(MD5Hash.hex("message digest") == "f96b697d7cb7938d525a2f31aaf161d0", "md5 message digest")
let ch = "Digest realm=\"testrealm@host.com\", qop=\"auth,auth-int\", nonce=\"dcd98b7102dd2f0e8b11d0f600bfb0c093\", opaque=\"5ccc069c403ebaf9f0171e9517f40e41\""
let auth = RtspAuth.make(from: ch, username: "Mufasa", password: "Circle Of Life", method: "GET", uri: "/dir/index.html", cnonce: "0a4f113b")
if case .digest(_, _, _, _, _, _, _)? = auth {
    let h = auth?.headerValue ?? ""
    check(h.contains("response=\"6629fae49393a05397450978507c4ef1\""), "digest RFC2617 vector")
    check(h.contains("qop=auth") && h.contains("nc=00000001") && h.contains("opaque="), "digest header fields")
} else { check(false, "digest make") }
let basic = RtspAuth.make(from: "Basic realm=\"cam\"", username: "admin", password: "12345", method: "DESCRIBE", uri: "rtsp://x/", cnonce: "x")
check(basic?.headerValue == "Basic " + Data("admin:12345".utf8).base64EncodedString(), "basic header")

// MARK: url normalize
let u1 = RtspClient.normalizeURL("rtsp://admin:pw@192.168.1.64:554/h264/ch1/main/av_stream")
check(u1?.host == "192.168.1.64" && u1?.port == 554 && u1?.user == "admin" && u1?.pass == "pw", "url parse creds")
check(u1?.uri == "rtsp://192.168.1.64/h264/ch1/main/av_stream", "url uri default port")
let u2 = RtspClient.normalizeURL("192.168.1.108:8554/live")
check(u2?.host == "192.168.1.108" && u2?.port == 8554 && u2?.uri == "rtsp://192.168.1.108:8554/live", "url implicit scheme custom port")
check(RtspClient.normalizeURL("   ") == nil, "url bad")
let u3 = RtspClient.normalizeURL("rtsp://192.168.1.108/cam/realmonitor?channel=1&subtype=0")
check(u3?.uri == "rtsp://192.168.1.108/cam/realmonitor?channel=1&subtype=0", "url query path")
check(u3?.port == 554 && u3?.host == "192.168.1.108", "url query host/port")

// MARK: SDP
let sdp = "v=0\r\no=- 1 1 IN IP4 192.168.1.64\r\ns=Media Server\r\nt=0 0\r\na=control:*\r\nm=video 0 RTP/AVP 96\r\na=rtpmap:96 H264/90000\r\na=control:trackID=1\r\nm=audio 0 RTP/AVP 8\r\na=rtpmap:8 PCMA/8000\r\na=control:trackID=2\r\n"
let tracks = RtspSDPParser.parse(sdp)
check(tracks.count == 2, "sdp tracks count")
check(tracks[0].media == "video" && tracks[0].encoding == "H264" && tracks[0].clock == "90000" && tracks[0].control == "trackID=1", "sdp video h264")
check(tracks[1].media == "audio" && tracks[1].encoding == "PCMA" && tracks[1].control == "trackID=2", "sdp audio pcma")

// MARK: ONVIF parser
let onvif = """
<?xml version="1.0" encoding="UTF-8"?>
<SOAP-ENV:Envelope xmlns:SOAP-ENV="http://www.w3.org/2003/05/soap-envelope"><SOAP-ENV:Body><d:ProbeMatches xmlns:d="http://schemas.xmlsoap.org/ws/2005/04/discovery"><d:ProbeMatch><wsa:EndpointReference xmlns:wsa="http://schemas.xmlsoap.org/ws/2004/08/addressing"><wsa:Address>urn:uuid:11111111-2222-3333-4444-555555555555</wsa:Address></wsa:EndpointReference><d:Types>dn:NetworkVideoTransmitter</d:Types><d:Scopes>onvif://www.onvif.org/type/video_encoder onvif://www.onvif.org/name/DS-2CD2T47WD-L onvif://www.onvif.org/hardware/DS-2CD2T47WD-L onvif://www.onvif.org/manufacturer/HIKVISION</d:Scopes><d:XAddrs>http://192.168.1.64:8080/onvif/device_service</d:XAddrs><d:MetadataVersion>2</d:MetadataVersion></d:ProbeMatch></d:ProbeMatches></SOAP-ENV:Body></SOAP-ENV:Envelope>
"""
let od = OnvifParser.parse(Data(onvif.utf8), senderIP: "192.168.1.64")
check(od.count == 1 && od[0].ip == "192.168.1.64" && od[0].httpPort == 8080 && od[0].model == "DS-2CD2T47WD-L" && od[0].vendor?.lowercased() == "hikvision", "onvif parse")
check(od[0].serviceURL == "http://192.168.1.64:8080/onvif/device_service", "onvif xaddr")

// MARK: SADP parser
let sadp = """
<?xml version="1.0" encoding="UTF-8" ?><ProbeMatch><Uuid>12D17626-0DE1-48DB-97E3-40B106467932</Uuid><Types>inquiry</Types><DeviceType>139991</DeviceType><DeviceDescription>CS-C6TC-32WFR</DeviceDescription><DeviceSN>CS-C6TC-32WFR0120170327CCCH738231995</DeviceSN><CommandPort>8000</CommandPort><HttpPort>80</HttpPort><MAC>68-6d-bc-ee-f8-f0</MAC><IPv4Address>192.168.1.227</IPv4Address><SoftwareVersion>V5.5.85</SoftwareVersion></ProbeMatch>
"""
let sd = SadpParser.parse(Data(sadp.utf8))
check(sd.count == 1 && sd[0].ip == "192.168.1.227" && sd[0].mac == "68:6D:BC:EE:F8:F0" && sd[0].model == "CS-C6TC-32WFR" && sd[0].httpPort == 80 && sd[0].servicePort == 8000 && sd[0].firmware == "V5.5.85", "sadp parse")
let sadpMulti = "<ProbeMatch><IPv4Address>192.168.1.10</IPv4Address><MAC>aa-bb-cc-dd-ee-01</MAC></ProbeMatch>\n<ProbeMatch><IPv4Address>192.168.1.11</IPv4Address><HttpPort>8080</HttpPort><MAC>aa-bb-cc-dd-ee-02</MAC></ProbeMatch>"
check(SadpParser.parse(Data(sadpMulti.utf8)).count == 2, "sadp multi")

// MARK: Dahua parser
let dahuaJSON = """
{"method":"client.notifyDevInfo","params":{"deviceInfo":{"AlarmInputChannels":8,"DeviceClass":"VTO","DeviceType":"VTO2000A-2","HttPort":80,"HttpPort":80,"IPv4Address":{"DefaultGateway":"192.168.1.1","DhcpEnable":false,"IPAddress":"192.168.1.202","SubnetMask":"255.255.255.0"},"MacAddress":"aa:bb:cc:dd:ee:ff","Manufacturer":"General","Port":37777,"SerialNo":"5F04690PAZF0934","Version":"4.300.0000000.1.R","VideoInputChannels":1}}}
"""
var dahuaData = Data([0x20,0x00,0x00,0x00,0x44,0x48,0x49,0x50,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00])
dahuaData.append(contentsOf: [UInt8](repeating: 0, count: 16))
dahuaData.append(Data(dahuaJSON.utf8))
dahuaData.append(contentsOf: [0x0a, 0x00])
let dd = DahuaParser.parse(dahuaData, senderIP: "192.168.1.202")
check(dd.count == 1 && dd[0].ip == "192.168.1.202" && dd[0].model == "VTO2000A-2" && dd[0].httpPort == 80 && dd[0].servicePort == 37777 && dd[0].mac == "AA:BB:CC:DD:EE:FF" && dd[0].firmware == "4.300.0000000.1.R", "dahua parse")
let ddFallback = DahuaParser.parse(Data("{\"method\":\"client.notifyDevInfo\",\"params\":{\"deviceInfo\":{\"DeviceType\":\"IPC-HFW1230\",\"HttpPort\":8080}}}".utf8), senderIP: "192.168.1.55")
check(ddFallback.count == 1 && ddFallback[0].ip == "192.168.1.55" && ddFallback[0].httpPort == 8080, "dahua sender fallback")

// MARK: merge
let merged = CameraDiscoveryEngine.merge(od + sd + dd + ddFallback + [
    CameraDevice(id: "192.168.1.64|SADP", ip: "192.168.1.64", source: "SADP", mac: "11:22:33:44:55:66", model: "DS-2CD", vendor: "海康", httpPort: 80, rtspPort: 554, servicePort: 8000, firmware: nil, serviceURL: nil)
])
let m64 = merged.first { $0.ip == "192.168.1.64" }
check(m64?.mac == "11:22:33:44:55:66" && m64?.httpPort == 8080 && m64?.servicePort == 8000 && m64?.source == "ONVIF + SADP", "merge onvif+sadp by ip")
check(merged.count == 4, "merge count")

// MARK: ScanDiff
let cur = ScanRecord.demo
let prev = ScanRecord.demoOld
let diff = ScanDiff.compute(current: cur, previous: prev)
check(diff.added.count + diff.removed.count > 0 || diff.changed.count > 0, "diff non-empty")
check(diff.added.allSatisfy { h in !prev.hosts.contains(where: { $0.ip == h.ip }) }, "diff added correctness")
check(diff.removed.allSatisfy { h in !cur.hosts.contains(where: { $0.ip == h.ip }) }, "diff removed correctness")
for c in diff.changed {
    guard let old = prev.hosts.first(where: { $0.ip == c.ip }), let now = cur.hosts.first(where: { $0.ip == c.ip }) else { check(false, "diff changed lookup"); break }
    check(Set(c.added) == Set(now.ports).subtracting(old.ports) && Set(c.removed) == Set(old.ports).subtracting(now.ports), "diff ports \(c.ip)")
}
let same = ScanDiff.compute(current: cur, previous: cur)
check(same.added.isEmpty && same.removed.isEmpty && same.changed.isEmpty && same.unchangedCount == cur.hosts.count, "diff identical")
print("diff demo: " + ScanDiff.summaryText(diff))

// MARK: export
let exp = cur.exportText
check(exp.contains("局域网扫描结果") && exp.contains(cur.startIP) && exp.contains(cur.hosts[0].ip), "export text")
print("ALL SCAN TESTS PASS")
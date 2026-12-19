import Foundation

func check(_ name: String, _ cond: Bool) -> Bool {
    print((cond ? "PASS " : "FAIL ") + name)
    return cond
}

var allOK = true

// 1. ICMP 校验和：标准 8 字节 echo request（id=0, seq=1）校验和应为 0xF7FE
let pkt = HostProbe.echoRequest(seq: 1, payload: [])
allOK = check("checksum echo seq=1 == 0800 f7fe 0000 0001", pkt == [8, 0, 0xF7, 0xFE, 0, 0, 0, 1]) && allOK

// 2. UDP 端口不可达：127.0.0.1 的关闭端口会立刻回 ICMP Port Unreachable
let loop = IPMath.parseIPv4("127.0.0.1")!
let udp = HostProbe.udpSweep([loop], timeout: 1.0)
allOK = check("UDP closed-port probe detects 127.0.0.1", udp.contains(loop)) && allOK

#if canImport(Darwin)
// 3. ICMP Ping：macOS 上 127.0.0.1 必须回 Echo Reply
let ping = HostProbe.icmpSweep([loop], timeout: 1.2)
allOK = check("ICMP ping detects 127.0.0.1", ping.contains(loop)) && allOK
#else
print("SKIP ICMP loopback check on non-Darwin (Linux ping socket layout differs)")
#endif

// 4. 不可达的保留地址（TEST-NET-1）不应被误报为在线，且超时应生效
let dead = IPMath.parseIPv4("192.0.2.123")!
let t0 = Date()
let d1 = HostProbe.icmpSweep([dead], timeout: 0.8)
let d2 = HostProbe.udpSweep([dead], timeout: 0.8)
let dt = Date().timeIntervalSince(t0)
allOK = check("192.0.2.123 not reported alive", !d1.contains(dead) && !d2.contains(dead)) && allOK
allOK = check("timeout honored (< 3s for both sweeps)", dt < 3.0) && allOK

// 5. 多地址批量：混合本机与其他地址
let mixed = HostProbe.udpSweep([loop, dead], timeout: 0.8)
allOK = check("mixed batch reports only live host", mixed.contains(loop) && !mixed.contains(dead)) && allOK

print(allOK ? "ALL PASS" : "SOME FAILED")
exit(allOK ? 0 : 1)
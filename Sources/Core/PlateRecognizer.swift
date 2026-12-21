import Foundation

// MARK: - 车牌识别核心（纯 Swift，可离线单测）

enum PlateKind: String, Codable {
    case standard
    case newEnergySmall
    case newEnergyLarge
    case special

    var label: String {
        switch self {
        case .standard: return "普通车牌（7 位）"
        case .newEnergySmall: return "新能源小型车（绿牌）"
        case .newEnergyLarge: return "新能源大型车（黄绿双拼）"
        case .special: return "特殊车牌（警/学/挂/港澳/领）"
        }
    }
}

struct PlateCandidate: Equatable {
    /// 去掉分隔点后的车牌，例如 京A12345
    let plate: String
    /// 省份全称，例如 北京
    let province: String
    let kind: PlateKind
    /// 匹配可信度（0～1，仅用于排序和区分“原样匹配 / 纠正易混字符后匹配”）
    let score: Double

    /// 带分隔点的展示形式：京A·12345
    var display: String { PlateParser.formatDisplay(plate) }

    var confidenceLabel: String {
        score >= 0.9 ? "高" : "中"
    }
}

struct PlateRecord: Codable, Identifiable, Equatable {
    var id = UUID()
    let plate: String
    let kind: String
    let date: Date
    let source: String
}

enum PlateParser {

    static let provinceNames: [Character: String] = [
        "京": "北京", "津": "天津", "沪": "上海", "渝": "重庆",
        "冀": "河北", "豫": "河南", "云": "云南", "辽": "辽宁",
        "黑": "黑龙江", "湘": "湖南", "皖": "安徽", "鲁": "山东",
        "新": "新疆", "苏": "江苏", "浙": "浙江", "赣": "江西",
        "鄂": "湖北", "桂": "广西", "甘": "甘肃", "晋": "山西",
        "蒙": "内蒙古", "陕": "陕西", "吉": "吉林", "闽": "福建",
        "贵": "贵州", "粤": "广东", "青": "青海", "藏": "西藏",
        "川": "四川", "宁": "宁夏", "琼": "海南"
    ]

    static let provinceChars: Set<Character> = Set(provinceNames.keys)
    static let specialSuffixes: Set<Character> = ["挂", "学", "警", "港", "澳", "领"]
    private static let cityLetters: Set<Character> = Set("ABCDEFGHJKLMNPQRSTUVWXYZ")
    private static let serialAlnum: Set<Character> = Set("ABCDEFGHJKLMNPQRSTUVWXYZ0123456789")

    /// 把全角字符转半角并去掉分隔符/噪音，只保留省份字、数字、字母和特殊后缀
    static func normalize(_ raw: String) -> String {
        var out = ""
        for original in raw {
            let ch = halfWidth(original)
            let upper = Character(String(ch).uppercased())
            if provinceChars.contains(upper) || specialSuffixes.contains(upper) {
                out.append(upper)
                continue
            }
            guard let scalar = upper.unicodeScalars.first, upper.unicodeScalars.count == 1 else { continue }
            let v = scalar.value
            if (48...57).contains(v) || (65...90).contains(v) {
                out.append(upper)
            }
        }
        return out
    }

    /// 纠正 OCR 常见易混字符（字母 O → 数字 0，字母 I → 数字 1）
    static func correctConfusions(_ s: String) -> String {
        var out = ""
        for ch in s {
            switch ch {
            case "O": out.append("0")
            case "I": out.append("1")
            default: out.append(ch)
            }
        }
        return out
    }

    /// 从多段 OCR 文本里提取车牌候选（按可信度排序）
    static func extract(from texts: [String]) -> [PlateCandidate] {
        var found: [String: PlateCandidate] = [:]
        var order: [String] = []
        var inputs = texts
        if texts.count > 1 { inputs.append(texts.joined(separator: "\n")) }
        for raw in inputs {
            let compact = normalize(raw)
            guard compact.count >= 7 else { continue }
            let variants: [(String, Bool)] = [(compact, false), (correctConfusions(compact), true)]
            for (variant, corrected) in variants {
                for c in scan(variant, corrected: corrected) {
                    if let old = found[c.plate] {
                        if c.score > old.score { found[c.plate] = c }
                    } else {
                        found[c.plate] = c
                        order.append(c.plate)
                    }
                }
            }
        }
        return order.compactMap { found[$0] }.sorted { $0.score > $1.score }
    }

    static func parseManual(_ input: String) -> [PlateCandidate] {
        extract(from: [input])
    }

    /// 展示形式：京A·12345 / 粤B·D12345
    static func formatDisplay(_ plate: String) -> String {
        let chars = Array(plate)
        guard chars.count > 2 else { return plate }
        return String(chars[0...1]) + "·" + String(chars[2...])
    }

    // MARK: 内部扫描

    private static func scan(_ s: String, corrected: Bool) -> [PlateCandidate] {
        let chars = Array(s)
        guard chars.count >= 7 else { return [] }
        var out: [PlateCandidate] = []
        var i = 0
        while i + 6 < chars.count {
            let p = chars[i]
            guard let province = provinceNames[p] else { i += 1; continue }
            let city = chars[i + 1]
            guard cityLetters.contains(city) else { i += 1; continue }
            let score = corrected ? 0.80 : 0.92

            // 优先尝试 8 位新能源车牌
            if i + 7 < chars.count {
                let serial = Array(chars[(i + 2)...(i + 7)])
                if serial.allSatisfy({ serialAlnum.contains($0) }),
                   let first = serial.first, let last = serial.last,
                   (first == "D" || first == "F" || last == "D" || last == "F") {
                    let plate = String(chars[i...i + 7])
                    let kind: PlateKind = (first == "D" || first == "F") ? .newEnergySmall : .newEnergyLarge
                    out.append(PlateCandidate(plate: plate, province: province, kind: kind, score: score))
                    i += 8
                    continue
                }
            }

            // 7 位普通车牌 / 特殊车牌
            let serial5 = Array(chars[(i + 2)...(i + 6)])
            let head = Array(serial5.dropLast())
            if let last = serial5.last,
               head.allSatisfy({ serialAlnum.contains($0) }),
               serialAlnum.contains(last) || specialSuffixes.contains(last) {
                let plate = String(chars[i...i + 6])
                let kind: PlateKind = specialSuffixes.contains(last) ? .special : .standard
                out.append(PlateCandidate(plate: plate, province: province, kind: kind, score: score))
                i += 7
                continue
            }
            i += 1
        }
        return out
    }

    private static func halfWidth(_ ch: Character) -> Character {
        let scalars = ch.unicodeScalars
        guard scalars.count == 1, let s = scalars.first, s.value >= 0xFF01, s.value <= 0xFF5E else { return ch }
        guard let converted = UnicodeScalar(s.value - 0xFEE0) else { return ch }
        return Character(converted)
    }
}
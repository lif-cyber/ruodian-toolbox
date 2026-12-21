import Foundation

func check(_ name: String, _ cond: Bool) -> Bool {
    print((cond ? "PASS " : "FAIL ") + name)
    return cond
}

var allOK = true

// 1. 普通蓝/黄牌 7 位
let std = PlateParser.extract(from: ["小型汽车 京A·12345 蓝牌"])
allOK = check("standard plate extracted", std.first?.plate == "京A12345") && allOK
allOK = check("standard plate kind", std.first?.kind == .standard) && allOK
allOK = check("standard plate province", std.first?.province == "北京") && allOK
allOK = check("display with middle dot", std.first?.display == "京A·12345") && allOK

// 2. 新能源 8 位（小型绿牌 / 大型黄绿牌）
let neSmall = PlateParser.extract(from: ["粤BD12345"])
allOK = check("new energy small plate extracted", neSmall.first?.plate == "粤BD12345") && allOK
allOK = check("new energy small kind", neSmall.first?.kind == .newEnergySmall) && allOK
allOK = check("new energy small display", neSmall.first?.display == "粤B·D12345") && allOK
let neLarge = PlateParser.extract(from: ["粤B12345D"])
allOK = check("new energy large plate extracted", neLarge.first?.plate == "粤B12345D") && allOK
allOK = check("new energy large kind", neLarge.first?.kind == .newEnergyLarge) && allOK

// 3. 特殊后缀车牌
let police = PlateParser.extract(from: ["苏E1234警"])
allOK = check("special suffix plate extracted", police.first?.plate == "苏E1234警") && allOK
allOK = check("special suffix kind", police.first?.kind == .special) && allOK
let hired = PlateParser.extract(from: ["甘A1234挂"])
allOK = check("trailer plate extracted", hired.first?.plate == "甘A1234挂") && allOK

// 4. OCR 易混字符纠正（O→0、I→1）且原样匹配得分更高
let confused = PlateParser.extract(from: ["京A I2345"])
allOK = check("OCR confusion I -> 1 corrected", confused.first?.plate == "京A12345") && allOK
allOK = check("corrected match has lower score than exact", (confused.first?.score ?? 1) < 0.9) && allOK
let confusedO = PlateParser.extract(from: ["沪B12O45"])
allOK = check("OCR confusion O -> 0 corrected", confusedO.first?.plate == "沪B12045") && allOK

// 5. 全角字符
let fullWidth = PlateParser.extract(from: ["京Ａ１２３４５"])
allOK = check("full-width plate normalized", fullWidth.first?.plate == "京A12345") && allOK

// 6. 手动输入（带点/不带点）
allOK = check("manual input with dot", PlateParser.parseManual("甘A·12345").first?.plate == "甘A12345") && allOK
allOK = check("manual input raw", PlateParser.parseManual("甘A12345").first?.province == "甘肃") && allOK

// 7. 非车牌文本不误识别
allOK = check("random text not a plate", PlateParser.extract(from: ["订单号 A12345，2026-12-21"]).isEmpty) && allOK
allOK = check("short 6-char not a plate", PlateParser.extract(from: ["京A1234"]).isEmpty) && allOK

// 8. 标准车牌后接数字，不被误判为 8 位新能源
let followed = PlateParser.extract(from: ["京A12345 2026年"])
allOK = check("standard plate followed by digits", followed.first?.plate == "京A12345" && followed.first?.kind == .standard) && allOK

// 9. 多段 OCR 文本合并去重
let merged = PlateParser.extract(from: ["京A12345", "京A·12345 蓝牌", "粤BD12345"])
allOK = check("dedupe duplicates across OCR lines", merged.filter { $0.plate == "京A12345" }.count == 1) && allOK
allOK = check("both plates found across lines", merged.count == 2) && allOK

print(allOK ? "ALL PLATE TESTS PASS" : "SOME FAILED")
exit(allOK ? 0 : 1)
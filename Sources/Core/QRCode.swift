import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

enum QRCode {
    /// 把字符串生成黑白色二维码 UIImage（白底，方便保存/分享）
    static func makeImage(from text: String, side: CGFloat = 1024) -> UIImage? {
        guard let data = text.data(using: .utf8) else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let extent = output.extent
        let scale = side / max(extent.width, extent.height)
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let ctx = CIContext()
        guard let cg = ctx.createCGImage(scaled, from: scaled.extent) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: side, height: side)
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let img = renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            UIImage(cgImage: cg).draw(in: CGRect(origin: .zero, size: size))
        }
        return img
    }

    /// 转义 WiFi 二维码里的特殊字符
    static func escape(_ s: String) -> String {
        var out = ""
        for ch in s {
            if ch == "\\" || ch == ";" || ch == "," || ch == ":" || ch == "\"" {
                out.append("\\")
            }
            out.append(ch)
        }
        return out
    }

    /// 生成 WIFI:T:...;S:...;P:...;H:...;; 字符串
    static func wifiPayload(ssid: String, password: String, security: String, hidden: Bool) -> String {
        if security == "nopass" {
            return "WIFI:T:nopass;S:\(escape(ssid));\(hidden ? "H:true;" : "");"
        }
        return "WIFI:T:\(security);S:\(escape(ssid));P:\(escape(password));\(hidden ? "H:true;" : "");"
    }
}
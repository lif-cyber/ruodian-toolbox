import UIKit
import Vision

// MARK: - 本机车牌 OCR（Vision 文字识别 → PlateParser 提取车牌）

enum PlateOCR {

    /// 识别照片里的车牌：先识别整张图；没找到时再识别中央 62% 区域（随手拍车牌通常在画面中间）
    static func recognize(in image: UIImage, completion: @escaping ([PlateCandidate]) -> Void) {
        guard let cg = image.cgImage else {
            DispatchQueue.main.async { completion([]) }
            return
        }
        let orientation = cgOrientation(image.imageOrientation)
        run(cgImage: cg, orientation: orientation) { texts in
            let found = PlateParser.extract(from: texts)
            if !found.isEmpty {
                completion(found)
                return
            }
            guard let cropped = centerCrop(cg, ratio: 0.62) else {
                completion([])
                return
            }
            run(cgImage: cropped, orientation: orientation) { more in
                let merged = PlateParser.extract(from: texts + more)
                completion(merged)
            }
        }
    }

    private static func run(cgImage: CGImage, orientation: CGImagePropertyOrientation,
                            completion: @escaping ([String]) -> Void) {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.minimumTextHeight = 0.004
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try handler.perform([request])
            } catch {
                DispatchQueue.main.async { completion([]) }
                return
            }
            let observations = request.results ?? []
            var texts: [String] = []
            for obs in observations {
                for cand in obs.topCandidates(5) {
                    texts.append(cand.string)
                }
            }
            DispatchQueue.main.async { completion(texts) }
        }
    }

    private static func centerCrop(_ cg: CGImage, ratio: CGFloat) -> CGImage? {
        let w = CGFloat(cg.width)
        let h = CGFloat(cg.height)
        guard w > 10, h > 10 else { return nil }
        let cw = max(1, Int(w * ratio))
        let ch = max(1, Int(h * ratio))
        let rect = CGRect(x: (Int(w) - cw) / 2, y: (Int(h) - ch) / 2, width: cw, height: ch)
        return cg.cropping(to: rect)
    }

    private static func cgOrientation(_ o: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch o {
        case .up: return .up
        case .upMirrored: return .upMirrored
        case .down: return .down
        case .downMirrored: return .downMirrored
        case .left: return .left
        case .leftMirrored: return .leftMirrored
        case .right: return .right
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}
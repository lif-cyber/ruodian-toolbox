import Foundation
import Vision
import AppKit

// macOS host Vision smoke test: reads a local plate image with the same
// VNRecognizeTextRequest settings used by PlateOCR on iOS, then runs the
// result through PlateParser and asserts the expected plate.
// Usage: plateocrhost <path-to-image> [expected-plate]

guard CommandLine.arguments.count >= 2 else {
    print("usage: plateocrhost <image> [expected]")
    exit(2)
}
let imagePath = CommandLine.arguments[1]
let expected = CommandLine.arguments.count >= 3 ? CommandLine.arguments[2] : "京A12345"

func recognize(cgImage: CGImage) throws -> [String] {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = false
    request.recognitionLanguages = ["zh-Hans", "en-US"]
    request.minimumTextHeight = 0.004
    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
    try handler.perform([request])
    var texts: [String] = []
    for observation in request.results ?? [] {
        for candidate in observation.topCandidates(5) {
            texts.append(candidate.string)
        }
    }
    return texts
}

guard let image = NSImage(contentsOfFile: imagePath),
      let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    print("PLATE OCR HOST TEST FAIL: cannot load \(imagePath)")
    exit(1)
}

do {
    var texts = try recognize(cgImage: cgImage)
    print("VISION_FULL:", texts)
    var candidates = PlateParser.extract(from: texts)
    if candidates.isEmpty {
        // Same fallback as PlateOCR: retry on the center 62% crop.
        let w = cgImage.width
        let h = cgImage.height
        let cropW = Int(Double(w) * 0.62)
        let cropH = Int(Double(h) * 0.62)
        let rect = CGRect(x: (w - cropW) / 2, y: (h - cropH) / 2, width: cropW, height: cropH)
        if let cropped = cgImage.cropping(to: rect) {
            texts = try recognize(cgImage: cropped)
            print("VISION_CROP:", texts)
            candidates = PlateParser.extract(from: texts)
        }
    }
    for c in candidates {
        print("PARSED: plate=\(c.plate) display=\(c.display) kind=\(c.kind.rawValue) score=\(c.score)")
    }
    guard let first = candidates.first else {
        print("PLATE OCR HOST TEST FAIL: no plate candidate")
        exit(1)
    }
    guard first.plate == expected else {
        print("PLATE OCR HOST TEST FAIL: expected \(expected), got \(first.plate)")
        exit(1)
    }
    print("PLATE OCR HOST TEST PASS: \(first.plate) / \(first.display) / \(first.kind.label)")
} catch {
    print("PLATE OCR HOST TEST FAIL: \(error)")
    exit(1)
}
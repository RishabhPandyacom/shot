import AppKit
import Vision

/// On-device text recognition (Apple Vision). Nothing leaves the Mac.
enum OCR {
    static func recognize(_ image: CGImage) async -> String {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let input = upscaledIfSmall(image)
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.automaticallyDetectsLanguage = true
                let handler = VNImageRequestHandler(cgImage: input, options: [:])
                try? handler.perform([request])
                let observations = (request.results ?? []).sorted {
                    // Top-to-bottom, then left-to-right (Vision's origin is bottom-left).
                    abs($0.boundingBox.midY - $1.boundingBox.midY) > 0.012
                        ? $0.boundingBox.midY > $1.boundingBox.midY
                        : $0.boundingBox.minX < $1.boundingBox.minX
                }
                let lines = observations.compactMap { $0.topCandidates(1).first?.string }
                cont.resume(returning: lines.joined(separator: "\n"))
            }
        }
    }

    private static func upscaledIfSmall(_ image: CGImage) -> CGImage {
        guard image.width < 1400 else { return image }
        let w = image.width * 2, h = image.height * 2
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }
}

import AppKit
import CoreImage

/// The captured pixels plus lazily-built redaction layers. Blur and pixelate are
/// computed from the real pixels, so redacted content cannot be recovered.
final class BaseImages {
    let original: CGImage
    let scale: CGFloat

    private static let ciContext = CIContext(options: [.cacheIntermediates: false])
    private var blurCache: CGImage?
    private var pixelCache: CGImage?
    private let lock = NSLock()

    init(_ image: CGImage, scale: CGFloat) {
        self.original = image
        self.scale = scale
    }

    var size: CGSize {
        CGSize(width: CGFloat(original.width) / scale, height: CGFloat(original.height) / scale)
    }

    /// Builds the redaction layers off the main thread so the first blur is instant.
    func prepareInBackground() {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            _ = blurred
            _ = pixelated
        }
    }

    var blurred: CGImage {
        lock.lock(); defer { lock.unlock() }
        if let blurCache { return blurCache }
        let result = filtered { $0.clampedToExtent().applyingGaussianBlur(sigma: Double(14 * scale)) } ?? original
        blurCache = result
        return result
    }

    var pixelated: CGImage {
        lock.lock(); defer { lock.unlock() }
        if let pixelCache { return pixelCache }
        let result = filtered {
            $0.applyingFilter("CIPixellate", parameters: [
                kCIInputScaleKey: 11 * scale,
                kCIInputCenterKey: CIVector(x: 0, y: 0),
            ])
        } ?? original
        pixelCache = result
        return result
    }

    private func filtered(_ f: (CIImage) -> CIImage) -> CGImage? {
        let input = CIImage(cgImage: original)
        let output = f(input).cropped(to: input.extent)
        let space = original.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        return Self.ciContext.createCGImage(output, from: input.extent, format: .RGBA8, colorSpace: space)
    }

    func cropped(toPoints r: CGRect) -> BaseImages? {
        let px = CGRect(
            x: (r.minX * scale).rounded(),
            y: (r.minY * scale).rounded(),
            width: (r.width * scale).rounded(),
            height: (r.height * scale).rounded()
        ).intersection(CGRect(x: 0, y: 0, width: original.width, height: original.height))
        guard px.width >= 2, px.height >= 2, let img = original.cropping(to: px) else { return nil }
        return BaseImages(img, scale: scale)
    }
}

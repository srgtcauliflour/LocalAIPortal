import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UIKit

/// A model-sized input and the exact inverse transform for this batch.
/// Imported images are upright and bounded before the first full decode.
struct EditInput {
    let canvas: CGImage
    private let region: CGRect
    private let original: CGImage
    private let selection: CIImage?
    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func decode(_ data: Data) throws -> UIImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 1536
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw ImageEngineError.editFailed }
        return UIImage(cgImage: cg)
    }

    init(source: UIImage, mask: UIImage?, feather: Double, size: CGSize) throws {
        guard let cg = source.cgImage else { throw ImageEngineError.editFailed }
        original = cg
        let base = CIImage(cgImage: cg)
        let scale = min(size.width / base.extent.width, size.height / base.extent.height)
        let w = max(1, (base.extent.width * scale).rounded())
        let h = max(1, (base.extent.height * scale).rounded())
        let rect = CGRect(x: floor((size.width - w) / 2), y: floor((size.height - h) / 2),
                          width: w, height: h)
        region = rect
        let fitted = base.transformed(by: CGAffineTransform(scaleX: w / base.extent.width,
                                                             y: h / base.extent.height))
            .transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
            .clampedToExtent()
        guard let padded = Self.context.createCGImage(fitted, from: CGRect(origin: .zero, size: size))
        else { throw ImageEngineError.editFailed }
        canvas = padded

        guard let mask else {
            selection = nil
            return
        }
        guard let pixels = mask.cgImage, pixels.width == cg.width, pixels.height == cg.height
        else { throw ImageEngineError.editFailed }
        let hard = CIImage(cgImage: pixels)
        if feather > 0 {
            let soft = hard.clampedToExtent()
                .applyingGaussianBlur(sigma: feather * base.extent.width)
                .cropped(to: base.extent)
            // Soften inwards only. Black pixels outside the brush must stay black.
            let clip = CIFilter.minimumCompositing()
            clip.inputImage = soft
            clip.backgroundImage = hard
            guard let clipped = clip.outputImage else { throw ImageEngineError.editFailed }
            selection = clipped
        } else {
            selection = hard
        }
    }

    func finish(_ image: CGImage) throws -> UIImage {
        guard image.width == canvas.width, image.height == canvas.height else {
            throw ImageEngineError.editFailed
        }
        let edit = CIImage(cgImage: image).cropped(to: region)
            .transformed(by: CGAffineTransform(translationX: -region.minX, y: -region.minY))
        let base = CIImage(cgImage: original)
        let scaled = edit.clampedToExtent().transformed(by: CGAffineTransform(
            scaleX: base.extent.width / region.width, y: base.extent.height / region.height))
            .cropped(to: base.extent)
        let output: CIImage
        if let selection {
            let blend = CIFilter.blendWithMask()
            blend.inputImage = scaled
            blend.backgroundImage = base
            blend.maskImage = selection
            guard let composite = blend.outputImage else { throw ImageEngineError.editFailed }
            output = composite
        } else {
            output = scaled
        }
        guard let result = Self.context.createCGImage(output, from: base.extent)
        else { throw ImageEngineError.editFailed }
        return UIImage(cgImage: result)
    }
}

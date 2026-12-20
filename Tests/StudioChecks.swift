// Run the same Core Image transforms on a Mac runner without UIKit or model weights.
import Foundation
import CoreImage
import ImageIO

struct UIImage {
    let cgImage: CGImage?
}
enum ImageEngineError: Error { case editFailed }

@main
enum StudioChecks {
    static let context = CIContext(options: [.useSoftwareRenderer: true])

    static func pixels(_ image: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(CIImage(cgImage: image), toBitmap: &pixel, rowBytes: 4,
                       bounds: CGRect(x: x, y: y, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        return pixel
    }

    static func runFrame(width: Int, height: Int, size: CGSize) throws {
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        let black = CIImage(color: .black)
        let white = CIImage(color: .white)
        let region = rect.insetBy(dx: rect.width / 4, dy: rect.height / 4)
        let centre = white.cropped(to: region).composited(over: black)
        let source = UIImage(cgImage: context.createCGImage(black, from: rect)!)
        let mask = UIImage(cgImage: context.createCGImage(centre, from: rect)!)
        let render = context.createCGImage(white, from: CGRect(origin: .zero, size: size))!
        for feather in [0.0, 0.025] {
            let input = try EditInput(source: source, mask: mask, feather: feather, size: size)
            let cg = try input.finish(render).cgImage!
            precondition(cg.width == width && cg.height == height)
            precondition(pixels(cg, width / 2, height / 2)[0] >= 245)
            precondition(pixels(cg, width / 4 - 1, height / 2)[0] <= 2)
            precondition(pixels(cg, 0, 0)[0] <= 2)
        }
        // A round trip keeps all four corners in frame and the centre aligned.
        let markers = white.cropped(to: rect.insetBy(dx: 0, dy: 0))
        let inside = black.cropped(to: rect.insetBy(dx: 10, dy: 10))
        let border = context.createCGImage(inside.composited(over: markers), from: rect)!
        let fitted = try EditInput(source: UIImage(cgImage: border), mask: nil, feather: 0, size: size)
        let out = try fitted.finish(fitted.canvas).cgImage!
        for x in [3, width - 4] {
            for y in [3, height - 4] { precondition(pixels(out, x, y)[0] > 200) }
        }
        precondition(pixels(out, width / 2, height / 2)[0] < 10)
        do {
            _ = try EditInput(source: source, mask: UIImage(cgImage: render), feather: 0, size: size)
            preconditionFailure("Mismatched mask accepted")
        } catch ImageEngineError.editFailed {}
        do {
            _ = try fitted.finish(border)
            preconditionFailure("Mismatched model output accepted")
        } catch ImageEngineError.editFailed {}
    }

    static func testPlans() throws {
        let names = [
            "Unet.mlmodelc/model", "vocab.json", "merges.txt", "other.safetensors",
            "XL/UnetChunk1.mlmodelc/model", "XL/UnetChunk2.mlmodelc/model",
            "XL/VAEEncoder.mlmodelc/model", "XL/merges.txt", "XL/vocab.json",
            "preview.png", "alt.zip", "ControlledUnet.mlmodelc/model"
        ]
        let files = names.map { HFFile(type: "file", path: $0, size: 5, lfs: nil) }
        let plans = try InstallPlanner.plans(repo: "test/example", kind: .image, files: files)
        precondition(plans.count == 3)
        let root = plans.first { $0.variant == "compiled" }!
        precondition(root.editingSupport == "Text to image only")
        precondition(!root.files.contains { $0.path.hasPrefix("XL/") || $0.path.hasSuffix("safetensors") })
        precondition(plans.first { $0.variant == "XL" }!.editingSupport == "Create and edit")
        precondition(plans.first { $0.variant == "alt.zip" }!.editingSupport.contains("unpacking"))
    }

    static func main() throws {
        try testPlans()
        for size in [CGSize(width: 128, height: 128), CGSize(width: 192, height: 128)] {
            for (w, h) in [(80, 160), (160, 80), (128, 132), (100, 100)] {
                try runFrame(width: w, height: h, size: size)
            }
        }
        print("Passed model plans, aspect ratios, mask boundaries and invalid input checks")
    }
}

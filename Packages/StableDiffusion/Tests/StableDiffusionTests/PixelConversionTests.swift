import CoreGraphics
import CoreML
import XCTest
@testable import StableDiffusion

@available(macOS 13.1, iOS 16.2, *)
final class PixelConversionTests: XCTestCase {
    func testRepeatedConversionsOfOddWidthImage() throws {
        let width = 17
        let height = 9
        let count = width * height
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let source = try XCTUnwrap(ctx.makeImage())
        for _ in 0..<25 {
            let result = try source.planarRGBShapedArray(minValue: -1, maxValue: 1)
            XCTAssertEqual(result.shape, [1, 3, height, width])
            let values = result.scalars
            XCTAssertTrue(values.prefix(count).allSatisfy { $0 > 0.98 })
            XCTAssertTrue(values.dropFirst(count).allSatisfy { $0 < -0.98 })
        }
    }
}

import CoreML
import XCTest
@testable import StableDiffusion

@available(macOS 13.1, *)
final class StarterSmoke: XCTestCase {
    func testGenerateAndEdit() throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["STARTER_MODEL"])
        let config = MLModelConfiguration()
        config.computeUnits = .cpuOnly
        let model = try StableDiffusionPipeline(
            resourcesAt: URL(fileURLWithPath: path), controlNet: [],
            configuration: config, reduceMemory: true)
        defer { model.unloadResources() }
        try model.loadResources()
        let size = model.outputPixelSize
        print("Model canvas", size.width, size.height)
        var request = PipelineConfiguration(prompt: "ink illustration of a lighthouse at sunset")
        request.stepCount = 4
        request.seed = 17
        request.schedulerType = .dpmSolverMultistepScheduler
        for pass in 1...2 {
            let images = try model.generateImages(configuration: request) { _ in true }
            XCTAssertEqual(images.count, 1)
            let image = try XCTUnwrap(images[0])
            XCTAssertEqual(image.width, size.width)
            XCTAssertEqual(image.height, size.height)
            let values = try image.planarRGBShapedArray(minValue: -1, maxValue: 1).scalars
            XCTAssertGreaterThan(values.max()! - values.min()!, 0.1)
            print("Completed pass", pass, image.width, image.height)
            request.startingImage = image
            request.strength = 0.5
            request.prompt = "ink illustration of a lighthouse in a storm"
        }
    }
}

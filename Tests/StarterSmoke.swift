import CoreML
import XCTest
import StableDiffusion

@available(macOS 13.1, *)
final class StarterSmoke: XCTestCase {
    func testGenerateAndEdit() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let zip = StarterInstaller.partial(in: directory)
        let paused = expectation(description: "First few megabytes written")
        paused.assertForOverFulfill = false
        let task = Task {
            try await StarterTransfer.download(to: zip, allowMobile: false) { received in
                if received > 4_000_000 { paused.fulfill() }
            }
        }
        await fulfillment(of: [paused], timeout: 120)
        task.cancel()
        _ = await task.result
        let prefix = StarterModel.fileSize(zip)
        print("Saved partial bytes", prefix)
        XCTAssertGreaterThan(prefix, 0)
        XCTAssertLessThan(prefix, StarterModel.bytes)
        try await StarterInstaller.run(in: directory, allowMobile: false) { stage, received in
            if stage != "Downloading" || received == prefix || received == 0 {
                print(stage, received)
            }
        }
        let resources = directory.appendingPathComponent(StarterInstaller.folderName)
        let path = resources.path
        XCTAssertFalse(FileManager.default.fileExists(atPath: resources.appendingPathComponent("ControlledUnet.mlmodelc").path))
        print("Installed and verified", StarterModel.fileSize(zip))
        try FileManager.default.removeItem(at: zip)
        try runModel(path)
    }

    private func runModel(_ path: String) throws {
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

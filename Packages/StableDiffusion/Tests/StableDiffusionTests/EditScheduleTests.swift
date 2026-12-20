import CoreML
import XCTest
@testable import StableDiffusion

@available(macOS 13.1, iOS 16.2, *)
final class EditScheduleTests: XCTestCase {
    func testGentleEditsAlwaysHaveANoiseStep() {
        let sample = MLShapedArray<Float32>(scalars: [1], shape: [1])
        let zero = MLShapedArray<Float32>(scalars: [0], shape: [1])
        for steps in 4...50 {
            let scheduler = DPMSolverMultistepScheduler(stepCount: steps)
            XCTAssertEqual(scheduler.calculateTimesteps(strength: nil), scheduler.timeSteps)
            for strength: Float in [0, 0.1, 0.25, 0.6, 0.95, 1] {
                let times = scheduler.calculateTimesteps(strength: strength)
                let count = max(1, Int(Float(steps) * strength))
                XCTAssertEqual(times, Array(scheduler.timeSteps.suffix(count)))
                let noisy = scheduler.addNoise(originalSample: sample, noise: [zero], strength: strength)
                XCTAssertEqual(noisy[0].scalars[0], sqrt(scheduler.alphasCumProd[times[0]]), accuracy: 1e-5)
            }
        }
    }
}

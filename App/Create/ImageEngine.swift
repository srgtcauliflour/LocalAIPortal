import CoreML
import Foundation
import StableDiffusion
import SwiftUI
import UIKit

/// Everything needed for one image generation.
struct ImageRequest {
    var prompt: String
    var negativePrompt: String
    var steps: Int
    var guidance: Float
    var seed: UInt32
    /// Source image for image-to-image and masked edits.
    var source: UIImage?
    /// How far the result may move from `source` (0...1).
    var strength: Float
    /// White where the image may change. Requires `source`.
    var mask: UIImage?
    var feather: Double
}

enum ImageEngineError: LocalizedError {
    case noModel
    case noEncoder
    case editFailed
    case busy
    case filtered
    case cancelled

    var errorDescription: String? {
        switch self {
        case .noModel: return "Load an image model first."
        case .noEncoder:
            return
                "This model has no image encoder (VAEEncoder), so it can only create images from text."
        case .editFailed: return "Couldn’t apply the edit safely. Your original is unchanged."
        case .busy: return "Wait for the current render to finish."
        case .filtered: return "The model's safety filter blocked this image."
        case .cancelled: return "Cancelled."
        }
    }
}

/// Runs Stable Diffusion models on the device with Core ML.
@MainActor
final class ImageEngine: ObservableObject {
    enum State: Equatable {
        case idle
        case loading(String)
        case ready(String)
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var isGenerating = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var progressText = ""

    private var pipeline: (any StableDiffusionPipelineProtocol)?
    private var loaded: InstalledModel?
    private var pixelSize = CGSize(width: 512, height: 512)
    private var activePass: UUID?
    private var loadedSignature = ""
    private let cancelFlag = Flag()

    var loadedModelID: String? { loaded?.id }
    var isBusy: Bool { isGenerating }

    @Published private(set) var stopping = false

    func unload() {
        guard !isBusy else { return }
        releasePipeline()
    }

    private func releasePipeline() {
        pipeline?.unloadResources()
        pipeline = nil
        loaded = nil
        loadedSignature = ""
        state = .idle
    }

    private func load(_ model: InstalledModel, settings: AppSettings) async throws {
        let units = settings.computeChoice.units(for: model)
        let lowMemory = settings.lowMemoryImages || model.isXL
        let useSafety = settings.useSafetyChecker
        let signature = "\(model.id)|\(units.rawValue)|\(lowMemory)|\(useSafety)"
        guard signature != loadedSignature else { return }

        releasePipeline()
        state = .loading(model.displayName)
        let directory = model.directory
        let isXL = model.isXL

        do {
            let result = try await Task.detached(priority: .userInitiated) {
                () throws -> (any StableDiffusionPipelineProtocol, CGSize) in
                let configuration = MLModelConfiguration()
                configuration.computeUnits = units
                if isXL {
                    let pipeline = try StableDiffusionXLPipeline(
                        resourcesAt: directory, configuration: configuration,
                        reduceMemory: lowMemory)
                    try pipeline.loadResources()
                    let size = pipeline.outputPixelSize
                    return (pipeline, CGSize(width: size.width, height: size.height))
                } else {
                    let pipeline = try StableDiffusionPipeline(
                        resourcesAt: directory, controlNet: [], configuration: configuration,
                        disableSafety: !useSafety, reduceMemory: lowMemory)
                    try pipeline.loadResources()
                    let size = pipeline.outputPixelSize
                    return (pipeline, CGSize(width: size.width, height: size.height))
                }
            }.value
            pipeline = result.0
            pixelSize = result.1
            loaded = model
            loadedSignature = signature
            state = .ready(model.displayName)
        } catch {
            state = .failed(
                "Could not load \(model.displayName): \(error.localizedDescription)")
            throw error
        }
    }

    func cancel() {
        stopping = true
        cancelFlag.set(true)
    }

    // Keep the model and prepared input alive for the batch, with only one
    // diffusion pass in flight. Cancellation applies to loading as well.
    func render(_ request: ImageRequest, count: Int, model: InstalledModel,
                settings: AppSettings, onImage: (UIImage, UInt32) -> Void) async throws {
        guard !isBusy else { throw ImageEngineError.busy }
        guard request.source == nil || model.supportsEditing else { throw ImageEngineError.noEncoder }
        cancelFlag.set(false)
        isGenerating = true
        progress = 0
        progressText = "Preparing…"
        ScreenActivity.begin()
        defer {
            activePass = nil
            isGenerating = false
            stopping = false
            ScreenActivity.end()
        }

        let useSafety = settings.useSafetyChecker
        let reduced = settings.lowMemoryImages || model.isXL
        try await load(model, settings: settings)
        guard let pipeline else { throw ImageEngineError.noModel }
        // An early exit skips the library's normal post-step cleanup.
        var completed = false
        defer {
            if reduced && !completed { pipeline.unloadResources() }
        }
        guard !cancelFlag.get() else { throw ImageEngineError.cancelled }
        let size = pixelSize
        let input = try await Task.detached(priority: .userInitiated) {
            try request.source.map { try EditInput(source: $0, mask: request.mask,
                                                  feather: request.feather, size: size) }
        }.value

        var configuration = PipelineConfiguration(prompt: request.prompt)
        configuration.negativePrompt = request.negativePrompt
        configuration.stepCount = max(1, request.steps)
        configuration.guidanceScale = request.guidance
        configuration.seed = request.seed
        configuration.imageCount = 1
        configuration.schedulerType = .dpmSolverMultistepScheduler
        configuration.disableSafety = !useSafety
        if let cgSource = input?.canvas {
            configuration.startingImage = cgSource
            configuration.strength = min(0.99, max(0.05, request.strength))
        }
        if model.isXL {
            configuration.encoderScaleFactor = 0.13025
            configuration.decoderScaleFactor = 0.13025
            configuration.originalSize = Float32(size.width)
            configuration.targetSize = Float32(size.width)
        }

        let flag = cancelFlag
        for index in 0..<count {
            guard !flag.get() else { throw ImageEngineError.cancelled }
            let pass = UUID()
            activePass = pass
            configuration.seed = request.seed &+ UInt32(index)
            let config = configuration
            let label = "Image \(index + 1) of \(count)"
            progressText = label
            progress = Double(index) / Double(count)
            let image = try await Task.detached(priority: .userInitiated) {
                [weak self] () throws -> UIImage in
                let images = try pipeline.generateImages(configuration: config) { step in
                    let done = step.step + 1
                    let total = max(1, step.stepCount)
                    Task { @MainActor [weak self] in
                        guard let self, self.activePass == pass else { return }
                        self.progress = (Double(index) + Double(done) / Double(total)) / Double(count)
                        self.progressText = "\(label) · Step \(done) of \(total)"
                    }
                    return !flag.get()
                }
                guard !flag.get() else { throw ImageEngineError.cancelled }
                guard let first = images.first, let cg = first else { throw ImageEngineError.filtered }
                if let input { return try input.finish(cg) }
                return UIImage(cgImage: cg)
            }.value
            guard !flag.get() else { throw ImageEngineError.cancelled }
            onImage(image, config.seed)
        }
        completed = true
    }
}

/// Thread-safe boolean used to stop a running generation.
final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func set(_ newValue: Bool) {
        lock.lock()
        value = newValue
        lock.unlock()
    }

    func get() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

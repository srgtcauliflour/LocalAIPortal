import Foundation
import ZIPFoundation

enum StarterInstaller {
    static let folderName = "studio-dreamshaper-v8"
    static let components = ["TextEncoder.mlmodelc", "Unet.mlmodelc",
                             "VAEDecoder.mlmodelc", "VAEEncoder.mlmodelc"]
    static let tokenizer = ["merges.txt", "vocab.json"]
    static let requiredSpace: Int64 = StarterModel.bytes + 2_700_000_000

    static func partial(in directory: URL) -> URL {
        directory.appendingPathComponent("dreamshaper-v8.zip.part")
    }

    static func run(in directory: URL, allowMobile: Bool,
                    report: @escaping @Sendable (String, Int64) -> Void) async throws {
        let fm = FileManager.default
        let zip = partial(in: directory)
        let stage = directory.appendingPathComponent(".starter-extract", isDirectory: true)
        let destination = directory.appendingPathComponent(folderName, isDirectory: true)
        if fm.fileExists(atPath: stage.path) { try fm.removeItem(at: stage) }
        if StarterModel.fileSize(zip) > StarterModel.bytes { try fm.removeItem(at: zip) }
        let downloaded = StarterModel.fileSize(zip)
        if let space = try directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage, space < requiredSpace - downloaded {
            let needed = ByteCountFormatter.string(fromByteCount: requiredSpace - downloaded, countStyle: .file)
            throw HFError.notRunnable("Free up space and retry. Setup needs \(needed) of free space to finish.")
        }

        report(allowMobile ? "Connecting" : "Connecting over Wi-Fi", downloaded)
        try await StarterTransfer.download(to: zip, allowMobile: allowMobile) { received in
            report("Downloading", received)
        }
        try Task.checkCancellation()
        report("Verifying download", StarterModel.bytes)
        guard try StarterModel.checksum(zip) == StarterModel.sha256 else {
            try fm.removeItem(at: zip)
            throw HFError.notRunnable("The model failed verification. Retry to get a fresh copy.")
        }

        report("Preparing model", StarterModel.bytes)
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stage) }
        let progress = Progress(totalUnitCount: 0)
        try await withTaskCancellationHandler {
            let archive = try Archive(url: zip, accessMode: .read)
            for entry in archive where entry.type == .file {
                try Task.checkCancellation()
                guard let relative = includedPath(entry.path) else { continue }
                let url = stage.appendingPathComponent(relative)
                let crc = try archive.extract(entry, to: url, bufferSize: 256 * 1024, progress: progress)
                guard crc == entry.checksum else {
                    throw HFError.notRunnable("An extracted model file was damaged. Retry setup.")
                }
            }
        } onCancel: { progress.cancel() }
        for file in components + tokenizer {
            let url = stage.appendingPathComponent(file)
            guard fm.fileExists(atPath: url.path) else {
                throw HFError.notRunnable("Missing \(file) in the starter model.")
            }
        }
        try Task.checkCancellation()
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.moveItem(at: stage, to: destination)
    }

    /// Keep only the ordinary diffusion pipeline, skipping the duplicate
    /// ControlNet U-Net, previews and Finder metadata from the distribution.
    static func includedPath(_ path: String) -> String? {
        let parts = path.split(separator: "/").map(String.init)
        guard let last = parts.last, !path.hasPrefix("/"), !parts.contains(".."),
              !parts.contains("__MACOSX"), !last.hasPrefix("._") else { return nil }
        if let start = parts.firstIndex(where: { components.contains($0) }) {
            return parts[start...].joined(separator: "/")
        }
        return tokenizer.contains(last) ? last : nil
    }
}

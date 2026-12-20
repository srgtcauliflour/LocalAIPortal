import CryptoKit
import Foundation

/// A single pinned asset. Launch needs neither a Hub search nor a user token.
/// The spelling of "cormel" is part of the publisher's repository name.
enum StarterModel {
    static let name = "DreamShaper v8"
    static let repo = "coreml-community/cormel-DreamShaper-v8_cn"
    static let revision = "f8b91839c9da0a88486e18cc6cb146bd4dd9126c"
    static let path = "split_einsum/DreamShaper-v8_split-einsum_cn.zip"
    static let bytes: Int64 = 3_578_375_753
    static let sha256 = "9fd52728c0e58dcc9ddaf2eb775411ddf450a99399784d3387a39413a5c0d18e"
    static let card = URL(string: "https://huggingface.co/\(repo)")!
    static let url = URL(string: "https://huggingface.co/\(repo)/resolve/\(revision)/\(path)")!
    static let plan = InstallPlan(repo: repo, kind: .image, variant: path,
        files: [HFFile(type: "file", path: path, size: bytes, lfs: nil)], packaging: .zip)

    static let stateKey = "studio.starter.status.v1"
    enum State: String {
        case fresh, pending, paused, finished
        func shouldStart(hasImage: Bool) -> Bool {
            !hasImage && (self == .fresh || self == .pending)
        }
    }

    static func request(offset: Int64, allowMobile: Bool) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.allowsCellularAccess = allowMobile
        request.allowsExpensiveNetworkAccess = allowMobile
        request.allowsConstrainedNetworkAccess = allowMobile
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if offset > 0 { request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
        return request
    }

    /// The CDN may ignore Range. Never append a full response to a partial ZIP.
    static func startOffset(status: Int, range: String?, requested: Int64) throws -> Int64 {
        if status == 200 { return 0 }
        guard status == 206 else { throw HFError.badResponse(status) }
        guard range == "bytes \(requested)-\(bytes - 1)/\(bytes)" else {
            throw HFError.notRunnable("The server returned an unexpected download range. Retry on Wi-Fi.")
        }
        return requested
    }

    static func fileSize(_ url: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
    }

    static func checksum(_ url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let chunk = try file.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Each transfer owns one serial URLSession delegate queue. Persist the
/// received prefix so suspending, quitting or pausing never needs resumeData.
final class StarterTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let file: FileHandle
    private let progress: @Sendable (Int64) -> Void
    private var continuation: CheckedContinuation<Void, Error>?
    private var failure: Error?
    private var offset: Int64
    private var reported: Int64 = -1

    private init(file: FileHandle, offset: Int64, progress: @escaping @Sendable (Int64) -> Void) {
        self.file = file
        self.offset = offset
        self.progress = progress
    }

    static func download(to url: URL, allowMobile: Bool,
                         progress: @escaping @Sendable (Int64) -> Void) async throws {
        try Task.checkCancellation()
        let manager = FileManager.default
        if !manager.fileExists(atPath: url.path) { try Data().write(to: url) }
        let offset = StarterModel.fileSize(url)
        if offset == StarterModel.bytes { return }
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        let delegate = StarterTransfer(file: file, offset: offset, progress: progress)
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = true
        config.timeoutIntervalForRequest = 90
        config.timeoutIntervalForResource = 86400
        config.allowsCellularAccess = allowMobile
        config.allowsExpensiveNetworkAccess = allowMobile
        config.allowsConstrainedNetworkAccess = allowMobile
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let request = StarterModel.request(offset: offset, allowMobile: allowMobile)
        let task = session.dataTask(with: request)
        // Make the continuation available before a cancellation can reach
        // URLSession, including the interval before resume().
        let gate = TransferGate()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                delegate.continuation = continuation
                if !gate.start(task) {
                    delegate.continuation = nil
                    continuation.resume(throwing: CancellationError())
                }
            }
        } onCancel: {
            gate.cancel()
        }
        try file.synchronize()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        do {
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            offset = try StarterModel.startOffset(status: http.statusCode,
                range: http.value(forHTTPHeaderField: "Content-Range"), requested: offset)
            try file.truncate(atOffset: UInt64(offset))
            try file.seek(toOffset: UInt64(offset))
            progress(offset)
            completionHandler(.allow)
        } catch {
            failure = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        do {
            guard offset + Int64(data.count) <= StarterModel.bytes else {
                throw HFError.notRunnable("Unexpected model size. Retry the download.")
            }
            try file.write(contentsOf: data)
            offset += Int64(data.count)
            if offset - reported >= 2 * 1024 * 1024 || offset == StarterModel.bytes {
                reported = offset
                progress(offset)
            }
        } catch {
            failure = error
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        defer { continuation = nil }
        if let error = failure ?? error { continuation?.resume(throwing: error) }
        else if offset != StarterModel.bytes { continuation?.resume(throwing: URLError(.networkConnectionLost)) }
        else { continuation?.resume() }
    }
}

private final class TransferGate: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var active: URLSessionTask?

    func start(_ task: URLSessionTask) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled else { return false }
        active = task
        task.resume()
        return true
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let task = active
        lock.unlock()
        task?.cancel()
    }
}

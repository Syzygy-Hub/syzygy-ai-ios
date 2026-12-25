import Foundation

/// The default transport: `URLSession`, streaming, with redirects blocked.
public final class URLSessionTransport: AITransport {
    private let session: URLSession

    public init(configuration: URLSessionConfiguration = .ephemeral) {
        session = URLSession(configuration: configuration)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    public func send(_ request: AITransportRequest) async throws -> AITransportResponse {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method
        urlRequest.httpBody = request.body
        urlRequest.timeoutInterval = Double(request.timeoutMs) / 1000
        for (name, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        let task = session.dataTask(with: urlRequest)
        let delegate = TaskDelegate(task: task)
        task.delegate = delegate
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                delegate.start(continuation)
            }
        } onCancel: {
            delegate.cancel()
        }
    }
}

/// Feeds one data task into a response. `URLSession` calls it on its serial delegate queue.
/// `lock` orders `start` against `cancel`; `head` is set before the task is resumed.
private final class TaskDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let task: URLSessionDataTask
    private let lock = NSLock()
    private var isStarted = false
    private var isCancelled = false
    private var head: CheckedContinuation<AITransportResponse, Error>?
    private let body: AsyncThrowingStream<Data, Error>
    private let chunks: AsyncThrowingStream<Data, Error>.Continuation

    init(task: URLSessionDataTask) {
        self.task = task
        (body, chunks) = AsyncThrowingStream.makeStream(of: Data.self)
        super.init()
    }

    func start(_ continuation: CheckedContinuation<AITransportResponse, Error>) {
        lock.lock()
        defer { lock.unlock() }
        // Cancelled before it began: nothing is sent.
        if isCancelled {
            continuation.resume(throwing: CancellationError())
            return
        }
        isStarted = true
        head = continuation
        chunks.onTermination = { [task] _ in task.cancel() }
        task.resume()
    }

    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        isCancelled = true
        if isStarted { task.cancel() }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        if let http = response as? HTTPURLResponse {
            var headers: [String: String] = [:]
            for (name, value) in http.allHeaderFields {
                headers["\(name)"] = "\(value)"
            }
            head?.resume(returning: AITransportResponse(status: http.statusCode, headers: headers, body: body))
        } else {
            head?.resume(throwing: URLError(.badServerResponse))
        }
        head = nil
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        chunks.yield(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        head?.resume(throwing: error ?? URLError(.badServerResponse))
        head = nil
        chunks.finish(throwing: error)
    }
}

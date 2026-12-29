import Foundation

// URLSession and friends live in FoundationNetworking on Linux, where the free CI runner builds
// this package. On Apple platforms the module does not exist and Foundation already has them.
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Bridges a streaming HTTP response into an `AsyncThrowingStream` of raw byte chunks, via
/// `URLSessionDataDelegate` rather than `URLSession.bytes(for:)`. Two reasons: `bytes(for:)`
/// returns lines through `AsyncLineSequence`, which silently drops blank lines (see
/// `MVLineSplitter`'s doc comment) — and swift-corelibs-foundation does not implement
/// `bytes(for:)` at all, so a transport built on it would need excluding from the Linux build
/// entirely. A delegate receives `Data` in whatever boundaries the network happens to hand it
/// over, and goes through the same `URLProtocol` machinery a stub can intercept for tests.
///
/// Line framing is `MVLineSplitter`'s job, kept separate so it stays a pure, dependency-free type.
final class MVHttpByteStream: NSObject, URLSessionDataDelegate, @unchecked Sendable {

    enum StreamError: Error, Equatable {
        case unexpectedStatus(Int)
        /// The app's own 403 for a request without a device session that counts. Told apart from the
        /// login proxy's, which is about the token, by its body.
        case deviceRequired
    }

    /// `.connected` is yielded once, the moment the response's status is validated — always
    /// before any `.chunk`, since `URLSession` never calls `didReceive data:` before `didReceive
    /// response:`. Delivering it through the same stream rather than a separate callback keeps
    /// the two strictly ordered without a second hop onto the consumer's actor.
    enum Event: Sendable, Equatable {
        case connected
        case chunk(Data)
    }

    // Delegate callbacks run on whatever thread `URLSession` schedules them on, outside Swift
    // concurrency's control.
    private let lock = NSLock()
    private var continuation: AsyncThrowingStream<Event, Error>.Continuation?
    private var task: URLSessionDataTask?
    /// A session created with a delegate is retained by the URL Loading System until explicitly
    /// invalidated — never calling `invalidateAndCancel()`/`finishTasksAndInvalidate()` leaks one
    /// session (and this delegate, and everything it holds) per connection attempt, which for a
    /// client that reconnects on a schedule adds up fast. Read and cleared together under `lock`
    /// in `cancel()`/`finish(throwing:)`, so whichever of the two runs first is the only one that
    /// actually invalidates.
    private var session: URLSession?
    /// What a 403 said so far; `nil` while the response is no 403.
    private var refusalBody: Data?

    override init() {}

    /// Starts the request and returns its events. `configuration` defaults to `.default`, but a
    /// caller injects one with `protocolClasses` set to a stub for tests.
    func start(request: URLRequest, configuration: URLSessionConfiguration = .default) -> AsyncThrowingStream<
        Event, Error
    > {
        #if DEBUG
            MVFixtureURLProtocol.installIfEnabled(in: configuration)
        #endif
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        self.session = session
        return AsyncThrowingStream { continuation in
            lock.lock()
            self.continuation = continuation
            lock.unlock()
            let task = session.dataTask(with: request)
            self.task = task
            task.resume()
        }
    }

    /// Cancels the in-flight request — `didCompleteWithError` still fires afterward, ending the
    /// stream the caller is iterating rather than leaving it awaiting an event that never comes.
    /// `invalidateAndCancel()` rather than a plain `task.cancel()`: it cancels the outstanding
    /// task *and* invalidates the session in one call, which a deliberate, caller-initiated
    /// cancel wants immediately rather than waiting for the task to wind down on its own.
    func cancel() {
        lock.lock()
        let session = self.session
        self.session = nil
        lock.unlock()
        session?.invalidateAndCancel()
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        if (response as? HTTPURLResponse)?.statusCode == 403 {
            lock.lock()
            refusalBody = Data()
            lock.unlock()
            completionHandler(.allow)
            return
        }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            finish(throwing: StreamError.unexpectedStatus(status))
            completionHandler(.cancel)
            return
        }
        lock.lock()
        let continuation = self.continuation
        lock.unlock()
        continuation?.yield(.connected)
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        let continuation = self.continuation
        refusalBody?.append(data)
        let refusedSize = refusalBody?.count
        lock.unlock()
        if let refusedSize {
            // The app's own refusal is a few bytes; a login page need not be read to its end.
            if refusedSize > 4096 { finish(throwing: StreamError.unexpectedStatus(403)) }
            return
        }
        continuation?.yield(.chunk(data))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let refusal = refusalBody
        lock.unlock()
        guard let refusal else {
            finish(throwing: error)
            return
        }
        let isOurs = MVError.from(statusCode: 403, body: refusal).isDeviceRequired
        finish(throwing: isOurs ? StreamError.deviceRequired : StreamError.unexpectedStatus(403))
    }

    /// Refuses every redirect, the same rule `MVRedirectGuard` applies to ordinary REST calls —
    /// a cookie-only SSO redirecting an unauthenticated stream request to its login page should
    /// surface as the 3xx status in `didReceive response:` above, not be followed silently.
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    /// `finishTasksAndInvalidate()` rather than `invalidateAndCancel()`: by the time this runs,
    /// the task is either already complete (`didCompleteWithError`) or about to be told to cancel
    /// by the caller right after this returns (the early-rejection path in `didReceive
    /// response:`) — either way there is nothing left to force-stop, only a session to release
    /// once it is done winding down.
    private func finish(throwing error: Error?) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        let session = self.session
        self.session = nil
        lock.unlock()
        session?.finishTasksAndInvalidate()
        if let error {
            continuation?.finish(throwing: error)
        } else {
            continuation?.finish()
        }
    }
}

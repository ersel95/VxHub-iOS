import Foundation

/// Answers requests to `*.vxhub.test` from memory. Each URL has its own list of answers; the last one repeats.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    enum Answer {
        case http(Int, String)
        case fail(URLError.Code)
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var answers: [String: [Answer]] = [:]
    nonisolated(unsafe) private static var counts: [String: Int] = [:]
    nonisolated(unsafe) private static var timeouts: [String: TimeInterval] = [:]
    nonisolated(unsafe) private static var catchAll: [Answer]?

    /// A URL of its own per call, so tests do not share answers or the SDK's "already downloaded" mark.
    static func url(_ answers: Answer...) -> String {
        let url = "https://stub.vxhub.test/\(UUID().uuidString)"
        lock.withLock { self.answers[url] = answers }
        return url
    }

    static func requests(to url: String) -> Int {
        lock.withLock { counts[url] ?? 0 }
    }

    static func timeout(of url: String) -> TimeInterval? {
        lock.withLock { timeouts[url] }
    }

    /// A session whose every request gets these answers, whatever the URL.
    static func session(_ answers: Answer...) -> URLSession {
        lock.withLock { catchAll = answers }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool {
        lock.withLock { catchAll != nil } || request.url?.host == "stub.vxhub.test"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let answer: Answer = Self.lock.withLock {
            let key = url.absoluteString
            Self.counts[key, default: 0] += 1
            Self.timeouts[key] = request.timeoutInterval
            if Self.answers[key] != nil {
                return Self.answers[key]!.count > 1 ? Self.answers[key]!.removeFirst() : Self.answers[key]![0]
            }
            return Self.catchAll!.count > 1 ? Self.catchAll!.removeFirst() : Self.catchAll![0]
        }
        switch answer {
        case .fail(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .http(let status, let body):
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}

    static func reset() {
        lock.withLock { catchAll = nil }
    }
}

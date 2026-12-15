import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A single ephemeral session. All responses are handled on its serial delegate
/// queue. The registry and cross-task cancellation are synchronized separately.
final class ListDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private final class Transfer: @unchecked Sendable {
        let kind: FilterKind
        var pending: CheckedContinuation<Data, Error>?
        var body = Data()
        var expected: Int64 = -1
        var accepted = false
        var redirects = 0
        var rejection: Error?
        private let lock = NSLock()
        private var task: URLSessionDataTask?
        private var cancelled = false
        init(_ kind: FilterKind) { self.kind = kind }
        func start(_ next: URLSessionDataTask) {
            lock.lock()
            task = next
            let stop = cancelled
            lock.unlock()
            if stop { next.cancel() } else { next.resume() }
        }
        func cancel() {
            lock.lock()
            cancelled = true
            let running = task
            lock.unlock()
            running?.cancel()
        }
        func finish(_ error: Error?) {
            lock.lock()
            task = nil
            let stopped = cancelled
            lock.unlock()
            let callback = pending
            pending = nil
            if stopped { callback?.resume(throwing: CancellationError()) }
            else if let problem = rejection ?? error { callback?.resume(throwing: problem) }
            else if !accepted || body.isEmpty || (expected >= 0 && body.count != expected) {
                callback?.resume(throwing: NagiError("ファイルを最後まで受信できませんでした。"))
            } else { callback?.resume(returning: body) }
        }
    }

    private static let shared = ListDownload()
    private static let transport = URLSession(configuration: config(), delegate: shared, delegateQueue: nil)
    private let lock = NSLock()
    private var transfers: [Int: Transfer] = [:]

    private func transfer(_ task: URLSessionTask, remove: Bool = false) -> Transfer? {
        lock.lock()
        defer { lock.unlock() }
        if remove { return transfers.removeValue(forKey: task.taskIdentifier) }
        return transfers[task.taskIdentifier]
    }

    static func config() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 12
        c.timeoutIntervalForResource = 18
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCredentialStorage = nil
        return c
    }

    static func expectedSize(_ response: URLResponse, for kind: FilterKind) throws -> Int64 {
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme?.lowercased() == "https",
              http.url?.host?.lowercased() == kind.url.host?.lowercased(),
              http.url?.port == kind.url.port,
              http.expectedContentLength <= ParsedSource.maxBytes, http.expectedContentLength != 0,
              http.value(forHTTPHeaderField: "Content-Range") == nil,
              ["text/plain","application/octet-stream"].contains(http.mimeType?.lowercased() ?? "") else {
            throw NagiError("配布元の応答、形式または容量を確認できません。")
        }
        let encoding = http.value(forHTTPHeaderField: "Content-Encoding")?.lowercased()
        return encoding == nil || encoding == "identity" ? http.expectedContentLength : -1
    }

    static func fetch(_ kind: FilterKind) async throws -> Data {
        let item = Transfer(kind)
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { callback in
                var request = URLRequest(url: kind.url)
                request.setValue("gzip, deflate, identity", forHTTPHeaderField: "Accept-Encoding")
                request.setValue("text/plain,application/octet-stream", forHTTPHeaderField: "Accept")
                item.pending = callback
                let next = transport.dataTask(with: request)
                shared.lock.lock()
                shared.transfers[next.taskIdentifier] = item
                shared.lock.unlock()
                item.start(next)
            }
        } onCancel: { item.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let item = transfer(task), item.rejection == nil else {
            completionHandler(nil)
            return
        }
        let nextURL = request.url
        guard item.redirects < 3,
              nextURL?.scheme?.lowercased() == "https",
              nextURL?.host?.lowercased() == item.kind.url.host?.lowercased(),
              nextURL?.port == item.kind.url.port else {
            item.rejection = NagiError("配布元の転送要求を拒否しました。")
            completionHandler(nil)
            return
        }
        item.redirects += 1
        var forwarded = request
        forwarded.setValue("gzip, deflate, identity", forHTTPHeaderField: "Accept-Encoding")
        forwarded.setValue("text/plain,application/octet-stream", forHTTPHeaderField: "Accept")
        completionHandler(forwarded)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let item = transfer(dataTask), item.rejection == nil, !item.accepted else {
            completionHandler(.cancel)
            return
        }
        #if os(Linux)
        // FoundationNetworking can expose a proxy CONNECT preamble with no
        // entity headers. No bytes are accepted until the final response.
        if let http = response as? HTTPURLResponse, http.statusCode == 200, http.mimeType == nil,
           http.expectedContentLength == -1, http.allHeaderFields.keys.allSatisfy({ ["date","server"].contains(String(describing: $0).lowercased()) }) {
            completionHandler(.allow)
            return
        }
        #endif
        do {
            item.expected = try Self.expectedSize(response, for: item.kind)
            item.accepted = true
            completionHandler(.allow)
        } catch {
            item.rejection = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let item = transfer(dataTask), item.rejection == nil else { return }
        guard item.accepted, item.body.count + data.count <= ParsedSource.maxBytes else {
            item.rejection = NagiError("配布形式または 5 MB の上限を確認してください。")
            dataTask.cancel()
            return
        }
        item.body.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        transfer(task, remove: true)?.finish(error)
    }
}

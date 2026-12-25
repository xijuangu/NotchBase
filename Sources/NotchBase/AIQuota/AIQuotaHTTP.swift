import Foundation

/// 每次请求独立会话。认证只用于用户指定的地址，收到跳转时直接结束。
final class AIQuotaHTTP: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func send(_ request: URLRequest, protocols: [AnyClass]? = nil) async throws -> (Int, Data) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = 12
        if let protocols { configuration.protocolClasses = protocols }
        let session = URLSession(configuration: configuration, delegate: AIQuotaHTTP(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (stream, response) = try await session.bytes(for: request)
        guard let response = response as? HTTPURLResponse else { throw AIQuotaIssue.network }
        guard (200...299).contains(response.statusCode) else { return (response.statusCode, Data()) }
        let maximum = 256 * 1024
        guard response.expectedContentLength <= maximum else { throw AIQuotaIssue.oversized }
        var data = Data()
        for try await byte in stream {
            guard data.count < maximum else { throw AIQuotaIssue.oversized }
            data.append(byte)
        }
        return (response.statusCode, data)
    }
}

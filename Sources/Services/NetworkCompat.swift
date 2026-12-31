import Foundation

extension URLSession {
    /// macOS 10.15 兼容的 async data 请求（系统的 async data(from:) 需要 macOS 12+）
    func dataCompat(from url: URL) async throws -> (Data, URLResponse) {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(Data, URLResponse), Error>) in
            let task = self.dataTask(with: url) { data, response, error in
                if let error = error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let data = data, let response = response else {
                    continuation.resume(throwing: NSError(
                        domain: "RenamePro.Network", code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "网络响应为空"]))
                    return
                }
                continuation.resume(returning: (data, response))
            }
            task.resume()
        }
    }
}

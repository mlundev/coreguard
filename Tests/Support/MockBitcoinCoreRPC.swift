import Foundation

enum MockBitcoinCoreRPC {
    static func make(
        directory: URL,
        network: BitcoinCoreNetwork = .mainnet,
        port: Int = 8332,
        body:
            @escaping @Sendable (BitcoinCoreRPC.Method) async throws -> (status: Int, result: Data)
    ) throws -> BitcoinCoreRPC {
        let cookie = network.cookieURL(in: directory)
        try FileManager.default.createDirectory(
            at: cookie.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "__cookie__:test-secret\n".write(to: cookie, atomically: true, encoding: .utf8)
        return BitcoinCoreRPC(cookieURL: cookie, port: port) { request in
            precondition(request.url?.host == "127.0.0.1" && request.url?.port == port)
            precondition(request.httpMethod == "POST")
            let token = Data("__cookie__:test-secret".utf8).base64EncodedString()
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Basic \(token)")
            guard let url = request.url, let payload = request.httpBody,
                let json = try JSONSerialization.jsonObject(with: payload) as? [String: Any],
                let id = json["method"] as? String, let method = BitcoinCoreRPC.Method(rawValue: id)
            else { preconditionFailure("Invalid RPC request") }
            precondition(json["id"] as? String == id)
            precondition((json["params"] as? [String])?.isEmpty == true)
            let (status, result) = try await body(method)
            guard
                let response = HTTPURLResponse(
                    url: url, statusCode: status, httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "application/json"])
            else { preconditionFailure() }
            return (result, response)
        }
    }

    static func reply(_ method: BitcoinCoreRPC.Method, result: String) -> (Int, Data) {
        (200, Data("{\"id\":\"\(method.rawValue)\",\"result\":\(result),\"error\":null}".utf8))
    }
}

import CFNetwork
import Foundation

struct BitcoinCoreRPC: Sendable {
    enum Method: String, Sendable {
        case blockchain = "getblockchaininfo"
        case network = "getnetworkinfo"
        case mempool = "getmempoolinfo"
        case peers = "getpeerinfo"
        case totals = "getnettotals"
    }

    enum Failure: Error, Sendable {
        case cookieUnreadable, authentication, unavailable, timedOut, warmingUp
        case invalidResponse, responseTooLarge

        var message: String {
            switch self {
            case .cookieUnreadable: "Cannot read the Bitcoin RPC cookie"
            case .authentication: "Bitcoin Core rejected the RPC cookie"
            case .unavailable: "RPC unavailable"
            case .timedOut: "RPC timed out"
            case .warmingUp: "Bitcoin Core is starting"
            case .invalidResponse: "Invalid Core response"
            case .responseTooLarge: "RPC response too large"
            }
        }
    }

    typealias Load = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    static let maximumResponseBytes = 32 * 1_024 * 1_024

    let cookieURL: URL
    let port: Int
    var load: Load = BitcoinCoreRPC.loadResponse

    func credentials() throws(Failure) -> String {
        guard let data = try? CookieFile.read(cookieURL, limit: 513), data.count <= 512,
            let text = String(data: data, encoding: .utf8)
        else { throw Failure.cookieUnreadable }

        let cookie = text.trimmingCharacters(in: .newlines)
        guard cookie.hasPrefix("__cookie__:"), cookie.count > "__cookie__:".count,
            cookie.utf8.allSatisfy({ (33...126).contains($0) })
        else { throw Failure.cookieUnreadable }
        return Data(cookie.utf8).base64EncodedString()
    }

    func call(_ method: Method, credentials: String) async -> Result<Data, Failure> {
        await call(method, credentials: credentials, host: "127.0.0.1", tryIPv6: true)
    }

    private func call(
        _ method: Method, credentials: String, host: String, tryIPv6: Bool
    ) async -> Result<Data, Failure> {
        guard !Task.isCancelled, (1...65535).contains(port),
            let url = URL(string: "http://\(host):\(port)/")
        else { return .failure(.unavailable) }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 5
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Basic \(credentials)", forHTTPHeaderField: "Authorization")
        // The legacy envelope also works with Bitcoin Core releases before JSON-RPC 2.0.
        request.httpBody = try? JSONEncoder().encode(
            Request(method: method.rawValue, id: method.rawValue))
        do {
            let (data, response) = try await load(request)
            guard !Task.isCancelled else { return .failure(.unavailable) }
            guard let response = response as? HTTPURLResponse else {
                return .failure(.invalidResponse)
            }
            if response.statusCode == 401 || response.statusCode == 403 {
                return .failure(.authentication)
            }
            guard data.count <= Self.maximumResponseBytes else {
                return .failure(.responseTooLarge)
            }
            guard let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                body["id"] as? String == method.rawValue
            else { return .failure(.invalidResponse) }
            if let error = body["error"] as? [String: Any] {
                return .failure(error["code"] as? Int == -28 ? .warmingUp : .unavailable)
            }
            guard response.statusCode == 200, body["error"] == nil || body["error"] is NSNull,
                let result = body["result"],
                method == .peers ? result is [[String: Any]] : result is [String: Any],
                let encoded = try? JSONSerialization.data(
                    withJSONObject: result)
            else { return .failure(.invalidResponse) }
            return .success(encoded)
        } catch let error as URLError where tryIPv6 && error.code == .cannotConnectToHost {
            return await call(method, credentials: credentials, host: "[::1]", tryIPv6: false)
        } catch let error as URLError where error.code == .timedOut {
            return .failure(.timedOut)
        } catch let failure as Failure {
            return .failure(failure)
        } catch {
            return .failure(.unavailable)
        }
    }

    private struct Request: Encodable {
        let method: String
        let id: String
        var params: [String] = []
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [
            kCFNetworkProxiesHTTPEnable as String: 0,
            kCFNetworkProxiesHTTPSEnable as String: 0,
            kCFNetworkProxiesSOCKSEnable as String: 0,
            kCFNetworkProxiesProxyAutoConfigEnable as String: 0,
            kCFNetworkProxiesProxyAutoDiscoveryEnable as String: 0,
        ]
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = 6
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }()

    private static let loadResponse: Load = { request in
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        if response.expectedContentLength > maximumResponseBytes {
            throw Failure.responseTooLarge
        }
        var data = Data()
        if response.expectedContentLength > 0 {
            data.reserveCapacity(min(Int(response.expectedContentLength), 256 * 1_024))
        }
        for try await byte in bytes {
            guard data.count < maximumResponseBytes else { throw Failure.responseTooLarge }
            data.append(byte)
        }
        return (data, response)
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }
}

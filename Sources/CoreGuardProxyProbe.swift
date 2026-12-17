import Darwin
import Foundation

enum CoreGuardProxyProbe {
    private static let timeoutMilliseconds: Int32 = 750

    /// Returns nil when the proxy is not a supported loopback endpoint.
    static func socks5NoAuthenticationAvailable(for proxy: String?) -> Bool? {
        guard let endpoint = LoopbackEndpoint(proxy) else { return nil }
        let deadline =
            DispatchTime.now().uptimeNanoseconds + UInt64(timeoutMilliseconds) * 1_000_000
        guard let descriptor = endpoint.connect(deadline: deadline) else { return false }
        defer { Darwin.close(descriptor) }

        guard sendAll([0x05, 0x01, 0x00], to: descriptor, deadline: deadline),
            let response = receiveExactly(2, from: descriptor, deadline: deadline)
        else { return false }
        return response == [0x05, 0x00]
    }

    private static func sendAll(_ bytes: [UInt8], to descriptor: Int32, deadline: UInt64) -> Bool {
        bytes.withUnsafeBytes { buffer in
            guard let baseAddress = buffer.baseAddress else { return false }
            var sent = 0
            while sent < buffer.count {
                guard
                    LoopbackEndpoint.waitForSocket(
                        descriptor, events: Int16(POLLOUT), deadline: deadline)
                else {
                    return false
                }
                let result = Darwin.send(
                    descriptor,
                    baseAddress.advanced(by: sent),
                    buffer.count - sent,
                    0
                )
                if result > 0 {
                    sent += result
                } else if result == 0 || (errno != EINTR && errno != EAGAIN) {
                    return false
                }
            }
            return true
        }
    }

    private static func receiveExactly(
        _ count: Int,
        from descriptor: Int32,
        deadline: UInt64
    ) -> [UInt8]? {
        var response = [UInt8](repeating: 0, count: count)
        let receivedAll = response.withUnsafeMutableBytes { buffer -> Bool in
            guard let baseAddress = buffer.baseAddress else { return false }
            var received = 0
            while received < buffer.count {
                guard
                    LoopbackEndpoint.waitForSocket(
                        descriptor, events: Int16(POLLIN), deadline: deadline)
                else {
                    return false
                }
                let result = Darwin.recv(
                    descriptor,
                    baseAddress.advanced(by: received),
                    buffer.count - received,
                    0
                )
                if result > 0 {
                    received += result
                } else if result == 0 || (errno != EINTR && errno != EAGAIN) {
                    return false
                }
            }
            return true
        }
        return receivedAll ? response : nil
    }
}

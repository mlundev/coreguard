import Darwin
import Foundation

enum CookieFile {
    // Validate the open descriptor, even if a daemon replaces the file during a refresh.
    static func read(_ url: URL, limit: Int) throws -> Data {
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let fd = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return Darwin.open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        }
        guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            throw CocoaError(.fileReadUnknown)
        }
        var data = Data()
        while data.count < limit, let part = try handle.read(upToCount: limit - data.count),
            !part.isEmpty
        {
            data.append(part)
        }
        return data
    }
}

struct LoopbackEndpoint: Sendable {
    let host: String
    let port: UInt16

    init?(_ value: String?) {
        guard let value, let split = value.lastIndex(of: ":") else { return nil }
        let digits = value[value.index(after: split)...]
        guard digits.utf8.allSatisfy({ (48...57).contains($0) }),
            let port = UInt16(digits), port > 0
        else { return nil }
        switch value[..<split] {
        case "127.0.0.1": host = "127.0.0.1"
        case "[::1]": host = "::1"
        default: return nil
        }
        self.port = port
    }

    var normalized: String { host == "::1" ? "[::1]:\(port)" : "\(host):\(port)" }

    init?(host: String, port: Int) {
        guard host == "127.0.0.1" || host == "::1", let port = UInt16(exactly: port),
            port > 0
        else { return nil }
        self.host = host
        self.port = port
    }

    // Ownership transfers to the caller only after a successful nonblocking connect.
    func connect(deadline: UInt64) -> Int32? {
        let descriptor: Int32
        let addressLength: socklen_t
        var address = sockaddr_storage()

        if host == "127.0.0.1" {
            var ipv4 = sockaddr_in()
            ipv4.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            ipv4.sin_family = sa_family_t(AF_INET)
            ipv4.sin_port = in_port_t(port).bigEndian
            guard inet_pton(AF_INET, host, &ipv4.sin_addr) == 1 else { return nil }
            _ = withUnsafePointer(to: &ipv4) { source in
                memcpy(&address, source, MemoryLayout<sockaddr_in>.size)
            }
            addressLength = socklen_t(MemoryLayout<sockaddr_in>.size)
            descriptor = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        } else if host == "::1" {
            var ipv6 = sockaddr_in6()
            ipv6.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            ipv6.sin6_family = sa_family_t(AF_INET6)
            ipv6.sin6_port = in_port_t(port).bigEndian
            guard inet_pton(AF_INET6, host, &ipv6.sin6_addr) == 1 else { return nil }
            _ = withUnsafePointer(to: &ipv6) { source in
                memcpy(&address, source, MemoryLayout<sockaddr_in6>.size)
            }
            addressLength = socklen_t(MemoryLayout<sockaddr_in6>.size)
            descriptor = Darwin.socket(AF_INET6, SOCK_STREAM, 0)
        } else {
            return nil
        }

        guard descriptor >= 0 else { return nil }
        var connectedSuccessfully = false
        defer { if !connectedSuccessfully { Darwin.close(descriptor) } }
        guard Darwin.fcntl(descriptor, F_SETFL, O_NONBLOCK) != -1 else { return nil }
        var noSignal: Int32 = 1
        guard Darwin.fcntl(descriptor, F_SETFD, FD_CLOEXEC) != -1,
            Darwin.setsockopt(
                descriptor,
                SOL_SOCKET,
                SO_NOSIGPIPE,
                &noSignal,
                socklen_t(MemoryLayout<Int32>.size)
            ) == 0
        else { return nil }

        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                Darwin.connect(descriptor, socketAddress, addressLength)
            }
        }
        if connected != 0 {
            guard errno == EINPROGRESS,
                Self.waitForSocket(descriptor, events: Int16(POLLOUT), deadline: deadline)
            else { return nil }
            var socketError: Int32 = 0
            var socketErrorLength = socklen_t(MemoryLayout<Int32>.size)
            guard
                Darwin.getsockopt(
                    descriptor,
                    SOL_SOCKET,
                    SO_ERROR,
                    &socketError,
                    &socketErrorLength
                ) == 0, socketError == 0
            else { return nil }
        }

        connectedSuccessfully = true
        return descriptor
    }

    static func waitForSocket(_ descriptor: Int32, events: Int16, deadline: UInt64) -> Bool {
        while !Task.isCancelled {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline else { return false }
            let milliseconds = Int32(clamping: (deadline - now + 999_999) / 1_000_000)
            var item = pollfd(fd: descriptor, events: events, revents: 0)
            let result = Darwin.poll(&item, 1, milliseconds)
            if result < 0 && errno == EINTR { continue }
            return result > 0 && item.revents & events != 0
                && DispatchTime.now().uptimeNanoseconds < deadline
        }
        return false
    }
}

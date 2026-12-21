import Darwin
import Foundation

enum TCPSocketError: Error, CustomStringConvertible {
    case system(String, Int32)

    var description: String {
        switch self {
        case let .system(call, code): "\(call) failed: \(String(cString: strerror(code)))"
        }
    }
}

/// Blocking loopback socket to an `adb forward` port.
/// Reads happen on one dedicated thread; writes go through a serial queue so the event tap never blocks.
final class TCPSocket: @unchecked Sendable {
    private let fd: Int32
    private let writeQueue = DispatchQueue(label: "app.crosspad.socket.write")
    private let lock = NSLock()
    /// New writes are refused once close starts; writes already queued still run.
    private var acceptingWrites = true
    private var closed = false
    /// Releases are tiny; if the peer stopped reading, waiting longer would freeze quit.
    private static let drainTimeout: DispatchTimeInterval = .milliseconds(300)

    init(localPort port: UInt16) throws {
        fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw TCPSocketError.system("socket", errno) }
        var one: Int32 = 1
        // Mouse reports are tiny and latency-sensitive: send each one immediately.
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard result == 0 else {
            let code = errno
            Darwin.close(fd)
            throw TCPSocketError.system("connect", code)
        }
    }

    /// Limits how long a read may block; `nil` blocks until data or end of stream.
    func setReadTimeout(_ seconds: Double?) {
        var timeout = timeval(tv_sec: Int(seconds ?? 0), tv_usec: Int32(((seconds ?? 0).truncatingRemainder(dividingBy: 1)) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    }

    /// Up to `maximum` bytes; nil on end of stream, timeout or error.
    func read(maximum: Int) -> [UInt8]? {
        var buffer = [UInt8](repeating: 0, count: maximum)
        let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, maximum) }
        guard count > 0 else { return nil }
        return Array(buffer.prefix(count))
    }

    func readExactly(_ count: Int) -> [UInt8]? {
        var result: [UInt8] = []
        while result.count < count {
            guard let chunk = read(maximum: count - result.count) else { return nil }
            result += chunk
        }
        return result
    }

    func send(_ bytes: [UInt8]) {
        lock.lock()
        guard acceptingWrites else {
            lock.unlock()
            return
        }
        writeQueue.async { [self] in
            writeNow(bytes)
        }
        lock.unlock()
    }

    /// Handshake writes wait until the bytes are on the socket, so a proof cannot be missed.
    func sendNow(_ bytes: [UInt8]) {
        lock.lock()
        guard acceptingWrites else {
            lock.unlock()
            return
        }
        lock.unlock()
        writeQueue.sync { [self] in
            writeNow(bytes)
        }
    }

    private func writeNow(_ bytes: [UInt8]) {
        lock.lock()
        let alreadyClosed = closed
        lock.unlock()
        guard !alreadyClosed else { return }
        var offset = 0
        while offset < bytes.count {
            let written = bytes.withUnsafeBytes { Darwin.write(fd, $0.baseAddress! + offset, bytes.count - offset) }
            // A failed write means the peer is gone; the reader thread reports it.
            guard written > 0 else { return }
            offset += written
        }
    }

    func close() {
        lock.lock()
        guard acceptingWrites else {
            lock.unlock()
            return
        }
        acceptingWrites = false
        lock.unlock()

        // Drain writes already queued (button, key and touchpad releases) before dropping the socket.
        let drained = DispatchSemaphore(value: 0)
        writeQueue.async { drained.signal() }
        if drained.wait(timeout: .now() + Self.drainTimeout) == .timedOut {
            // A blocked write ends when the socket is shut down; then the drain marker can run.
            shutdown(fd, SHUT_RDWR)
            drained.wait()
        } else {
            shutdown(fd, SHUT_RDWR)
        }
        lock.lock()
        closed = true
        lock.unlock()
        Darwin.close(fd)
    }
}

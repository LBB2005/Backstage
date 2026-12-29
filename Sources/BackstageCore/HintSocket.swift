import Darwin
import Dispatch

/// The one-way line from the stand-in `open` to the app. Nothing is ever sent back.
public enum HintSocket {
    /// Sends a hint without waiting. If Backstage is off or can't keep up, the hint is dropped.
    public static func send(_ hint: Hint, to path: String) {
        guard let message = hint.message, var address = address(for: path) else { return }
        let descriptor = socket(AF_UNIX, SOCK_DGRAM, 0)
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        _ = withSocketAddress(&address) { pointer, length in
            sendto(descriptor, message, message.count, MSG_DONTWAIT, pointer, length)
        }
    }

    /// Starts listening, calling `receive` on `queue` for each valid hint. Nil if the socket can't be made.
    /// Listening stops when the returned source is cancelled.
    public static func listen(
        at path: String, queue: DispatchQueue, receive: @escaping @Sendable (Hint) -> Void
    ) -> (any DispatchSourceRead)? {
        guard var address = address(for: path) else { return nil }
        let descriptor = socket(AF_UNIX, SOCK_DGRAM, 0)
        guard descriptor >= 0 else { return nil }
        unlink(path)
        let bound = withSocketAddress(&address) { bind(descriptor, $0, $1) }
        guard bound == 0, chmod(path, 0o600) == 0, fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0 else {
            close(descriptor)
            return nil
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler {
            // One byte more than allowed, so an oversized message is noticed and dropped.
            var buffer = [UInt8](repeating: 0, count: Hint.maximumSize + 1)
            let count = recv(descriptor, &buffer, buffer.count, 0)
            guard count > 0, let hint = Hint(message: Array(buffer.prefix(count))) else { return }
            receive(hint)
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        return source
    }

    private static func address(for path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        // Room for the ending zero.
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return address
    }

    private static func withSocketAddress<Result>(
        _ address: inout sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Result
    ) -> Result {
        withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }
}

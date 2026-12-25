import Darwin
import Foundation

/// A tiny HTTP server on 127.0.0.1 for exercising the default transport.
final class LocalServer: @unchecked Sendable {
    struct Request: Sendable {
        let head: String
        let body: String
    }

    struct Response: Sendable {
        var status = 200
        var headers: [String: String] = [:]
        /// Sent one at a time with a short pause between them.
        var chunks: [Data] = []
        /// Keeps the response open until the client goes away.
        var hang = false

        static func json(_ body: String) -> Response {
            Response(headers: ["Content-Type": "application/json"], chunks: [Data(body.utf8)])
        }

        static func events(_ chunks: [Data], hang: Bool = false) -> Response {
            Response(headers: ["Content-Type": "text/event-stream"], chunks: chunks, hang: hang)
        }
    }

    let requests = Box<[Request]>([])
    /// Set when the client closes a hanging response.
    let clientClosed = Box(false)
    private let listener: Int32
    private let port: UInt16
    private let handler: @Sendable (Request) -> Response

    var baseURL: String { "http://127.0.0.1:\(port)/v1" }

    init(handler: @escaping @Sendable (Request) -> Response) throws {
        self.handler = handler
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        listener = descriptor
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { generic in
                bind(descriptor, generic, length) == 0
                    && listen(descriptor, 8) == 0
                    && getsockname(descriptor, generic, &length) == 0
            }
        }
        guard bound else { throw URLError(.cannotConnectToHost) }
        port = UInt16(bigEndian: address.sin_port)
        Thread.detachNewThread { [self] in acceptLoop() }
    }

    func stop() {
        shutdown(listener, SHUT_RDWR)
        close(listener)
    }

    private func acceptLoop() {
        while true {
            let client = accept(listener, nil, nil)
            if client < 0 { return }
            var on: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            Thread.detachNewThread { [self] in serve(client) }
        }
    }

    private func serve(_ client: Int32) {
        defer { close(client) }
        guard let request = read(client) else { return }
        requests.update { $0.append(request) }
        let response = handler(request)
        var head = "HTTP/1.1 \(response.status) Test\r\nConnection: close\r\nTransfer-Encoding: chunked\r\n"
        for (name, value) in response.headers { head += "\(name): \(value)\r\n" }
        write(client, Data((head + "\r\n").utf8))
        for chunk in response.chunks {
            write(client, Data("\(String(chunk.count, radix: 16))\r\n".utf8) + chunk + Data("\r\n".utf8))
            usleep(5_000)
        }
        if response.hang {
            // Returns once the client closes; the timeout stops a failed test from blocking.
            var limit = timeval(tv_sec: 10, tv_usec: 0)
            setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
            var byte: UInt8 = 0
            if recv(client, &byte, 1, 0) == 0 { clientClosed.update { $0 = true } }
        } else {
            write(client, Data("0\r\n\r\n".utf8))
        }
    }

    private func read(_ client: Int32) -> Request? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            if let split = data.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(bytes: data[..<split.lowerBound], encoding: .utf8) ?? ""
                let expected = head.lowercased().components(separatedBy: "\r\n")
                    .first { $0.hasPrefix("content-length:") }
                    .flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) } ?? 0
                let body = data[split.upperBound...]
                if body.count >= expected {
                    return Request(head: head, body: String(bytes: body, encoding: .utf8) ?? "")
                }
            }
            let received = recv(client, &buffer, buffer.count, 0)
            if received <= 0 { return nil }
            data.append(contentsOf: buffer[..<received])
        }
    }

    private func write(_ client: Int32, _ data: Data) {
        data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let sent = send(client, bytes.baseAddress?.advanced(by: offset), bytes.count - offset, 0)
                if sent <= 0 { return }
                offset += sent
            }
        }
    }
}

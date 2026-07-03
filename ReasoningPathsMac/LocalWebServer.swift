import Foundation

final class LocalWebServer {
    private let rootDirectory: URL
    private let queue = DispatchQueue(label: "com.logicgood.reasoningpaths.webserver", qos: .userInitiated)
    private var socketFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?

    private(set) var port: UInt16 = 0

    var baseURL: URL? {
        guard port > 0 else { return nil }
        return URL(string: "http://127.0.0.1:\(port)/")
    }

    init(rootDirectory: URL) {
        self.rootDirectory = rootDirectory
    }

    func start() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }

        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout.size(ofValue: reuse)))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")

        let bindResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            close(fd)
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }

        guard listen(fd, 128) == 0 else {
            close(fd)
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }

        var bound = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &bound) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &boundLen)
            }
        }
        guard nameResult == 0 else {
            close(fd)
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }

        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        socketFD = fd
        port = UInt16(bigEndian: bound.sin_port)

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            self?.acceptConnections()
        }
        source.setCancelHandler { [weak self] in
            if let fd = self?.socketFD, fd >= 0 {
                close(fd)
                self?.socketFD = -1
            }
        }
        source.resume()
        acceptSource = source
    }

    func stop() {
        acceptSource?.cancel()
        acceptSource = nil
        port = 0
    }

    func isResponding() -> Bool {
        guard let url = baseURL?.appendingPathComponent("index.html") else { return false }
        var ok = false
        let semaphore = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: url) { data, response, _ in
            if let http = response as? HTTPURLResponse,
               http.statusCode == 200,
               let data,
               !data.isEmpty {
                ok = true
            }
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + 2)
        return ok
    }

    private func acceptConnections() {
        while true {
            var clientAddr = sockaddr()
            var clientLen = socklen_t(MemoryLayout<sockaddr>.size)
            let clientFD = accept(socketFD, &clientAddr, &clientLen)
            if clientFD < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK { return }
                return
            }

            setBlocking(clientFD)
            queue.async { [weak self] in
                self?.handleClient(fd: clientFD)
            }
        }
    }

    private func setBlocking(_ fd: Int32) {
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags & ~O_NONBLOCK)
    }

    private func handleClient(fd: Int32) {
        defer {
            shutdown(fd, SHUT_WR)
            close(fd)
        }

        guard let request = readRequest(fd: fd) else { return }
        let response = response(for: request)
        _ = writeAll(fd: fd, data: response)
    }

    private func readRequest(fd: Int32) -> String? {
        var requestData = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)

        while requestData.count < 65_536 {
            let bytesRead = read(fd, &buffer, buffer.count)
            if bytesRead == 0 { break }
            if bytesRead < 0 { return nil }
            requestData.append(contentsOf: buffer[0..<bytesRead])
            if let text = String(data: requestData, encoding: .utf8), text.contains("\r\n\r\n") {
                return text
            }
        }
        return nil
    }

    private func writeAll(fd: Int32, data: Data) -> Bool {
        var offset = 0
        while offset < data.count {
            let wrote: Int = data.withUnsafeBytes { rawBuffer in
                guard let base = rawBuffer.baseAddress?.advanced(by: offset) else { return -1 }
                return write(fd, base, data.count - offset)
            }
            if wrote <= 0 { return false }
            offset += wrote
        }
        return true
    }

    private func response(for request: String) -> Data {
        let requestLine = request.split(separator: "\r\n", omittingEmptySubsequences: false).first ?? ""
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            return httpResponse(status: 400, body: "Bad Request", contentType: "text/plain")
        }

        let method = String(parts[0])
        var path = String(parts[1]).components(separatedBy: "?").first ?? "/"
        if path == "/" {
            path = "/index.html"
        }

        let relativePath = path.hasPrefix("/") ? String(path.dropFirst()) : path
        let fileURL = rootDirectory.appendingPathComponent(relativePath).standardizedFileURL
        let rootPath = rootDirectory.standardizedFileURL.path

        guard fileURL.path.hasPrefix(rootPath),
              FileManager.default.fileExists(atPath: fileURL.path) else {
            return httpResponse(status: 404, body: "Not Found: \(path)", contentType: "text/plain")
        }

        if method == "HEAD" {
            let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.intValue ?? 0
            return httpResponse(status: 200, bodyData: Data(), contentType: mimeType(for: fileURL.pathExtension), contentLength: size)
        }

        guard let body = try? Data(contentsOf: fileURL) else {
            return httpResponse(status: 500, body: "Read error", contentType: "text/plain")
        }

        return httpResponse(
            status: 200,
            bodyData: body,
            contentType: mimeType(for: fileURL.pathExtension)
        )
    }

    private func httpResponse(status: Int, body: String, contentType: String) -> Data {
        httpResponse(status: status, bodyData: Data(body.utf8), contentType: contentType)
    }

    private func httpResponse(status: Int, bodyData: Data, contentType: String, contentLength: Int? = nil) -> Data {
        let statusText: String
        switch status {
        case 200: statusText = "OK"
        case 400: statusText = "Bad Request"
        case 404: statusText = "Not Found"
        case 500: statusText = "Internal Server Error"
        default: statusText = "Error"
        }

        let length = contentLength ?? bodyData.count
        var header = Data()
        header.append(Data("HTTP/1.1 \(status) \(statusText)\r\n".utf8))
        header.append(Data("Content-Type: \(contentType)\r\n".utf8))
        header.append(Data("Content-Length: \(length)\r\n".utf8))
        header.append(Data("Connection: close\r\n\r\n".utf8))
        header.append(bodyData)
        return header
    }

    private func mimeType(for ext: String) -> String {
        switch ext.lowercased() {
        case "html", "htm": return "text/html; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "png": return "image/png"
        case "svg": return "image/svg+xml"
        case "woff2": return "font/woff2"
        default: return "application/octet-stream"
        }
    }
}
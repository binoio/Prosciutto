import AppKit
import Darwin
import Foundation
import ProsciuttoCore

/// Ephemeral localhost (`127.0.0.1:0`) HTTP loopback listener for Google's Desktop PKCE OAuth2 flow.
/// Uses POSIX loopback sockets directly so it binds strictly to 127.0.0.1 without NWListener port-0 quirks.
final class LoopbackOAuthServer: @unchecked Sendable {
    struct CallbackResult: Sendable, Equatable {
        let code: String
        let state: String
    }

    enum LoopbackError: Error, LocalizedError, Equatable {
        case failedToStart(String)
        case stateMismatch
        case oauthError(String)
        case cancelled

        var errorDescription: String? {
            switch self {
            case .failedToStart(let msg): return "Could not start local OAuth listener: \(msg)"
            case .stateMismatch: return "OAuth state mismatch. Please try signing in again."
            case .oauthError(let msg): return "Google sign-in failed: \(msg)"
            case .cancelled: return "Sign-in was cancelled."
            }
        }
    }

    private let lock = NSLock()
    private var serverFD: Int32 = -1
    private var isCancelled = false

    func authorize(
        configuration: OAuthConfiguration,
        oauthClient: GoogleOAuthClient,
        loginHint: String? = nil
    ) async throws -> (token: OAuthToken, userInfo: GoogleUserInfo) {
        let state = PKCE.randomState()
        let pkce = PKCE.generate()

        let port = try bindLoopbackSocket()
        let redirectURI = "http://127.0.0.1:\(port)/callback"
        let authURL = try oauthClient.authorizationURL(
            configuration: configuration,
            redirectURI: redirectURI,
            state: state,
            pkce: pkce,
            loginHint: loginHint
        )

        DispatchQueue.main.async {
            NSWorkspace.shared.open(authURL)
        }

        let callback = try await waitForCallback(port: port)
        guard callback.state == state else {
            throw LoopbackError.stateMismatch
        }

        let token = try await oauthClient.exchangeCode(
            code: callback.code,
            redirectURI: redirectURI,
            configuration: configuration,
            codeVerifier: pkce.verifier
        )
        let userInfo = try await oauthClient.fetchUserInfo(accessToken: token.accessToken)
        return (token, userInfo)
    }

    /// Binds a TCP listening socket to `127.0.0.1:0` and returns the kernel-assigned ephemeral port.
    func bindLoopbackSocket() throws -> UInt16 {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw LoopbackError.failedToStart(String(cString: strerror(errno)))
        }

        var yes: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: UInt32(INADDR_LOOPBACK).bigEndian)

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            let err = String(cString: strerror(errno))
            Darwin.close(fd)
            throw LoopbackError.failedToStart("bind failed: \(err)")
        }

        guard Darwin.listen(fd, 8) == 0 else {
            let err = String(cString: strerror(errno))
            Darwin.close(fd)
            throw LoopbackError.failedToStart("listen failed: \(err)")
        }

        var boundAddr = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.getsockname(fd, sockPtr, &len)
            }
        }
        guard nameResult == 0 else {
            let err = String(cString: strerror(errno))
            Darwin.close(fd)
            throw LoopbackError.failedToStart("getsockname failed: \(err)")
        }

        lock.lock()
        self.serverFD = fd
        self.isCancelled = false
        lock.unlock()

        return UInt16(bigEndian: boundAddr.sin_port)
    }

    /// Waits for the `/callback` GET request on the bound loopback socket.
    func waitForCallback(port: UInt16) async throws -> CallbackResult {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                defer { self.closeServerSocket() }

                while true {
                    let fd = self.currentServerFD()
                    if fd < 0 || self.checkCancelled() {
                        continuation.resume(throwing: LoopbackError.cancelled)
                        return
                    }

                    var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                    let pollResult = Darwin.poll(&pfd, 1, 200)
                    if pollResult == 0 {
                        continue
                    }
                    if pollResult < 0 {
                        if errno == EINTR { continue }
                        continuation.resume(throwing: LoopbackError.cancelled)
                        return
                    }

                    let clientFD = Darwin.accept(fd, nil, nil)
                    if clientFD < 0 {
                        if self.checkCancelled() {
                            continuation.resume(throwing: LoopbackError.cancelled)
                            return
                        }
                        continue
                    }

                    var buffer = [UInt8](repeating: 0, count: 16384)
                    let bytesRead = Darwin.recv(clientFD, &buffer, buffer.count, 0)
                    guard bytesRead > 0,
                          let requestText = String(bytes: buffer[0..<bytesRead], encoding: .utf8),
                          let firstLine = requestText.split(separator: "\r\n").first else {
                        Darwin.close(clientFD)
                        continue
                    }

                    let parts = firstLine.split(separator: " ")
                    guard parts.count >= 2,
                          let url = URL(string: "http://127.0.0.1:\(port)\(parts[1])"),
                          let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
                        Darwin.close(clientFD)
                        continue
                    }

                    guard components.path == "/callback" else {
                        self.sendHTML(fd: clientFD, status: "404 Not Found", title: "Not Found", message: "")
                        Darwin.close(clientFD)
                        continue
                    }

                    let query = Dictionary(
                        uniqueKeysWithValues: (components.queryItems ?? []).compactMap { item -> (String, String)? in
                            guard let val = item.value else { return nil }
                            return (item.name, val)
                        }
                    )

                    if let error = query["error"] {
                        self.sendHTML(
                            fd: clientFD,
                            status: "400 Bad Request",
                            title: "Sign-in Failed",
                            message: "Google returned an error: \(error). You can close this window."
                        )
                        Darwin.close(clientFD)
                        continuation.resume(throwing: LoopbackError.oauthError(error))
                        return
                    }

                    guard let code = query["code"], let returnedState = query["state"] else {
                        self.sendHTML(
                            fd: clientFD,
                            status: "400 Bad Request",
                            title: "Missing Code",
                            message: "No authorization code was received. You can close this window."
                        )
                        Darwin.close(clientFD)
                        continuation.resume(throwing: LoopbackError.oauthError("Missing authorization code"))
                        return
                    }

                    self.sendHTML(
                        fd: clientFD,
                        status: "200 OK",
                        title: "Signed in to Prosciutto",
                        message: "Authentication succeeded. You can close this browser tab and return to Prosciutto."
                    )
                    Darwin.close(clientFD)
                    continuation.resume(returning: CallbackResult(code: code, state: returnedState))
                    return
                }
            }
        }
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        let fd = serverFD
        serverFD = -1
        lock.unlock()
        if fd >= 0 {
            Darwin.close(fd)
        }
    }

    private func currentServerFD() -> Int32 {
        lock.lock()
        defer { lock.unlock() }
        return serverFD
    }

    private func checkCancelled() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isCancelled
    }

    private func closeServerSocket() {
        lock.lock()
        let fd = serverFD
        serverFD = -1
        lock.unlock()
        if fd >= 0 {
            Darwin.close(fd)
        }
    }

    private func sendHTML(fd: Int32, status: String, title: String, message: String) {
        let html = """
        <!doctype html>
        <html>
        <head>
          <meta charset="utf-8">
          <title>\(title)</title>
          <style>
            body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; display: flex; align-items: center; justify-content: center; min-height: 100vh; margin: 0; background: #f5f5f7; color: #1d1d1f; }
            .card { background: #fff; padding: 32px 40px; border-radius: 16px; box-shadow: 0 8px 30px rgba(0,0,0,0.08); text-align: center; max-width: 420px; }
            h1 { margin: 0 0 12px; font-size: 22px; color: #d93025; }
            p { margin: 0; color: #6e6e73; line-height: 1.5; }
          </style>
        </head>
        <body><div class="card"><h1>\(title)</h1><p>\(message)</p></div></body>
        </html>
        """
        let bodyData = Data(html.utf8)
        let header = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(bodyData)
        response.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var remaining = rawBuf.count
            var offset = 0
            while remaining > 0 {
                let written = Darwin.send(fd, base.advanced(by: offset), remaining, 0)
                if written <= 0 { break }
                offset += written
                remaining -= written
            }
        }
    }
}

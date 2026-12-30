import AppKit
import Foundation
import Network
import ProsciuttoCore

/// Ephemeral localhost HTTP loopback listener for Google's recommended Desktop PKCE OAuth2 flow.
final class LoopbackOAuthServer: @unchecked Sendable {
    struct CallbackResult: Sendable {
        let code: String
        let state: String
    }

    enum LoopbackError: Error, LocalizedError {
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

    private final class OnceFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var fired = false

        func tryFire() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if fired { return false }
            fired = true
            return true
        }
    }

    private let queue = DispatchQueue(label: "io.bino.prosciutto.oauth.loopback")
    private var listener: NWListener?

    func authorize(
        configuration: OAuthConfiguration,
        oauthClient: GoogleOAuthClient
    ) async throws -> (token: OAuthToken, userInfo: GoogleUserInfo) {
        let state = PKCE.randomState()
        let pkce = PKCE.generate()

        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: params)
        self.listener = listener

        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            let portOnce = OnceFlag()
            listener.stateUpdateHandler = { newState in
                switch newState {
                case .ready:
                    if let assignedPort = listener.port?.rawValue, portOnce.tryFire() {
                        continuation.resume(returning: assignedPort)
                    }
                case .failed(let error):
                    if portOnce.tryFire() {
                        continuation.resume(throwing: LoopbackError.failedToStart(error.localizedDescription))
                    }
                case .cancelled:
                    if portOnce.tryFire() {
                        continuation.resume(throwing: LoopbackError.cancelled)
                    }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }

        let redirectURI = "http://127.0.0.1:\(port)/callback"
        let authURL = try oauthClient.authorizationURL(
            configuration: configuration,
            redirectURI: redirectURI,
            state: state,
            pkce: pkce
        )

        let callback: CallbackResult = try await withCheckedThrowingContinuation { continuation in
            let callbackOnce = OnceFlag()
            listener.newConnectionHandler = { connection in
                connection.start(queue: self.queue)
                connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, _, _ in
                    guard let data, let requestText = String(data: data, encoding: .utf8) else {
                        connection.cancel()
                        return
                    }
                    guard let firstLine = requestText.split(separator: "\r\n").first else {
                        connection.cancel()
                        return
                    }
                    let parts = firstLine.split(separator: " ")
                    guard parts.count >= 2,
                          let url = URL(string: "http://127.0.0.1:\(port)\(parts[1])"),
                          let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
                        connection.cancel()
                        return
                    }

                    // Ignore favicon or unrelated requests
                    guard components.path == "/callback" else {
                        self.sendHTML(connection: connection, status: "404 Not Found", title: "Not Found", message: "")
                        return
                    }

                    guard callbackOnce.tryFire() else {
                        connection.cancel()
                        return
                    }

                    let query = Dictionary(
                        uniqueKeysWithValues: (components.queryItems ?? []).compactMap { item -> (String, String)? in
                            guard let val = item.value else { return nil }
                            return (item.name, val)
                        }
                    )

                    if let error = query["error"] {
                        self.sendHTML(
                            connection: connection,
                            status: "400 Bad Request",
                            title: "Sign-in Failed",
                            message: "Google returned an error: \(error). You can close this window."
                        )
                        listener.cancel()
                        continuation.resume(throwing: LoopbackError.oauthError(error))
                        return
                    }

                    guard let code = query["code"], let returnedState = query["state"] else {
                        self.sendHTML(
                            connection: connection,
                            status: "400 Bad Request",
                            title: "Missing Code",
                            message: "No authorization code was received. You can close this window."
                        )
                        listener.cancel()
                        continuation.resume(throwing: LoopbackError.oauthError("Missing authorization code"))
                        return
                    }

                    self.sendHTML(
                        connection: connection,
                        status: "200 OK",
                        title: "Signed in to Prosciutto",
                        message: "Authentication succeeded. You can close this browser tab and return to Prosciutto."
                    )
                    listener.cancel()
                    continuation.resume(returning: CallbackResult(code: code, state: returnedState))
                }
            }

            DispatchQueue.main.async {
                NSWorkspace.shared.open(authURL)
            }
        }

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

    func cancel() {
        listener?.cancel()
        listener = nil
    }

    private func sendHTML(connection: NWConnection, status: String, title: String, message: String) {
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
        connection.send(content: response, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}

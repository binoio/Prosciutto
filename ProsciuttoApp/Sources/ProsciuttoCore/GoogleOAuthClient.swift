import Foundation

public struct GoogleUserInfo: Codable, Sendable, Equatable {
    public var email: String
    public var name: String?
    public var picture: String?

    public init(email: String, name: String? = nil, picture: String? = nil) {
        self.email = email
        self.name = name
        self.picture = picture
    }
}

public struct GoogleOAuthClient: Sendable {
    private let transport: HTTPTransport

    public init(transport: HTTPTransport = URLSessionHTTPTransport()) {
        self.transport = transport
    }

    /// Constructs the Google OAuth2 authorization URL for either Desktop (PKCE) or Web mode.
    public func authorizationURL(
        configuration: OAuthConfiguration,
        redirectURI: String,
        state: String,
        pkce: PKCE.Pair?,
        loginHint: String? = nil
    ) throws -> URL {
        guard configuration.isConfigured else {
            throw ProsciuttoError.notConfigured("Configure your Google Client ID in Settings before adding an account.")
        }
        guard var components = URLComponents(string: OAuthConfiguration.authEndpoint) else {
            throw ProsciuttoError.invalidURL(OAuthConfiguration.authEndpoint)
        }

        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "client_id", value: configuration.clientID.trimmingCharacters(in: .whitespacesAndNewlines)),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: configuration.requestedScopes.joined(separator: " ")),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
            URLQueryItem(name: "include_granted_scopes", value: "true"),
            URLQueryItem(name: "state", value: state)
        ]

        if let loginHint, !loginHint.isEmpty {
            queryItems.append(URLQueryItem(name: "login_hint", value: loginHint))
        }

        if let pkce {
            queryItems.append(URLQueryItem(name: "code_challenge", value: pkce.challenge))
            queryItems.append(URLQueryItem(name: "code_challenge_method", value: "S256"))
        }

        components.queryItems = queryItems
        guard let url = components.url else {
            throw ProsciuttoError.invalidURL("Failed to construct OAuth authorization URL")
        }
        return url
    }

    /// Exchanges an OAuth2 authorization code for an access + refresh token pair.
    public func exchangeCode(
        code: String,
        redirectURI: String,
        configuration: OAuthConfiguration,
        codeVerifier: String?
    ) async throws -> OAuthToken {
        guard let url = URL(string: OAuthConfiguration.tokenEndpoint) else {
            throw ProsciuttoError.invalidURL(OAuthConfiguration.tokenEndpoint)
        }

        var form: [(String, String)] = [
            ("code", code),
            ("client_id", configuration.clientID.trimmingCharacters(in: .whitespacesAndNewlines)),
            ("redirect_uri", redirectURI),
            ("grant_type", "authorization_code")
        ]

        let trimmedSecret = configuration.clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSecret.isEmpty {
            form.append(("client_secret", trimmedSecret))
        }
        if let codeVerifier, !codeVerifier.isEmpty {
            form.append(("code_verifier", codeVerifier))
        }

        let response = try await transport.send(
            HTTPRequest(
                method: "POST",
                url: url,
                headers: ["Content-Type": "application/x-www-form-urlencoded"],
                body: formURLEncoded(form)
            )
        )

        guard (200...299).contains(response.statusCode) else {
            let bodyText = String(data: response.body, encoding: .utf8) ?? "Unknown error"
            throw ProsciuttoError.apiError(statusCode: response.statusCode, message: bodyText)
        }

        let decoded = try JSONDecoder().decode(TokenEndpointResponse.self, from: response.body)
        return OAuthToken(
            accessToken: decoded.accessToken,
            refreshToken: decoded.refreshToken,
            expiresAt: Date().addingTimeInterval(TimeInterval(decoded.expiresIn ?? 3600)),
            tokenType: decoded.tokenType ?? "Bearer",
            scope: decoded.scope
        )
    }

    /// Uses a stored refresh token to obtain a fresh access token.
    public func refreshToken(
        _ currentToken: OAuthToken,
        configuration: OAuthConfiguration
    ) async throws -> OAuthToken {
        guard let refresh = currentToken.refreshToken, !refresh.isEmpty else {
            throw ProsciuttoError.tokenRefreshFailed("No refresh token available. Please sign in again.")
        }
        guard let url = URL(string: OAuthConfiguration.tokenEndpoint) else {
            throw ProsciuttoError.invalidURL(OAuthConfiguration.tokenEndpoint)
        }

        var form: [(String, String)] = [
            ("client_id", configuration.clientID.trimmingCharacters(in: .whitespacesAndNewlines)),
            ("refresh_token", refresh),
            ("grant_type", "refresh_token")
        ]
        let trimmedSecret = configuration.clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSecret.isEmpty {
            form.append(("client_secret", trimmedSecret))
        }

        let response = try await transport.send(
            HTTPRequest(
                method: "POST",
                url: url,
                headers: ["Content-Type": "application/x-www-form-urlencoded"],
                body: formURLEncoded(form)
            )
        )

        guard (200...299).contains(response.statusCode) else {
            let bodyText = String(data: response.body, encoding: .utf8) ?? "Unknown error"
            throw ProsciuttoError.tokenRefreshFailed(bodyText)
        }

        let decoded = try JSONDecoder().decode(TokenEndpointResponse.self, from: response.body)
        return OAuthToken(
            accessToken: decoded.accessToken,
            refreshToken: decoded.refreshToken ?? currentToken.refreshToken,
            expiresAt: Date().addingTimeInterval(TimeInterval(decoded.expiresIn ?? 3600)),
            tokenType: decoded.tokenType ?? currentToken.tokenType,
            scope: decoded.scope ?? currentToken.scope
        )
    }

    /// Fetches the authenticated user's email and display name.
    public func fetchUserInfo(accessToken: String) async throws -> GoogleUserInfo {
        guard let url = URL(string: OAuthConfiguration.userInfoEndpoint) else {
            throw ProsciuttoError.invalidURL(OAuthConfiguration.userInfoEndpoint)
        }
        let response = try await transport.send(
            HTTPRequest(
                method: "GET",
                url: url,
                headers: ["Authorization": "Bearer \(accessToken)"]
            )
        )
        guard (200...299).contains(response.statusCode) else {
            let bodyText = String(data: response.body, encoding: .utf8) ?? "Unknown error"
            throw ProsciuttoError.apiError(statusCode: response.statusCode, message: bodyText)
        }
        return try JSONDecoder().decode(GoogleUserInfo.self, from: response.body)
    }

    private func formURLEncoded(_ pairs: [(String, String)]) -> Data {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=/?:")
        let encoded = pairs.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(k)=\(v)"
        }.joined(separator: "&")
        return Data(encoded.utf8)
    }
}

private struct TokenEndpointResponse: Codable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: Int?
    let tokenType: String?
    let scope: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case tokenType = "token_type"
        case scope
    }
}

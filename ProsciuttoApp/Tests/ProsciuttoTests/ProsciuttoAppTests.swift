import Foundation
import XCTest
@testable import Prosciutto
@testable import ProsciuttoCore

@MainActor
final class ProsciuttoAppTests: XCTestCase {
    func testViewModelBootstrapAndComposeState() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("prosciutto-app-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = MailStore(baseDirectory: tempDir)
        let tokenStore = InMemoryTokenStore()
        let vm = MailViewModel(store: store, tokenStore: tokenStore)

        await vm.bootstrap()
        XCTAssertTrue(vm.accounts.isEmpty)
        XCTAssertEqual(vm.selectedMailbox, .unified(.inbox))

        var updated = vm.settings
        updated.oauth.clientID = "desktop-id.apps.googleusercontent.com"
        await vm.saveSettings(updated)
        XCTAssertTrue(vm.settings.oauth.isConfigured)
    }

    func testBundledOAuthConfigurationDefaultsToEmptyWhenUnset() {
        let config = MailViewModel.bundledOAuthConfiguration(bundle: .main)
        XCTAssertEqual(config.appType, .desktop)
        XCTAssertFalse(config.isConfigured)
    }

    /// Regression test: LoopbackOAuthServer must bind to 127.0.0.1:0 cleanly
    /// and receive an HTTP GET /callback without failing with NWListener EINVAL.
    func testLoopbackOAuthServerBindsAndReceivesCallback() async throws {
        let server = LoopbackOAuthServer()
        let port = try server.bindLoopbackSocket()
        XCTAssertGreaterThan(port, 0)

        let waitTask = Task {
            try await server.waitForCallback(port: port)
        }

        let callbackURL = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/callback?code=auth-code-123&state=state-xyz"))
        let (data, response) = try await URLSession.shared.data(from: callbackURL)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, 200)
        XCTAssertTrue(String(data: data, encoding: .utf8)?.contains("Signed in to Prosciutto") == true)

        let result = try await waitTask.value
        XCTAssertEqual(result.code, "auth-code-123")
        XCTAssertEqual(result.state, "state-xyz")
    }
}

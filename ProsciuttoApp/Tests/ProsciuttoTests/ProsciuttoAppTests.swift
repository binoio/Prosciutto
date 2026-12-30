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
}

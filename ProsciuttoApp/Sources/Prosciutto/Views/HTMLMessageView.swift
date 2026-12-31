import AppKit
import SwiftUI
import WebKit

/// Renders HTML email bodies safely inside a sandboxed `WKWebView`, opening clicked links in the default browser.
struct HTMLMessageView: NSViewRepresentable {
    let html: String
    let blockRemoteImages: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        let contentKey = "\(blockRemoteImages):\(html.hashValue):\(html.count)"
        guard context.coordinator.lastLoadedKey != contentKey else { return }
        context.coordinator.lastLoadedKey = contentKey

        let csp = blockRemoteImages
            ? "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; img-src data:; style-src 'unsafe-inline';\">"
            : "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; img-src https: http: data:; style-src 'unsafe-inline';\">"

        let wrapped = """
        <!doctype html>
        <html>
        <head>
          <meta charset="utf-8">
          \(csp)
          <style>
            :root { color-scheme: light dark; }
            html, body {
              margin: 0;
              padding: 16px 20px;
              font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
              font-size: 14px;
              line-height: 1.55;
              color: #1d1d1f;
              background: #ffffff;
              word-wrap: break-word;
              overflow-wrap: break-word;
            }
            img { max-width: 100%; height: auto; }
            pre, code { white-space: pre-wrap; font-family: ui-monospace, SFMono-Regular, Menlo, monospace; }
            blockquote {
              margin: 8px 0;
              padding-left: 12px;
              border-left: 3px solid #d2d2d7;
              color: #6e6e73;
            }
            a { color: #d93025; }
          </style>
        </head>
        <body>\(html)</body>
        </html>
        """
        webView.loadHTMLString(wrapped, baseURL: nil)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var lastLoadedKey: String?

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.navigationType == .linkActivated,
               let url = navigationAction.request.url,
               let scheme = url.scheme?.lowercased(),
               ["http", "https", "mailto"].contains(scheme) {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}

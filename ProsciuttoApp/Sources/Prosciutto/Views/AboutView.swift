import AppKit
import SwiftUI

struct AboutView: View {
    private var appVersion: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        return build.map { $0 == short ? short : "\(short) (\($0))" } ?? short
    }

    var body: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: .black.opacity(0.2), radius: 8, y: 4)

            VStack(spacing: 4) {
                Text("Prosciutto")
                    .font(.title2.weight(.bold))

                Text("Version \(appVersion)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text("A fast, native macOS client for your unified Gmail mailboxes. Built with Swift and SwiftUI.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)

            Divider()
                .frame(maxWidth: 260)

            VStack(spacing: 6) {
                Link("bino.io/Prosciutto", destination: URL(string: "https://bino.io/Prosciutto")!)
                    .font(.callout)
                Text("© Bino.io · MIT License")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(28)
        .frame(width: 380)
    }
}

import SwiftUI
import WebKit

struct WebViewBox: NSViewRepresentable {
    let urlString: String
    let reloadToken: Int

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.setValue(false, forKey: "drawsBackground")
        load(urlString, into: view)
        return view
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        if context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.lastReloadToken = reloadToken
            load(urlString, into: nsView)
            return
        }
        if nsView.url?.absoluteString != normalizedURLString(urlString) {
            load(urlString, into: nsView)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(lastReloadToken: reloadToken)
    }

    final class Coordinator {
        var lastReloadToken: Int
        init(lastReloadToken: Int) { self.lastReloadToken = lastReloadToken }
    }

    private func normalizedURLString(_ raw: String) -> String {
        raw.contains("://") ? raw : "https://\(raw)"
    }

    private func load(_ raw: String, into webView: WKWebView) {
        guard let url = URL(string: normalizedURLString(raw)) else { return }
        webView.load(URLRequest(url: url))
    }
}

struct BrowserPaneView: View {
    @Binding var urlString: String
    let onClose: () -> Void

    @State private var addressDraft: String = ""
    @State private var reloadToken: Int = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "globe")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(LapisTheme.accentTeal)

                TextField("https://localhost:3000", text: $addressDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5, design: .monospaced))
                    .foregroundStyle(LapisTheme.textPrimary)
                    .onSubmit {
                        urlString = addressDraft
                    }

                Button {
                    reloadToken += 1
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(LapisTheme.textSecondary)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .help("Reload")

                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(LapisTheme.textSecondary)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .help("Close Browser Pane")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(LapisTheme.sidebarBg)

            Rectangle()
                .fill(LapisTheme.hairline)
                .frame(height: 0.5)

            WebViewBox(urlString: urlString, reloadToken: reloadToken)
                .background(LapisTheme.stageBg)
        }
        .background(LapisTheme.stageBg)
        .onAppear { addressDraft = urlString }
        .onChange(of: urlString) { _, newVal in addressDraft = newVal }
    }
}

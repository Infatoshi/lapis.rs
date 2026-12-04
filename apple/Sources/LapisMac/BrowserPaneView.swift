import SwiftUI
import WebKit

struct WebViewBox: NSViewRepresentable {
    let urlString: String

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        load(urlString, into: view)
        return view
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        if nsView.url?.absoluteString != urlString {
            load(urlString, into: nsView)
        }
    }

    private func load(_ raw: String, into webView: WKWebView) {
        let normalized = raw.contains("://") ? raw : "https://\(raw)"
        guard let url = URL(string: normalized) else { return }
        webView.load(URLRequest(url: url))
    }
}

struct BrowserPaneView: View {
    @Binding var urlString: String
    let onClose: () -> Void

    @State private var addressDraft: String = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "globe")
                    .foregroundStyle(.secondary)
                TextField("https://...", text: $addressDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, design: .monospaced))
                    .onSubmit {
                        urlString = addressDraft
                    }
                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(red: 0.10, green: 0.10, blue: 0.12))

            Divider()
            WebViewBox(urlString: urlString)
        }
        .onAppear { addressDraft = urlString }
        .onChange(of: urlString) { _, newVal in addressDraft = newVal }
    }
}

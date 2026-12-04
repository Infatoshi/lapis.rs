import LapisKit
import SwiftUI

/// Shared SwiftUI iOS companion views consuming `LapisKit` and `RemoteGatewayClient`
/// (same flat category rail, bare harness marks, and thinking-depth model colors as `LapisMac`).
public struct LapisIOSRootView: View {
    public let client: RemoteGatewayClient
    @State private var sessions: [SessionInfo] = []
    @State private var errorMessage: String?

    public init(client: RemoteGatewayClient) {
        self.client = client
    }

    public var body: some View {
        NavigationStack {
            List {
                ForEach(sessions) { session in
                    NavigationLink {
                        LapisIOSThreadView(client: client, session: session)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: harnessSymbol(session.harness))
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(session.title)
                                    .font(.headline)
                                if !session.judgeReason.isEmpty {
                                    Text(session.judgeReason)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            if !session.model.isEmpty {
                                Text(session.model)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(effortColor(session.effort))
                            }
                        }
                    }
                }
            }
            .navigationTitle("Lapis")
            .task { await reload() }
            .refreshable { await reload() }
        }
    }

    private func reload() async {
        do {
            sessions = try await client.fetchSessions()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func harnessSymbol(_ harness: String) -> String {
        switch harness {
        case "agy": return "sparkles"
        case "claude": return "sun.max"
        case "codex": return "cube"
        default: return "terminal"
        }
    }

    private func effortColor(_ effort: String) -> Color {
        guard let tone = EffortTone.from(effort) else { return .secondary }
        let (r, g, b) = tone.rgbComponents
        return Color(red: r, green: g, blue: b)
    }
}

public struct LapisIOSThreadView: View {
    public let client: RemoteGatewayClient
    public let session: SessionInfo
    @State private var items: [TranscriptItem] = []
    @State private var draft: String = ""

    public init(client: RemoteGatewayClient, session: SessionInfo) {
        self.client = client
        self.session = session
    }

    public var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(items) { item in
                        Text(item.text)
                            .font(.body)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: item.kind == .prompt ? .trailing : .leading)
                    }
                }
                .padding()
            }
            HStack {
                TextField("Reply...", text: $draft)
                    .textFieldStyle(.roundedBorder)
                Button("Send") {
                    let text = draft
                    draft = ""
                    Task {
                        try? await client.sendPrompt(id: session.id, text: text)
                        items = (try? await client.fetchTranscript(id: session.id)) ?? items
                    }
                }
            }
            .padding()
        }
        .navigationTitle(session.title)
        .task {
            items = (try? await client.fetchTranscript(id: session.id)) ?? []
        }
    }
}

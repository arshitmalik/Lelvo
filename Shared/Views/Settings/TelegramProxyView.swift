import SwiftUI
import LelvoCore

/// Settings → Telegram proxy: for networks and countries where Telegram is blocked. Telegram keeps the proxy itself, so
/// there is nothing to store here; signing out removes it.
struct TelegramProxyView: View {
    @State private var current: String?
    @State private var text = ""
    @State private var working = false
    @State private var error: String?
    private var td: TDService { AppEnvironment.shared.td }
    private var link: TelegramProxyLink? { TelegramProxyLink(text) }

    var body: some View {
        Form {
            if let current {
                Section {
                    LabeledContent("In use", value: current)
                    Button("Stop using it", role: .destructive) { Task { await stop() } }
                        .disabled(working)
                }
            }
            Section {
                TextField("Proxy link", text: $text)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                    .accessibilityIdentifier("telegramProxyLink")
                Button {
                    Task { await use() }
                } label: {
                    HStack(spacing: 8) {
                        Text(working ? "Checking…" : "Use this proxy")
                        if working { ProgressView().controlSize(.small) }
                    }
                }
                .disabled(link == nil || working)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if let error { Text(error).foregroundStyle(.red) }
                    Text("Where Telegram is blocked, a proxy can reach it. Paste a link that starts with tg://proxy, tg://socks or t.me/proxy.")
                    Text("The proxy's owner sees your internet address and how much you send, not your photos or messages. Use one you trust.")
                }
            }
        }
        .platformGroupedForm()
        .navigationTitle("Telegram proxy")
        .inlineNavigationTitle()
        .onChange(of: text) { _, _ in error = nil }
        .task { current = await td.proxyInUse() }
    }

    private func use() async {
        guard let link else { return }
        working = true
        error = nil
        defer { working = false }
        do {
            try await td.useProxy(link)
            text = ""
            current = await td.proxyInUse()
            Haptics.success()
        } catch {
            self.error = "Telegram didn't answer through this proxy. Check the link, or try another one."
            Haptics.error()
        }
    }

    private func stop() async {
        working = true
        defer { working = false }
        await td.stopUsingProxy()
        current = await td.proxyInUse()
    }
}

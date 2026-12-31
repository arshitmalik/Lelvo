import Foundation

/// A proxy for Telegram, read from the links Telegram apps share: `tg://proxy?…` and `tg://socks?…`, or the same on
/// `t.me`. The secret, user name and password stay out of logs and out of `label`.
public struct TelegramProxyLink: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case mtproto(secret: String)
        case socks5(username: String, password: String)
    }

    public let server: String
    public let port: Int
    public let kind: Kind

    /// Nil for anything that isn't a complete proxy link.
    public init?(_ text: String) {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("tg:"), !text.lowercased().hasPrefix("tg://") { text = "tg://" + text.dropFirst(3) }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URLComponents(string: text), let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else { return nil }
        let action: String
        switch scheme {
        case "tg":
            action = host
        case "https", "http":
            guard ["t.me", "www.t.me", "telegram.me", "telegram.dog"].contains(host) else { return nil }
            action = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        default:
            return nil
        }
        func value(_ name: String) -> String {
            url.queryItems?.first { $0.name.lowercased() == name }?.value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        let server = value("server")
        guard !server.isEmpty, server.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let port = Int(value("port")), (1...65_535).contains(port) else { return nil }
        switch action {
        case "proxy":
            let secret = value("secret")
            guard !secret.isEmpty else { return nil }
            kind = .mtproto(secret: secret)
        case "socks":
            kind = .socks5(username: value("user"), password: value("pass"))
        default:
            return nil
        }
        self.server = server
        self.port = port
    }

    public var kindName: String {
        switch kind {
        case .mtproto: return "MTProto"
        case .socks5: return "SOCKS5"
        }
    }

    public var label: String { "\(server) (\(kindName))" }
}

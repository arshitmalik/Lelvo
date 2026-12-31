import Testing
@testable import LelvoCore

@Suite struct TelegramProxyLinkTests {
    @Test(arguments: [
        "tg://proxy?server=proxy.example.com&port=443&secret=ee0011",
        "tg:proxy?server=proxy.example.com&port=443&secret=ee0011",
        "https://t.me/proxy?server=proxy.example.com&port=443&secret=ee0011",
        "  t.me/proxy?server=proxy.example.com&port=443&secret=ee0011\n",
        "HTTPS://T.me/proxy/?port=443&secret=ee0011&server=proxy.example.com"
    ])
    func mtproto(link: String) throws {
        let proxy = try #require(TelegramProxyLink(link))
        #expect(proxy.server == "proxy.example.com")
        #expect(proxy.port == 443)
        #expect(proxy.kind == .mtproto(secret: "ee0011"))
    }

    @Test func socksWithAndWithoutALogin() throws {
        let login = try #require(TelegramProxyLink("tg://socks?server=10.0.0.1&port=1080&user=me&pass=p%26w%2B1"))
        #expect(login.kind == .socks5(username: "me", password: "p&w+1"))
        let open = try #require(TelegramProxyLink("https://t.me/socks?server=10.0.0.1&port=1080"))
        #expect(open.kind == .socks5(username: "", password: ""))
    }

    /// Base64 secrets hold characters a URL treats specially.
    @Test func secretIsKeptAsWritten() throws {
        #expect(try #require(TelegramProxyLink("tg://proxy?server=a.b&port=1&secret=7gAA+_-w%3D%3D")).kind == .mtproto(secret: "7gAA+_-w=="))
    }

    @Test(arguments: [
        "", "hello", "https://example.com/proxy?server=a&port=1&secret=x", "https://t.me/durov",
        "tg://resolve?domain=telegram", "tg://proxy?server=a.b&port=443", "tg://proxy?port=443&secret=x",
        "tg://proxy?server=a.b&secret=x", "tg://proxy?server=a.b&port=0&secret=x", "tg://proxy?server=a.b&port=70000&secret=x",
        "tg://proxy?server=a%20b&port=443&secret=x", "tg://proxy?server=a.b&port=abc&secret=x"
    ])
    func everythingElseIsRefused(link: String) {
        #expect(TelegramProxyLink(link) == nil)
    }

    @Test func labelNeverShowsTheSecretOrPassword() throws {
        #expect(try #require(TelegramProxyLink("tg://proxy?server=a.b&port=443&secret=hush")).label == "a.b (MTProto)")
        #expect(try #require(TelegramProxyLink("tg://socks?server=a.b&port=1&user=me&pass=hush")).label == "a.b (SOCKS5)")
    }
}

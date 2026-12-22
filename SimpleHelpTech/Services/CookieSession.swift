import Foundation

enum CookieSession {
    static let cookieName = "shelp-tc-sessionid"

    static func makeURLSession() -> URLSession {
        URLSession(configuration: makeConfiguration(ephemeral: false))
    }

    static func makeFreshURLSession() -> URLSession {
        URLSession(configuration: makeConfiguration(ephemeral: true))
    }

    static func makeWebSocketSession(delegate: URLSessionDelegate) -> URLSession {
        let config = makeConfiguration(ephemeral: false)
        config.httpMaximumConnectionsPerHost = 4
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 30
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    private static func makeConfiguration(ephemeral: Bool) -> URLSessionConfiguration {
        let config = ephemeral ? URLSessionConfiguration.ephemeral : URLSessionConfiguration.default
        config.httpCookieStorage = HTTPCookieStorage.shared
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies = true
        config.timeoutIntervalForRequest = 30
        config.waitsForConnectivity = true
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpMaximumConnectionsPerHost = 1
        return config
    }

    static func currentToken(for url: URL) -> String? {
        let cookies = HTTPCookieStorage.shared.cookies(for: url) ?? HTTPCookieStorage.shared.cookies ?? []
        return cookies.first(where: { $0.name == cookieName })?.value
    }

    static func persistToken(_ token: String, for url: URL) {
        guard let host = url.host else { return }
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: cookieName,
            .value: token,
            .domain: host,
            .path: "/",
            .secure: url.scheme == "https"
        ]
        if let cookie = HTTPCookie(properties: properties) {
            HTTPCookieStorage.shared.setCookie(cookie)
        }
        properties[.originURL] = url
    }

    static func clear(for url: URL) {
        let cookies = HTTPCookieStorage.shared.cookies(for: url) ?? []
        for cookie in cookies where cookie.name == cookieName {
            HTTPCookieStorage.shared.deleteCookie(cookie)
        }
    }
}

import Foundation

enum CookieSession {
    static let cookieName = "shelp-tc-sessionid"

    static func makeURLSession() -> URLSession {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = HTTPCookieStorage.shared
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies = true
        config.timeoutIntervalForRequest = 30
        config.waitsForConnectivity = true
        return URLSession(configuration: config)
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

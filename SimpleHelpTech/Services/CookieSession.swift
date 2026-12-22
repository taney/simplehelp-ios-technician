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
        cookies(for: url).first(where: { $0.name == cookieName })?.value
    }

    static func cookies(for url: URL) -> [HTTPCookie] {
        HTTPCookieStorage.shared.cookies(for: url) ?? []
    }

    static func cookieNames(for url: URL) -> [String] {
        cookies(for: url).map(\.name).sorted()
    }

    static func cookieHeader(for url: URL) -> String? {
        let pairs = cookies(for: url).map { "\($0.name)=\($0.value)" }
        return pairs.isEmpty ? nil : pairs.joined(separator: "; ")
    }

    static func persistToken(_ token: String, for url: URL) {
        guard let host = url.host else { return }
        let properties: [HTTPCookiePropertyKey: Any] = [
            .name: cookieName,
            .value: token,
            .domain: host,
            .path: "/",
            .secure: url.scheme == "https"
        ]
        if let cookie = HTTPCookie(properties: properties) {
            HTTPCookieStorage.shared.setCookie(cookie)
        }
    }

    static func persistResponseCookies(from response: HTTPURLResponse, for url: URL, keychain: KeychainStore) {
        let headerFields = response.allHeaderFields.reduce(into: [String: String]()) { result, item in
            if let key = item.key as? String, let value = item.value as? String {
                result[key] = value
            }
        }
        let parsed = HTTPCookie.cookies(withResponseHeaderFields: headerFields, for: url)
        for cookie in parsed {
            HTTPCookieStorage.shared.setCookie(cookie)
        }
        persistAllCookies(for: url, keychain: keychain)
    }

    static func persistAllCookies(for url: URL, keychain: KeychainStore) {
        guard let host = url.host else { return }
        let stored = cookies(for: url).map(StoredCookie.init(cookie:))
        keychain.saveCookies(stored, host: host)
        if let token = currentToken(for: url), !token.isEmpty {
            keychain.saveSessionToken(token)
        }
    }

    static func restoreCookies(for url: URL, keychain: KeychainStore) {
        guard let host = url.host else { return }
        let stored = keychain.readCookies(host: host)
        for cookie in stored.compactMap({ $0.makeCookie() }) {
            HTTPCookieStorage.shared.setCookie(cookie)
        }
        if currentToken(for: url) == nil, let token = keychain.readSessionToken(), !token.isEmpty {
            persistToken(token, for: url)
        }
    }

    static func clearSessionCookie(for url: URL) {
        for cookie in cookies(for: url) where cookie.name == cookieName {
            HTTPCookieStorage.shared.deleteCookie(cookie)
        }
    }

    static func clear(for url: URL) {
        clearSessionCookie(for: url)
    }
}

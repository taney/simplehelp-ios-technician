import Foundation

enum WebSocketRequestBuilder {
    static func originHeaderValue(for serverURL: URL) -> String {
        let rawScheme = (serverURL.scheme ?? "https").lowercased()
        let scheme = (rawScheme == "http" || rawScheme == "ws") ? "http" : "https"
        let host = serverURL.host ?? "hpconnect.me"
        if let port = serverURL.port, !isDefaultPort(scheme: scheme, port: port) {
            return "\(scheme)://\(host):\(port)"
        }
        return "\(scheme)://\(host)"
    }

    static func makeRequest(websocketURL: URL, serverURL: URL, sessionToken: String?) -> URLRequest {
        var request = URLRequest(url: websocketURL)
        request.setValue(originHeaderValue(for: serverURL), forHTTPHeaderField: "Origin")
        if let header = CookieSession.cookieHeader(for: serverURL), !header.isEmpty {
            request.setValue(header, forHTTPHeaderField: "Cookie")
        } else if let sessionToken, !sessionToken.isEmpty {
            request.setValue("\(CookieSession.cookieName)=\(sessionToken)", forHTTPHeaderField: "Cookie")
        }
        return request
    }

    static func tokenLogDescription(token: String?, source: String) -> String {
        guard let token, !token.isEmpty else {
            return "token source=\(source) length=0"
        }
        return "token source=\(source) length=\(token.count)"
    }

    private static func isDefaultPort(scheme: String, port: Int) -> Bool {
        (scheme == "https" && port == 443) || (scheme == "http" && port == 80)
    }
}

import Foundation

struct LoginOption: Identifiable, Hashable {
    var name: String
    var type: String
    var id: String { "\(type):\(name)" }
}

struct AuthStatus: Equatable {
    var code: Int
}

struct LoginResult: Equatable {
    var success: Bool
    var sessionToken: String?
    var passwordResetRequired: Bool
    var minimumPasswordLength: Int
    var mfaSetupSecret: String?
    var emailMFARequired: Bool
    var appMFARequired: Bool
}

struct MFAChallenge: Equatable {
    var type: Int
    var emailAddress: String?
    var login: String?
    var hostname: String?
    var secret: String?
    var codeLength: Int?
    var issuer: String?
    var sessionToken: String?
    var success: Bool?
}

enum AuthStep: Equatable {
    case credentials
    case mfa(MFAChallenge)
    case passwordReset(minimumLength: Int)
    case waitingForApproval
}

enum AuthError: LocalizedError {
    case invalidServer
    case rejected
    case invalidMFA
    case transport(String)
    case unexpected(String)

    var errorDescription: String? {
        switch self {
        case .invalidServer: return "The SimpleHelp server URL is invalid."
        case .rejected: return "The username or password was rejected."
        case .invalidMFA: return "The authentication code was invalid."
        case .transport(let message): return message
        case .unexpected(let message): return message
        }
    }

    var isTimeout: Bool {
        if case .transport(let message) = self {
            return message.localizedCaseInsensitiveContains("timed out")
        }
        return false
    }
}

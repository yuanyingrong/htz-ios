import AuthenticationServices
import ComposableArchitecture
import Foundation
import UIKit

/// 系统「通过 Apple 登录」的结果。identityToken 交给服务端校验；authorizationCode 用于服务端换 refresh_token（注销时撤销授权）。
public struct AppleSignInResult: Equatable, Sendable {
    public var identityToken: String
    public var authorizationCode: String?
    public var fullName: String?
    public var userID: String

    public init(identityToken: String, authorizationCode: String?, fullName: String?, userID: String) {
        self.identityToken = identityToken
        self.authorizationCode = authorizationCode
        self.fullName = fullName
        self.userID = userID
    }
}

public enum AppleSignInError: Error, LocalizedError, Equatable {
    case cancelled
    case invalidCredential
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .cancelled:
            return "已取消登录"
        case .invalidCredential:
            return "未获取到有效的 Apple 登录凭据"
        case let .failed(message):
            return message
        }
    }
}

public struct AppleSignInClient: Sendable {
    public var signIn: @Sendable () async throws -> AppleSignInResult

    public init(signIn: @escaping @Sendable () async throws -> AppleSignInResult) {
        self.signIn = signIn
    }
}

extension AppleSignInClient: DependencyKey {
    public static let liveValue = AppleSignInClient(signIn: {
        try await AppleSignInCoordinator.start()
    })

    public static let testValue = AppleSignInClient(signIn: {
        throw AppleSignInError.cancelled
    })
}

extension DependencyValues {
    public var appleSignIn: AppleSignInClient {
        get { self[AppleSignInClient.self] }
        set { self[AppleSignInClient.self] = newValue }
    }
}

/// 驱动一次 ASAuthorizationController 请求。系统回调在主线程，且同一时间只允许一个请求在进行。
final class AppleSignInCoordinator: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private static var active: AppleSignInCoordinator?

    private var continuation: CheckedContinuation<AppleSignInResult, Error>?

    @MainActor
    static func start() async throws -> AppleSignInResult {
        let coordinator = AppleSignInCoordinator()
        active = coordinator
        defer { active = nil }
        return try await coordinator.perform()
    }

    @MainActor
    private func perform() async throws -> AppleSignInResult {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let request = ASAuthorizationAppleIDProvider().createRequest()
            request.requestedScopes = [.fullName, .email]
            let controller = ASAuthorizationController(authorizationRequests: [request])
            controller.delegate = self
            controller.presentationContextProvider = self
            controller.performRequests()
        }
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let tokenData = credential.identityToken,
              let token = String(data: tokenData, encoding: .utf8) else {
            finish(.failure(AppleSignInError.invalidCredential))
            return
        }
        let code = credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
        let name: String? = credential.fullName.flatMap { components in
            let joined = [components.familyName, components.givenName].compactMap { $0 }.joined()
            return joined.isEmpty ? nil : joined
        }
        finish(.success(AppleSignInResult(
            identityToken: token,
            authorizationCode: code,
            fullName: name,
            userID: credential.user
        )))
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        if let authError = error as? ASAuthorizationError, authError.code == .canceled {
            finish(.failure(AppleSignInError.cancelled))
        } else {
            finish(.failure(AppleSignInError.failed(error.localizedDescription)))
        }
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        return windows.first(where: \.isKeyWindow) ?? windows.first ?? ASPresentationAnchor()
    }

    private func finish(_ result: Result<AppleSignInResult, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(with: result)
    }
}

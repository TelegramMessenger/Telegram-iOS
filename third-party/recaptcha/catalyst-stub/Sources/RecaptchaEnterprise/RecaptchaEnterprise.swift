// RecaptchaEnterprise - MAC CATALYST STAND-IN. NOT THE GOOGLE SDK.
//
// The real RecaptchaEnterprise.xcframework (../RecaptchaEnterprise.xcframework)
// ships only ios and xros slices, so a Mac Catalyst (macabi) build cannot link
// it. This module reproduces the public API surface of that framework's
// ios-arm64 swiftinterface (SDK whose Info.plist says iphoneos26.2 / Swift
// 6.2.3) so the app compiles unchanged, but it performs NO verification:
// every entry point that would contact Google fails fast with a
// RecaptchaError whose code is .errorCodeInternalError and whose message
// names this stub. The app's consumer (TelegramUI AppDelegate,
// externalRecaptchaRequestVerification) logs the error and emits a nil token,
// which is exactly the path it already takes for a real SDK failure, so a
// signup that the server gates on reCAPTCHA degrades (the server keeps asking
// for verification) instead of crashing.
//
// Must never be linked into an iOS / visionOS build: see README.md.

import Foundation

/// Error domain used by every error this stub produces.
public let RecaptchaCatalystStubErrorDomain: String = "com.google.RecaptchaEnterprise.CatalystStub"

/// Mirrors RecaptchaEnterprise.RecaptchaConstant.
@objc @objcMembers public class RecaptchaConstant: NSObject {
    /// The real SDK reports its own version here; the suffix makes a stub build
    /// recognisable in logs.
    @objc public static let clientVersion: String = "0.0.0-catalyst-stub"
    @objc public static let defaultTimeoutExecute: Double = 10_000
    @objc public static let defaultTimeoutInit: Double = 10_000

    @objc public override init() {
        super.init()
    }
}

/// Mirrors RecaptchaEnterprise.RecaptchaErrorCode (same raw values).
@objc public enum RecaptchaErrorCode: Int {
    case errorCodeUnknown = 0
    case errorNetworkError = 1
    case errorInvalidSiteKey = 2
    case erroInvalidKeyType = 3
    case errorInvalidPackageName = 4
    case errorInvalidAction = 5
    case errorInvalidTimeout = 6
    case errorNoNetwork = 7
    case errorCodeInternalError = 100
}

/// Mirrors RecaptchaEnterprise.RecaptchaError: an NSError subclass carrying a
/// RecaptchaErrorCode and a human-readable message.
@objc public class RecaptchaError: NSError, @unchecked Sendable {
    private let stubErrorCode: RecaptchaErrorCode
    private let stubErrorMessage: String

    @objc public var errorCode: RecaptchaErrorCode {
        return self.stubErrorCode
    }

    @objc public var errorMessage: String {
        return self.stubErrorMessage
    }

    public init(errorCode: RecaptchaErrorCode, errorMessage: String) {
        self.stubErrorCode = errorCode
        self.stubErrorMessage = errorMessage
        super.init(
            domain: RecaptchaCatalystStubErrorDomain,
            code: errorCode.rawValue,
            userInfo: [NSLocalizedDescriptionKey: errorMessage]
        )
    }

    public required init?(coder: NSCoder) {
        return nil
    }

    /// The one error every stubbed operation reports.
    internal static func unavailable(_ what: String) -> RecaptchaError {
        return RecaptchaError(
            errorCode: .errorCodeInternalError,
            errorMessage: "RecaptchaEnterprise is not available in this Mac Catalyst build (catalyst-stub): \(what) was not performed."
        )
    }
}

/// Mirrors the deprecated RecaptchaEnterprise.RecaptchaActionType.
@available(*, deprecated, message: "Use RecaptchaAction enums instead.")
@objc public enum RecaptchaActionType: Int {
    case login
    case signup
    case other
}

/// Mirrors RecaptchaEnterprise.RecaptchaAction.
@objc public final class RecaptchaAction: NSObject, Sendable {
    /// The action name as the real SDK would send it ("login", "signup", or custom).
    public let actionName: String

    private init(name: String) {
        self.actionName = name
        super.init()
    }

    public convenience init(customAction: String) {
        self.init(name: customAction)
    }

    @available(*, deprecated, message: "Please use customAction with the regular RecaptchaAction.custom() function")
    @objc public convenience init(action: RecaptchaActionType) {
        switch action {
        case .login:
            self.init(name: "login")
        case .signup:
            self.init(name: "signup")
        case .other:
            self.init(name: "other")
        }
    }

    @objc public static let login: RecaptchaAction = RecaptchaAction(name: "login")
    @objc public static let signup: RecaptchaAction = RecaptchaAction(name: "signup")

    @objc public static func custom(_ action: String) -> RecaptchaAction {
        return RecaptchaAction(name: action)
    }
}

/// Mirrors the deprecated RecaptchaEnterprise.RecaptchaToken.
@available(*, deprecated, message: "Newer implementations return the Token as a string.")
@objc public class RecaptchaToken: NSObject {
    @objc public final let recaptchaToken: String

    @available(*, deprecated, message: "Newer implementations return the Token as a string.")
    @objc public init(_ mobiletoken: String) {
        self.recaptchaToken = mobiletoken
        super.init()
    }
}

/// Mirrors RecaptchaEnterprise.RecaptchaClient. The stub never hands one out
/// (fetchClient always fails), but the type exists so code that stores a
/// client - e.g. in a Promise<RecaptchaClient> - compiles. Should an instance
/// nevertheless be created, every execute reports the stub error.
@objc public final class RecaptchaClient: NSObject, Sendable {
    internal override init() {
        super.init()
    }

    @objc public func execute(withAction action: RecaptchaAction, withTimeout timeout: Double, completion: @escaping @Sendable (String?, NSError?) -> Void) {
        completion(nil, RecaptchaError.unavailable("execute(\(action.actionName))"))
    }

    public func execute(withAction action: RecaptchaAction, withTimeout timeout: Double = RecaptchaConstant.defaultTimeoutExecute) async throws -> String {
        throw RecaptchaError.unavailable("execute(\(action.actionName))")
    }

    @objc public func execute(withAction action: RecaptchaAction, completion: @escaping @Sendable (String?, NSError?) -> Void) {
        self.execute(withAction: action, withTimeout: RecaptchaConstant.defaultTimeoutExecute, completion: completion)
    }

    @objc public func execute(_ action: RecaptchaAction, completion: @escaping @Sendable (String?, NSError?) -> Void) {
        self.execute(withAction: action, withTimeout: RecaptchaConstant.defaultTimeoutExecute, completion: completion)
    }

    @available(*, deprecated, message: "Use `execute(withAction:completion:)` instead.")
    @objc public func execute(_ action: RecaptchaAction, completionHandler: @escaping @Sendable (RecaptchaToken?, RecaptchaError?) -> Void) {
        completionHandler(nil, RecaptchaError.unavailable("execute(\(action.actionName))"))
    }
}

/// Mirrors RecaptchaEnterprise.Recaptcha. Every client request fails with a
/// RecaptchaError (.errorCodeInternalError) delivered asynchronously on the
/// main queue, matching the real SDK's "completion may arrive later on another
/// queue" contract so callers' queue hops behave the same way.
@objc public class Recaptcha: NSObject {
    private override init() {
        super.init()
    }

    private static func fail(_ siteKey: String, completion: @escaping @Sendable (RecaptchaClient?, NSError?) -> Void) {
        let error = RecaptchaError.unavailable("fetchClient(siteKey: \(siteKey))")
        DispatchQueue.main.async {
            completion(nil, error)
        }
    }

    @objc public static func fetchClient(withSiteKey siteKey: String, completion: @escaping @Sendable (RecaptchaClient?, NSError?) -> Void) {
        self.fail(siteKey, completion: completion)
    }

    public static func fetchClient(withSiteKey siteKey: String) async throws -> RecaptchaClient {
        throw RecaptchaError.unavailable("fetchClient(siteKey: \(siteKey))")
    }

    @available(*, deprecated, message: "Use the new api `fetchClient(withSiteKey:completion:)` instead.")
    @objc public static func getClient(withSiteKey siteKey: String, withTimeout timeout: Double, completion: @escaping @Sendable (RecaptchaClient?, NSError?) -> Void) {
        self.fail(siteKey, completion: completion)
    }

    @available(*, deprecated, message: "Use the new api `fetchClient(withSiteKey:completion:)` instead.")
    @objc public static func getClient(withSiteKey siteKey: String, completion: @escaping @Sendable (RecaptchaClient?, NSError?) -> Void) {
        self.fail(siteKey, completion: completion)
    }

    @available(*, deprecated, message: "Use the new api `fetchClient(withSiteKey:completion:)` instead.")
    @objc public static func getClient(siteKey: String, completionHandler: @escaping @Sendable (RecaptchaClient?, NSError?) -> Void) {
        self.fail(siteKey, completion: completionHandler)
    }
}

// Probe: exercises the RecaptchaEnterprise API exactly as TelegramUI's
// AppDelegate.externalRecaptchaRequestVerification does (fetchClient with a
// @Sendable completion, store the client, map "signup" to RecaptchaAction.signup,
// execute(withAction:completion:)), plus the other public shapes, so a stub
// regression is caught at compile time. Linked against the macabi stub and run
// on the Mac.
import Foundation
import RecaptchaEnterprise

final class ProbeBox: @unchecked Sendable {
    var client: RecaptchaClient?
}

@MainActor
func appDelegateShape(method: String, siteKey: String, done: @escaping @Sendable (String?) -> Void) {
    let box = ProbeBox()
    Recaptcha.fetchClient(withSiteKey: siteKey) { client, error in
        DispatchQueue.main.async {
            guard let client else {
                print("RecaptchaClient creation error: \(String(describing: error))")
                // AppDelegate leaves the Promise unfulfilled here; the probe reports nil instead.
                done(nil)
                return
            }
            box.client = client
            var recaptchaAction: RecaptchaAction?
            switch method {
            case "signup":
                recaptchaAction = RecaptchaAction.signup
            default:
                break
            }
            guard let recaptchaAction else {
                done(nil)
                return
            }
            client.execute(withAction: recaptchaAction) { token, error in
                if let token {
                    print("RecaptchaClient executed successfully")
                    done(token)
                } else {
                    print("RecaptchaClient execute error: \(String(describing: error))")
                    done(nil)
                }
            }
        }
    }
}

// Other public shapes (compile-only coverage; most would not run because no client is ever produced).
func otherShapes(client: RecaptchaClient) async {
    _ = RecaptchaAction.login
    _ = RecaptchaAction.custom("x")
    _ = RecaptchaAction(customAction: "y")
    _ = RecaptchaConstant.clientVersion
    _ = RecaptchaConstant.defaultTimeoutExecute
    _ = RecaptchaConstant.defaultTimeoutInit
    client.execute(withAction: .login, withTimeout: 5000) { _, _ in }
    client.execute(.login, completion: { _, _ in })
    do {
        _ = try await client.execute(withAction: .login)
    } catch let e as RecaptchaError {
        _ = e.errorCode == .errorCodeInternalError
        _ = e.errorMessage
    } catch {
    }
    do {
        _ = try await Recaptcha.fetchClient(withSiteKey: "k")
    } catch {
    }
}

let group = DispatchGroup()
group.enter()
final class ResultBox: @unchecked Sendable { var value: String?? = nil }
let resultBox = ResultBox()
Task { @MainActor in
    appDelegateShape(method: "signup", siteKey: "probe-site-key") { token in
        resultBox.value = .some(token)
        group.leave()
    }
}
// Also check the async path throws the stub error.
group.enter()
Task {
    do {
        _ = try await Recaptcha.fetchClient(withSiteKey: "probe-site-key")
        print("ASYNC: unexpectedly succeeded")
    } catch let error as RecaptchaError {
        print("ASYNC fetchClient threw RecaptchaError code=\(error.errorCode) domain=\(error.domain) message=\(error.errorMessage)")
    } catch {
        print("ASYNC fetchClient threw non-RecaptchaError: \(error)")
    }
    group.leave()
}
while group.wait(timeout: .now()) == .timedOut {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
}
switch resultBox.value {
case .some(.some(let token)):
    print("PROBE RESULT: token=\(token) (unexpected for the stub)")
    exit(2)
case .some(.none):
    print("PROBE RESULT: nil token, completed gracefully (expected)")
case .none:
    print("PROBE RESULT: never completed")
    exit(3)
}

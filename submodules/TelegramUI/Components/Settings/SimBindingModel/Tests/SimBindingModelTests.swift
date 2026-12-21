import Foundation
import XCTest
import SimBindingModel

final class SimBindingModelTests: XCTestCase {
    func testVariants() {
        XCTAssertEqual(simBindingVariant(bound: true, primary: true, canConfirmHere: true, mainDeviceName: nil), .thisPhone)
        XCTAssertEqual(simBindingVariant(bound: false, primary: false, canConfirmHere: true, mainDeviceName: nil), .thisPhone)
        XCTAssertEqual(simBindingVariant(bound: true, primary: false, canConfirmHere: true, mainDeviceName: "iPhone 15"), .mainDevice(name: "iPhone 15"))
        XCTAssertEqual(simBindingVariant(bound: true, primary: false, canConfirmHere: false, mainDeviceName: nil), .mainDevice(name: nil))
        XCTAssertEqual(simBindingVariant(bound: false, primary: false, canConfirmHere: false, mainDeviceName: nil), .yourPhone)
        XCTAssertEqual(simBindingVariant(bound: true, primary: true, canConfirmHere: false, mainDeviceName: nil), .yourPhone)
    }

    func testCanConfirmHere() {
        for isPhone in [false, true] {
            for isiOSAppOnMac in [false, true] {
                for canSendText in [false, true] {
                    let expected = isPhone && !isiOSAppOnMac && canSendText
                    XCTAssertEqual(simBindingCanConfirmHere(isPhone: isPhone, isiOSAppOnMac: isiOSAppOnMac, canSendText: canSendText), expected, "\(isPhone) \(isiOSAppOnMac) \(canSendText)")
                }
            }
        }
    }

    func testHindi() {
        XCTAssertTrue(simBindingUsesHindi(appLanguageCode: "hi", preferredLanguages: ["en-US"]))
        XCTAssertTrue(simBindingUsesHindi(appLanguageCode: "en", preferredLanguages: ["hi-IN", "en-IN"]))
        XCTAssertTrue(simBindingUsesHindi(appLanguageCode: nil, preferredLanguages: ["hi"]))
        XCTAssertFalse(simBindingUsesHindi(appLanguageCode: "en", preferredLanguages: ["en-IN", "hi-IN"]))
        XCTAssertFalse(simBindingUsesHindi(appLanguageCode: "en", preferredLanguages: []))
        XCTAssertFalse(simBindingUsesHindi(appLanguageCode: nil, preferredLanguages: ["hil"]))
    }

    func testBlockActions() {
        XCTAssertEqual(simBindingBlockAction(isShown: false, restricted: true, isInitial: true), .present(animated: false))
        XCTAssertEqual(simBindingBlockAction(isShown: false, restricted: true, isInitial: false), .present(animated: true))
        XCTAssertEqual(simBindingBlockAction(isShown: true, restricted: false, isInitial: false), .dismiss)
        for isInitial in [false, true] {
            XCTAssertEqual(simBindingBlockAction(isShown: true, restricted: true, isInitial: isInitial), SimBindingBlockAction.none)
            XCTAssertEqual(simBindingBlockAction(isShown: false, restricted: false, isInitial: isInitial), SimBindingBlockAction.none)
        }
    }

    /// States flapping faster than an animation: exactly one block, shown at the end.
    func testFlappingStatesPresentOneBlock() {
        var isShown = false
        var actions: [SimBindingBlockAction] = []
        for (index, restricted) in [true, false, true, true].enumerated() {
            let action = simBindingBlockAction(isShown: isShown, restricted: restricted, isInitial: index == 0)
            actions.append(action)
            switch action {
            case .present:
                isShown = true
            case .dismiss:
                isShown = false
            case .none:
                break
            }
        }
        XCTAssertEqual(actions, [.present(animated: false), .dismiss, .present(animated: true), SimBindingBlockAction.none])
        XCTAssertTrue(isShown)
    }

    /// A Hindi text whose placeholders differ from the English one would crash `String(format:)` or swap the number and
    /// the device name.
    func testEveryHindiTextHasTheEnglishPlaceholders() {
        let expression = try! NSRegularExpression(pattern: "%(?:[0-9]+\\$)?@")
        for key in SimBindingTextKey.allCases {
            let text = simBindingHindiText(key)
            XCTAssertFalse(text.isEmpty, key.rawValue)
            let placeholders = expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match -> String in
                return String(text[Range(match.range, in: text)!])
            }
            // Positional ones may come in another order (the device after the number).
            XCTAssertEqual(placeholders.sorted(), key.placeholders.sorted(), key.rawValue)
        }
        XCTAssertEqual(SimBindingTextKey.allCases.count, 69)
        XCTAssertEqual(simBindingHindiText(.yourPhoneText), simBindingHindiText(.mainDeviceText))
    }

    /// Part 3's texts: which take the number, the device's name, a time or a duration.
    func testPartThreePlaceholders() {
        let one: [SimBindingTextKey] = [
            .verificationMainText, .verificationAnotherTitleNamed, .verificationAnotherText, .verificationNoneText,
            .verificationPassiveText, .flowTimeLeft, .errorSenderMismatch, .errorTooMany, .sheetBindText, .sheetWarningText,
            .sheetPermissionText
        ]
        for key in one {
            XCTAssertEqual(key.placeholders, ["%@"], key.rawValue)
        }
        XCTAssertEqual(SimBindingTextKey.verificationPassiveTextNamed.placeholders, ["%1$@", "%2$@"])
        XCTAssertEqual(SimBindingTextKey.verificationTitle.rawValue, "SimBinding.Verification.Title")
        XCTAssertEqual(SimBindingTextKey.toastVerify.rawValue, "SimBinding.Toast.Verify")
        XCTAssertEqual(SimBindingTextKey.allCases.filter { !$0.placeholders.isEmpty }.count, 4 + one.count + 1)
    }

    /// The frozen screen's button (spec J): Verify on this phone, Make Main on a phone that can confirm while another
    /// device is the main one; nothing with the UI off or on a device that cannot confirm.
    func testTheFrozenButton() {
        XCTAssertEqual(simBindingFrozenButton(variant: .thisPhone, uiEnabled: true, canConfirm: true), .verify)
        XCTAssertEqual(simBindingFrozenButton(variant: .mainDevice(name: "iPhone 15"), uiEnabled: true, canConfirm: true), .makeMainDevice)
        XCTAssertEqual(simBindingFrozenButton(variant: .mainDevice(name: nil), uiEnabled: true, canConfirm: true), .makeMainDevice)
        XCTAssertNil(simBindingFrozenButton(variant: .mainDevice(name: nil), uiEnabled: true, canConfirm: false))
        XCTAssertNil(simBindingFrozenButton(variant: .yourPhone, uiEnabled: true, canConfirm: true))
        XCTAssertNil(simBindingFrozenButton(variant: .yourPhone, uiEnabled: true, canConfirm: false))
        XCTAssertNil(simBindingFrozenButton(variant: .thisPhone, uiEnabled: false, canConfirm: true))
        XCTAssertNil(simBindingFrozenButton(variant: .mainDevice(name: nil), uiEnabled: false, canConfirm: true))
        XCTAssertNil(simBindingFrozenButton(variant: .thisPhone, uiEnabled: true, canConfirm: false))
    }
}

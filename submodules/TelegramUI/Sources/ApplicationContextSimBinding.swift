import Foundation
import UIKit
import SwiftSignalKit
import Display
import TelegramCore
import AccountContext
import TelegramNotices
import PhoneNumberFormat
import UndoUI
import SimBindRules
import SimBindingCore
import SimBindingScreen

/// What the prompt sheet and the `limited` toast decide on, as of the last value of each.
struct SimBindingPromptInputs {
    var state: EngineSimBindState?
    var switches: SimBindSwitches
    var progress: EngineSimBindProgress
    var sheetShownAt: Int32?
    var phoneNumber: String
    var isActive: Bool
    var hasOngoingCall: Bool
    var isPasscodeLocked: Bool
}

/// Right after a sign-up the server marked `sim_check_required` (spec L): the sign-up's entry is read once; with it the
/// sheet (bind) is asked for once the account's app configuration is in (at most 10 s), and the entry is cleared once
/// the sheet closes or will not show, which lets the forced password setup go on.
enum SimBindingSignUpStage {
    case reading
    case none
    case waitingForConfiguration
    case requested
    case sheetShown
}

/// How often a pending prompt looks again whether the chat list is free for it.
private let simBindingPromptRecheckInterval: Double = 3.0

extension AuthorizedApplicationContext {
    /// SIM binding Part 3's app side (docs/superpowers/specs/2026-12-20-sim-binding-part3-design.md, F, I, L): Flow B's
    /// composer, the server's prompt as a sheet, the `limited` toast, the sign-up's SIM check.
    func setupSimBindingPrompts() {
        let context = self.context

        self.simBindingFlowPresenter = SimBindingFlowPresenter(context: context, present: { [weak self] controller in
            self?.presentSimBindingFlowController(controller)
        })

        let phoneNumber: Signal<String, NoError> = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
        |> map { peer -> String in
            guard case let .user(user) = peer, let phone = user.phone, !phone.isEmpty else {
                return ""
            }
            // The number keeps to one line.
            return formatPhoneNumber(context: context, number: phone).replacingOccurrences(of: " ", with: "\u{00A0}")
        }
        |> distinctUntilChanged
        let sheetShownAt: Signal<Int32?, NoError> = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Notices.Notice(key: ApplicationSpecificNotice.simBindingSheetShownKey()))
        |> map { entry -> Int32? in
            return entry?.get(ApplicationSpecificCounterNotice.self)?.value
        }
        |> distinctUntilChanged

        self.simBindingPromptDisposable.set((combineLatest(queue: .mainQueue(),
            context.engine.accountData.simBindState(),
            context.engine.accountData.simBindSwitches(),
            context.engine.accountData.simBindProgress(),
            sheetShownAt,
            phoneNumber,
            context.sharedContext.applicationBindings.applicationIsActive,
            context.sharedContext.hasOngoingCall.get(),
            context.sharedContext.appLockContext.isPasscodeLocked
        )
        |> deliverOnMainQueue).startStrict(next: { [weak self] state, switches, progress, sheetShownAt, phoneNumber, isActive, hasOngoingCall, isPasscodeLocked in
            guard let self else {
                return
            }
            self.simBindingPromptInputs = SimBindingPromptInputs(state: state, switches: switches, progress: progress, sheetShownAt: sheetShownAt, phoneNumber: phoneNumber, isActive: isActive, hasOngoingCall: hasOngoingCall, isPasscodeLocked: isPasscodeLocked)
            self.evaluateSimBindingPrompt()
        }))

        self.simBindingLimitedDisposable.set((context.engine.accountData.simBindLimitedEvents()
        |> deliverOnMainQueue).startStrict(next: { [weak self] _ in
            self?.showSimBindingLimitedToast()
        }))

        self.simBindingSignUpDisposable.set((context.engine.data.get(TelegramEngine.EngineData.Item.Notices.Notice(key: ApplicationSpecificNotice.simBindingSignUpKey()))
        |> deliverOnMainQueue).startStrict(next: { [weak self] entry in
            guard let self else {
                return
            }
            guard entry != nil else {
                self.simBindingSignUp = .none
                self.evaluateSimBindingPrompt()
                return
            }
            Logger.shared.log("SimBind", "sign-up: the server asked for the SIM check")
            self.simBindingSignUp = .waitingForConfiguration
            self.waitForSimBindingSignUpConfiguration()
        }))
    }

    /// The account's first app configuration after sign-up (at most 10 s): with the UI on and an iPhone that can
    /// confirm, the sheet is asked for; otherwise nothing shows and the server's prompt covers later.
    private func waitForSimBindingSignUpConfiguration() {
        let accountData = self.context.engine.accountData
        self.simBindingSignUpDisposable.set((accountData.refreshedAppConfiguration()
        |> take(1)
        |> mapToSignal { _ -> Signal<SimBindSwitches?, NoError> in
            return accountData.simBindSwitches()
            |> take(1)
            |> map(Optional.init)
        }
        |> timeout(10.0, queue: Queue.mainQueue(), alternate: .single(nil))
        |> deliverOnMainQueue).startStrict(next: { [weak self] switches in
            guard let self else {
                return
            }
            guard let switches, switches.uiEnabled, simBindingCanConfirm() else {
                Logger.shared.log("SimBind", "sign-up: no sheet (configuration: \(switches != nil), ui: \(switches?.uiEnabled ?? false))")
                self.finishSimBindingSignUp()
                return
            }
            self.simBindingSignUp = .requested
            self.evaluateSimBindingPrompt()
        }))
    }

    private func finishSimBindingSignUp() {
        switch self.simBindingSignUp {
        case .waitingForConfiguration, .requested, .sheetShown:
            self.simBindingSignUp = .none
            let _ = ApplicationSpecificNotice.setSimBindingSignUp(engine: self.context.engine, value: nil).startStandalone()
        case .reading, .none:
            break
        }
    }

    /// Flow B's composer: UIKit's from the main window's root view controller (above the frozen block's surface); the
    /// DEBUG stand-in, a Display alert, over the covering view at the block's level.
    private func presentSimBindingFlowController(_ controller: UIViewController) {
        if let controller = controller as? ViewController {
            controller.presentedOverCoveringView = true
            self.mainWindow.present(controller, on: .simBinding)
            return
        }
        guard var top = self.mainWindow.hostView.containerView.window?.rootViewController else {
            return
        }
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        top.present(controller, animated: true)
    }

    // MARK: The prompt sheet (spec I)

    func evaluateSimBindingPrompt() {
        guard let inputs = self.simBindingPromptInputs else {
            return
        }
        switch self.simBindingSignUp {
        case .reading, .waitingForConfiguration:
            // The sign-up's sheet is decided first.
            return
        case .none, .requested, .sheetShown:
            break
        }
        if self.simBindingPromptSheet != nil {
            self.updateSimBindingPromptTimer(isNeeded: false)
            return
        }

        let capability = simBindingDeviceCapability(switches: inputs.switches, progress: inputs.progress)
        var input = SimPromptSheetInput(
            uiEnabled: inputs.switches.uiEnabled,
            canConfirm: capability.canConfirm,
            prompt: inputs.state?.prompt,
            restricted: inputs.state?.restricted ?? false,
            surfaceFree: true,
            lastShownAt: inputs.sheetShownAt,
            interval: inputs.switches.promptInterval,
            now: Int32(Date().timeIntervalSince1970),
            signUpRequested: self.simBindingSignUp == .requested
        )
        let wouldShow = simPromptSheet(input) != nil
        if !wouldShow && self.simBindingSignUp == .requested && (input.restricted || !input.uiEnabled || !input.canConfirm) {
            // The sign-up's sheet can no longer show here.
            self.finishSimBindingSignUp()
        }
        input.surfaceFree = self.simBindingSurfaceFree(inputs)
        if let kind = simPromptSheet(input) {
            self.updateSimBindingPromptTimer(isNeeded: false)
            self.presentSimBindingPromptSheet(kind: kind, inputs: inputs, capability: capability)
        } else {
            // A prompt still to show (waiting for the chat list, or for its interval) looks again on its own.
            let isPending = input.uiEnabled && input.canConfirm && !input.restricted && (input.prompt != nil || input.signUpRequested)
            self.updateSimBindingPromptTimer(isNeeded: isPending)
        }
    }

    private func updateSimBindingPromptTimer(isNeeded: Bool) {
        if isNeeded {
            if self.simBindingPromptTimer == nil {
                let timer = SwiftSignalKit.Timer(timeout: simBindingPromptRecheckInterval, repeat: true, completion: { [weak self] in
                    self?.evaluateSimBindingPrompt()
                }, queue: Queue.mainQueue())
                self.simBindingPromptTimer = timer
                timer.start()
            }
        } else if let timer = self.simBindingPromptTimer {
            self.simBindingPromptTimer = nil
            timer.invalidate()
        }
    }

    /// The app is active, the chat list is the visible root with nothing presented over it, and no call is on screen.
    private func simBindingSurfaceFree(_ inputs: SimBindingPromptInputs) -> Bool {
        guard inputs.isActive, !inputs.hasOngoingCall, !inputs.isPasscodeLocked else {
            return false
        }
        guard self.simBindingBlockController == nil, self.currentPermissionsController == nil else {
            return false
        }
        let rootController = self.rootController
        guard let tabController = rootController.rootTabController, let chatListController = rootController.chatListController else {
            return false
        }
        guard rootController.viewControllers.count == 1, rootController.viewControllers.first === tabController, tabController.currentController === chatListController else {
            return false
        }
        guard rootController.overlayControllers.isEmpty, rootController.globalOverlayControllers.isEmpty else {
            return false
        }
        guard tabController.presentationContext.controllers.isEmpty, chatListController.presentationContext.controllers.isEmpty else {
            return false
        }
        // The window's own layers: only the root and what is always there (the media overlay, in-app notifications).
        let alwaysPresent: [AnyObject] = [rootController, self.sharedApplicationContext.overlayMediaController, self.notificationController]
        var windowIsFree = true
        self.mainWindow.forEachViewController({ controller in
            if alwaysPresent.contains(where: { $0 === controller }) {
                return true
            }
            windowIsFree = false
            return false
        }, excludeNavigationSubControllers: true)
        guard windowIsFree else {
            return false
        }
        if let rootViewController = self.mainWindow.hostView.containerView.window?.rootViewController, rootViewController.presentedViewController != nil {
            return false
        }
        return true
    }

    private func presentSimBindingPromptSheet(kind: SimBindPromptKind, inputs: SimBindingPromptInputs, capability: SimDeviceCapability) {
        let context = self.context
        let actions = simVerificationActions(SimVerificationInput(
            capability: capability,
            uiEnabled: inputs.switches.uiEnabled,
            role: simDeviceRole(bound: inputs.state?.bound ?? false, primary: inputs.state?.primary ?? false),
            prompt: inputs.state?.prompt,
            escalated: inputs.progress.escalated,
            unavailableWays: inputs.progress.unavailableWays,
            notInScope: inputs.progress.notInScope
        ))
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        guard let mainActionTitle = simVerificationMainActionTitle(actions.main, texts: SimBindingTexts(strings: presentationData.strings)) else {
            // Nothing this iPhone could do from the screen: no sheet.
            if self.simBindingSignUp == .requested {
                self.finishSimBindingSignUp()
            }
            return
        }

        Logger.shared.log("SimBind", "showing the prompt sheet (\(kind.rawValue), sign-up: \(self.simBindingSignUp == .requested))")
        // The prompt's episode opens with `verify_shown` (the diagnostics report, once per episode).
        context.engine.accountData.simBindPromptShown()
        let _ = ApplicationSpecificNotice.setSimBindingSheetShown(engine: context.engine, value: Int32(Date().timeIntervalSince1970)).startStandalone()
        if self.simBindingSignUp == .requested {
            self.simBindingSignUp = .sheetShown
        }
        let sheet = makeSimBindingPromptSheet(context: context, kind: kind, phoneNumber: inputs.phoneNumber, mainActionTitle: mainActionTitle, open: { [weak self] in
            // After the sheet's own exit; the screen starts the action (a tap, so iOS may ask).
            Queue.mainQueue().after(0.4, {
                guard let self else {
                    return
                }
                self.rootController.pushViewController(context.sharedContext.makeSimVerificationScreen(context: context, startsMainAction: true))
            })
        }, dismissed: { [weak self] in
            guard let self else {
                return
            }
            if self.simBindingSignUp == .sheetShown {
                self.finishSimBindingSignUp()
            }
            self.evaluateSimBindingPrompt()
        })
        self.simBindingPromptSheet = sheet
        self.rootController.pushViewController(sheet)
    }

    // MARK: The `limited` toast (spec G)

    /// A request the server parked under `limited`: a toast at the top, at most every few minutes, while the app is
    /// active and the block is not up. Verify (where this iPhone can act) opens SIM Verification.
    func showSimBindingLimitedToast() {
        guard let inputs = self.simBindingPromptInputs, inputs.isActive, !inputs.isPasscodeLocked, self.simBindingBlockController == nil else {
            return
        }
        let now = Date().timeIntervalSince1970
        guard simLimitedToastAllowed(lastShownAt: self.simBindingLimitedToastShownAt, now: now) else {
            return
        }
        guard let topController = self.rootController.topViewController as? ViewController else {
            return
        }
        self.simBindingLimitedToastShownAt = now

        let context = self.context
        let capability = simBindingDeviceCapability(switches: inputs.switches, progress: inputs.progress)
        let actionable = simLimitedIsActionable(capability: capability, uiEnabled: inputs.switches.uiEnabled, role: simDeviceRole(bound: inputs.state?.bound ?? false, primary: inputs.state?.primary ?? false))
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let texts = SimBindingTexts(strings: presentationData.strings)
        Logger.shared.log("SimBind", "limited: toast (actionable: \(actionable))")
        topController.present(UndoOverlayController(
            presentationData: presentationData,
            content: .info(title: nil, text: texts.string(actionable ? .toastLimited : .toastLimitedPassive), timeout: nil, customUndoText: actionable ? texts.string(.toastVerify) : nil),
            elevatedLayout: false,
            position: .top,
            action: { [weak self] action in
                guard let self, case .undo = action else {
                    return false
                }
                self.rootController.pushViewController(context.sharedContext.makeSimVerificationScreen(context: context, startsMainAction: false))
                return true
            }
        ), in: .current)
    }
}

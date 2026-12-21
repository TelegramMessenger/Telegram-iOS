import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import TelegramNotices
import SimBindRules

/// The chat list's SIM-binding notice for this account (spec I): `limited` while the server limits the account (Verify
/// here, or a pointer to the main device), otherwise the server's prompt once the sheet has been shown, hidden for the
/// prompt's interval after it was closed. Re-evaluated when that interval ends.
public func simBindingChatListNotice(context: AccountContext) -> Signal<SimChatListNotice?, NoError> {
    let engine = context.engine
    let notices = engine.data.subscribe(
        TelegramEngine.EngineData.Item.Notices.Notice(key: ApplicationSpecificNotice.simBindingSheetShownKey()),
        TelegramEngine.EngineData.Item.Notices.Notice(key: ApplicationSpecificNotice.simBindingNoticeDismissedKey())
    )
    |> map { sheetShown, dismissed -> (sheetShownAt: Int32?, dismissedAt: Int32?) in
        return (sheetShown?.get(ApplicationSpecificCounterNotice.self)?.value, dismissed?.get(ApplicationSpecificCounterNotice.self)?.value)
    }

    return combineLatest(
        engine.accountData.simBindState(),
        engine.accountData.simBindSwitches(),
        engine.accountData.simBindProgress(),
        notices
    )
    |> mapToSignal { state, switches, progress, notices -> Signal<SimChatListNotice?, NoError> in
        guard let state else {
            return .single(nil)
        }
        let capability = simBindingDeviceCapability(switches: switches, progress: progress)
        let actionable = simLimitedIsActionable(capability: capability, uiEnabled: switches.uiEnabled, role: simDeviceRole(bound: state.bound, primary: state.primary))
        let evaluate: (Int32) -> SimChatListNotice? = { now in
            return simChatListNotice(SimChatListNoticeInput(
                uiEnabled: switches.uiEnabled,
                canConfirm: capability.canConfirm,
                actionable: actionable,
                prompt: state.prompt,
                restricted: state.restricted,
                limited: state.limited,
                sheetLastShownAt: notices.sheetShownAt,
                dismissedAt: notices.dismissedAt,
                interval: switches.promptInterval,
                now: now
            ))
        }
        let now = Int32(Date().timeIntervalSince1970)
        let current = evaluate(now)
        if current == nil, state.prompt != nil, let dismissedAt = notices.dismissedAt {
            let remaining = Int64(dismissedAt) + Int64(switches.promptInterval) - Int64(now)
            if remaining > 0 {
                // Hidden until the interval since the close ends: look again then.
                return .single(nil)
                |> then(
                    Signal<SimChatListNotice?, NoError> { subscriber in
                        subscriber.putNext(evaluate(Int32(Date().timeIntervalSince1970)))
                        subscriber.putCompletion()
                        return EmptyDisposable
                    }
                    |> delay(Double(remaining) + 1.0, queue: Queue.mainQueue())
                )
            }
        }
        return .single(current)
    }
    |> distinctUntilChanged
}

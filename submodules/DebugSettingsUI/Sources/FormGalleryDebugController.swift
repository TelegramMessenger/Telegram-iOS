#if DEBUG
import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramPresentationData
import AccountContext
import UndoUI
import PresentationDataUtils
import ContextUI
import FormScreen

/// Every row kind and bar button of the form screen on one page, for checking a change to the form's look or behaviour
/// on a simulator without an account screen that uses it (Debug Settings ▸ Form Gallery, debug builds only). Its state
/// is local; no tap reaches the account.
private struct FormGalleryState: Equatable {
    var toggle = false
    var checked = 0
    var showsExtraSection = false
    var rowCount = 2
    var isSaving = false
    var usesOppositeTheme = false
    var asksFirst = true
    var withSubtitle = true
    var audience = "From Everyone"
    var showsInfo = true
    var stop = 1
    var threshold = 3
    var position: CGFloat = 0.5
    var dimmedEnabled = false
    var iconToggle = true
    var hasCustomStop = true
}

private final class FormGalleryContextReferenceContentSource: ContextReferenceContentSource {
    private let sourceView: UIView

    init(sourceView: UIView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds, insets: UIEdgeInsets(top: -4.0, left: 0.0, bottom: -4.0, right: 0.0))
    }
}

/// Also opened by `tg://debug/form_gallery` (`OpenUrl.swift`), for driving a simulator without taps on account screens.
public func formGalleryDebugController(context: AccountContext) -> ViewController {
    let statePromise = ValuePromise(FormGalleryState(), ignoreRepeated: true)
    let stateValue = Atomic(value: FormGalleryState())
    let updateState: ((inout FormGalleryState) -> Void) -> Void = { f in
        statePromise.set(stateValue.modify { state in
            var state = state
            f(&state)
            return state
        })
    }

    var dismissImpl: (() -> Void)?
    var toastImpl: ((String) -> Void)?
    var confirmTurningOffImpl: (() -> Void)?
    var openAudienceMenuImpl: (() -> Void)?

    let signal = combineLatest(context.sharedContext.presentationData, statePromise.get())
    |> map { appPresentationData, state -> FormScreenContent in
        // A screen may draw in a theme apart from the app's, as ItemList's could: the bar and the status bar follow it.
        var presentationData = appPresentationData
        if state.usesOppositeTheme {
            presentationData = presentationData.withUpdated(theme: presentationData.theme.overallDarkAppearance ? defaultPresentationTheme : defaultDarkColorPresentationTheme)
        }

        func row(_ id: String, _ kind: FormRowKind) -> FormRow {
            return FormRow(id: AnyHashable(id), tag: nil, kind: kind)
        }
        func action(_ title: String, _ style: FormAction.Style, icon: UIImage? = nil) -> FormRow {
            return row(title, .action(FormAction(title: title, style: style, icon: icon, action: {
                toastImpl?("\(title) tapped")
            })))
        }
        func checkbox(_ title: String, _ index: Int) -> FormRow {
            return row(title, .checkbox(FormCheckbox(title: title, isChecked: state.checked == index, action: {
                updateState { $0.checked = index }
            })))
        }

        var sections: [FormSection] = [
            FormSection(id: AnyHashable("rows"), header: "ROWS", footer: nil, rows: [
                row("disclosure", .disclosure(FormDisclosure(title: "Disclosure", value: "Value", icon: nil, titleIcon: nil, action: {}))),
                row("value", .disclosure(FormDisclosure(title: "Value Row", value: "Static", icon: nil, titleIcon: nil, action: nil))),
                row("detail", .disclosure(FormDisclosure(title: "Detail", value: "", detail: "A detail under the title, on as many lines as it needs, wrapping at the largest text size.", icon: PresentationResourcesSettings.support, titleIcon: nil, action: {}))),
                row("badge", .disclosure(FormDisclosure(title: "Badge", value: "Value", icon: nil, titleIcon: nil, titleBadge: "NEW", action: {
                    toastImpl?("Badge tapped")
                }))),
                // Auto-Download's media types while it is off: grey, the arrow kept, taps ignored. The switch enables it and
                // SLIDERS' dimmed slider in place.
                row("dimmedRow", .disclosure(FormDisclosure(title: "Dimmed Row", value: "Value", icon: nil, titleIcon: nil, isEnabled: state.dimmedEnabled, action: {
                    toastImpl?("Dimmed row tapped")
                }))),
                row("enableDimmed", .toggle(FormToggle(title: "Enable Dimmed Rows", isOn: state.dimmedEnabled, isEnabled: true, updated: { value in
                    updateState { $0.dimmedEnabled = value }
                }))),
                row("toggle", .toggle(FormToggle(title: "Toggle", isOn: state.toggle, isEnabled: true, updated: { value in
                    updateState { $0.toggle = value }
                }))),
                row("oppositeTheme", .toggle(FormToggle(title: "Opposite Theme", isOn: state.usesOppositeTheme, isEnabled: true, updated: { value in
                    updateState { $0.usesOppositeTheme = value }
                })))
            ]),
            FormSection(id: AnyHashable("actions"), header: "ACTIONS", footer: nil, rows: [
                action("Generic Action", .generic),
                action("Destructive Action", .destructive),
                action("Disabled Action", .disabled),
                action("Icon Action", .generic, icon: PresentationResourcesItemList.resetIcon(presentationData.theme)),
                action("Disabled Icon Action", .disabled, icon: PresentationResourcesItemList.resetIcon(presentationData.theme))
            ]),
            // An empty link target, as Notifications' footer link: it must still take taps.
            FormSection(id: AnyHashable("checks"), header: "CHECKS", footer: .markdown("Footer text with [a link]()."), rows: [
                checkbox("First", 0),
                checkbox("Second", 1),
                checkbox("Third", 2)
            ], footerLinkAction: { _ in
                toastImpl?("Link tapped")
            })
        ]

        var animationRows: [FormRow] = [
            row("showExtra", .toggle(FormToggle(title: "Show Extra Section", isOn: state.showsExtraSection, isEnabled: true, updated: { value in
                updateState { $0.showsExtraSection = value }
            })))
        ]
        for index in 0 ..< state.rowCount {
            animationRows.append(row("row\(index)", .disclosure(FormDisclosure(title: "Row \(index + 1)", value: "", icon: nil, titleIcon: nil, action: nil))))
        }
        animationRows.append(row("addRow", .action(FormAction(title: "Add Row", style: .generic, action: {
            updateState { $0.rowCount += 1 }
        }))))
        animationRows.append(row("removeRow", .action(FormAction(title: "Remove Row", style: state.rowCount == 0 ? .disabled : .generic, action: {
            updateState { $0.rowCount = max(0, $0.rowCount - 1) }
        }))))
        sections.append(FormSection(id: AnyHashable("animation"), header: "ANIMATION", footer: nil, rows: animationRows))

        // The switch's variants: one that asks before it turns off (Data Settings' Suggest Frequent Contacts), a locked
        // one (Archive's Automatically Archive), one with a subtitle and a menu on its row (Reactions' categories), and a
        // disabled asking one (Passcode Lock's wallet rows), whose action must never run.
        sections.append(FormSection(id: AnyHashable("switches"), header: "SWITCHES", footer: .plain("Asks First asks before it turns off; With Subtitle's row opens a menu."), rows: [
            row("asksFirst", .toggle(FormToggle(title: "Asks First", isOn: state.asksFirst, isEnabled: true, mode: state.asksFirst ? .asksFirst : .regular, updated: { value in
                if value {
                    updateState { $0.asksFirst = true }
                } else {
                    confirmTurningOffImpl?()
                }
            }))),
            row("locked", .toggle(FormToggle(title: "Locked", isOn: false, isEnabled: true, mode: .locked, updated: { _ in
                toastImpl?("Locked switch flipped")
            }, activatedWhileLocked: {
                toastImpl?("Locked")
            }))),
            FormRow(id: AnyHashable("withSubtitle"), tag: AnyHashable("withSubtitle"), kind: .toggle(FormToggle(title: "With Subtitle", isOn: state.withSubtitle, isEnabled: true, subtitle: state.withSubtitle ? state.audience : nil, updated: { value in
                updateState { $0.withSubtitle = value }
            }, action: {
                openAudienceMenuImpl?()
            }))),
            row("disabledAsking", .toggle(FormToggle(title: "Disabled Asking", isOn: true, isEnabled: false, mode: .asksFirst, updated: { _ in
                toastImpl?("Disabled Asking ran")
            }))),
            // Power Saving's rows: an icon and a detail on as many lines as it needs, and a disabled switch whose row (the
            // switch included) tells why it is off.
            row("iconDetail", .toggle(FormToggle(title: "Icon and Detail", isOn: state.iconToggle, isEnabled: true, icon: PresentationResourcesSettings.videos, detail: "A detail under the title, in the secondary colour. It wraps on as many lines as it needs.", updated: { value in
                updateState { $0.iconToggle = value }
            }))),
            row("disabledTaps", .toggle(FormToggle(title: "Disabled, Reports Taps", isOn: false, isEnabled: false, updated: { _ in
                toastImpl?("Disabled switch flipped")
            }, activatedWhileDisabled: {
                toastImpl?("Disabled switch tapped")
            })))
        ]))

        // The slider row: stops with marks (Auto-Download's data usage), 21 unmarked stops with a title (Power Saving's
        // threshold), a continuous one (Auto-Download's size limit) and a disabled one, whose closure must never run.
        // "Custom Stop" adds and removes the first one's last stop in place, as Auto-Download's data usage gains its
        // Custom stop when a category is customised: its ticks must follow.
        let thresholdTitle: String
        if state.threshold == 0 {
            thresholdTitle = "Always Off"
        } else if state.threshold == 20 {
            thresholdTitle = "Always On"
        } else {
            thresholdTitle = "When Below \(state.threshold * 5)%"
        }
        let usageLabels = ["Low", "Medium", "High", "Custom"]
        sections.append(FormSection(id: AnyHashable("sliders"), header: "SLIDERS", footer: .plain("The sliders change local state only."), rows: [
            row("stops", .slider(FormSlider(content: .stops(labels: state.hasCustomStop ? usageLabels : Array(usageLabels.prefix(3)), selectedIndex: state.stop, markPositions: true), title: nil, accessibilityLabel: "Stops", updated: { value in
                if case let .stop(index) = value {
                    updateState { $0.stop = index }
                }
            }))),
            row("titled", .slider(FormSlider(content: .stops(labels: ["Off"] + Array(repeating: "", count: 19) + ["On"], selectedIndex: state.threshold, markPositions: false), title: thresholdTitle, accessibilityLabel: "Titled Stops", updated: { value in
                if case let .stop(index) = value {
                    updateState { $0.threshold = index }
                }
            }))),
            row("continuous", .slider(FormSlider(content: .continuous(position: state.position, lowerBoundLabel: "512 KB", upperBoundLabel: "1.5 GB"), title: "Up to \(Int(state.position * 100.0))%", accessibilityLabel: "Continuous", updated: { value in
                if case let .position(position) = value {
                    updateState { $0.position = position }
                }
            }))),
            row("dimmed", .slider(FormSlider(content: .stops(labels: usageLabels, selectedIndex: 2, markPositions: true), title: nil, isEnabled: state.dimmedEnabled, accessibilityLabel: "Dimmed Slider", updated: { _ in
                toastImpl?("Dimmed slider moved")
            }))),
            row("customStop", .toggle(FormToggle(title: "Custom Stop", isOn: state.hasCustomStop, isEnabled: true, updated: { value in
                updateState { state in
                    state.hasCustomStop = value
                    if !value {
                        state.stop = min(state.stop, 2)
                    }
                }
            })))
        ]))

        // The info card (Notifications' permission warning): its close removes it, the action below brings it back.
        var infoRows: [FormRow] = []
        if state.showsInfo {
            infoRows.append(row("info", .info(FormInfo(title: "Notifications Are Off", text: "A card with a close button, as Notifications' permission warning.", close: FormInfo.Close(accessibilityLabel: "Close", action: {
                updateState { $0.showsInfo = false }
            })))))
        }
        infoRows.append(row("showInfo", .action(FormAction(title: "Show Info Card", style: state.showsInfo ? .disabled : .generic, action: {
            updateState { $0.showsInfo = true }
        }))))
        sections.append(FormSection(id: AnyHashable("info"), header: "INFO", footer: nil, rows: infoRows))

        if state.showsExtraSection {
            sections.append(FormSection(id: AnyHashable("extra"), header: "EXTRA", footer: .plain("The extra section's footer."), rows: [
                row("extra1", .disclosure(FormDisclosure(title: "Extra One", value: "1", icon: nil, titleIcon: nil, action: {}))),
                row("extra2", .disclosure(FormDisclosure(title: "Extra Two", value: "2", icon: nil, titleIcon: nil, action: {})))
            ]))
        }

        let rightButton: FormBarButton
        if state.isSaving {
            rightButton = .activity
        } else {
            rightButton = FormBarButton(content: .done, style: .bold, action: {
                updateState { $0.isSaving = true }
                Queue.mainQueue().after(1.5) {
                    updateState { $0.isSaving = false }
                }
            })
        }

        return FormScreenContent(
            presentationData: presentationData,
            title: "Form Gallery",
            backTitle: presentationData.strings.Common_Back,
            leftButton: FormBarButton(content: .close, style: .regular, action: {
                dismissImpl?()
            }),
            rightButton: rightButton,
            animateChanges: true,
            sections: sections
        )
    }

    let controller = FormScreen(context: context, content: signal)
    dismissImpl = { [weak controller] in
        controller?.dismiss()
    }
    toastImpl = { [weak controller] text in
        guard let controller else {
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        controller.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: text, timeout: nil, customUndoText: nil), action: { _ in
            return false
        }), in: .current)
    }
    confirmTurningOffImpl = { [weak controller] in
        guard let controller else {
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        controller.present(textAlertController(context: context, title: nil, text: "Turn Asks First off?", actions: [
            TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
            TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {
                updateState { $0.asksFirst = false }
            })
        ]), in: .window(.root))
    }
    openAudienceMenuImpl = { [weak controller] in
        guard let controller, let sourceView = controller.rowValueView(tag: AnyHashable("withSubtitle")) else {
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let items: [ContextMenuItem] = ["From Everyone", "From My Contacts"].map { audience in
            return .action(ContextMenuActionItem(text: audience, icon: { _ in
                return nil
            }, action: { _, f in
                f(.default)
                updateState { $0.audience = audience }
            }))
        }
        let menu = makeContextController(
            presentationData: presentationData,
            source: .reference(FormGalleryContextReferenceContentSource(sourceView: sourceView)),
            items: .single(ContextController.Items(content: .list(items))),
            gesture: nil
        )
        controller.setRowHasContextMenu(tag: AnyHashable("withSubtitle"), true)
        menu.dismissed = { [weak controller] in
            controller?.setRowHasContextMenu(tag: AnyHashable("withSubtitle"), false)
        }
        controller.presentInGlobalOverlay(menu, with: nil)
    }
    return controller
}
#endif

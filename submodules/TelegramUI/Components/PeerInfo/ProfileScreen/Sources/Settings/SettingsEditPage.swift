import Foundation
import UIKit
import Display
import ComponentFlow
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import TextFormat
import PeerInfoData
import ProfileModel

/// Settings' edit page (today's `settingsEditingItems`, `PeerInfoSettingsItems.swift:372-574`): the names (with the photo
/// button over them) and their help comment, My Profile's sections (`profileMyProfileEditSections`, the builders shared
/// with profile v2's My Profile in `ProfileMyProfileEditPage`), Add Another Account with its Premium-aware comment, and
/// Log Out. Entered inline from the bar's Edit; Cancel drops the drafts, Done saves through `saveMyProfile`.
struct SettingsEditViews {
    var photoButton: ProfileEditPhotoButton?
    var fields: ProfileEditFieldsView?
    var nameHelp: ProfileCommentFooterView?
    var noteCard: ProfileEditCardView?
    var cards: [String: ProfileInfoCardView] = [:]
    var comments: [String: ProfileCommentFooterView] = [:]
    var rowContents: [String: ProfileInfoRowCustomContent] = [:]
    var rowsById: [String: ProfileEditRow] = [:]
    /// What the focused field's visibility last saw (`keepFocusedEditFieldVisible`).
    var focusKey: ObjectIdentifier?
    var keyboardInset: CGFloat = 0.0
    var noteHeight: CGFloat = 0.0

    var allViews: [UIView] {
        var views: [UIView] = []
        if let photoButton {
            views.append(photoButton)
        }
        if let fields {
            views.append(fields)
        }
        if let nameHelp {
            views.append(nameHelp)
        }
        if let noteCard {
            views.append(noteCard)
        }
        views.append(contentsOf: Array(self.cards.values) as [UIView])
        views.append(contentsOf: Array(self.comments.values) as [UIView])
        return views
    }
}

/// Today's centred action items (Add Another Account, Log Out: `PeerInfoScreenActionItem(alignment: .center)`).
final class SettingsCenteredActionRowContent: ProfileInfoRowCustomContent {
    struct State: Equatable {
        var title: String
        var color: UIColor
        var fontSize: CGFloat
    }

    var state: State?
    private let titleLabel = ProfileTintText()

    override init() {
        super.init()
        self.view.addSubview(self.titleLabel)
    }

    override func measure(width: CGFloat, transition: ComponentTransition) -> CGFloat {
        guard let state = self.state else {
            return 0.0
        }
        let font = Font.regular(state.fontSize)
        let height = profileActionRowHeight(lineHeight: font.lineHeight, defaultLineHeight: Font.regular(17.0).lineHeight)
        let text = NSAttributedString(string: state.title, font: font, textColor: state.color)
        let maxWidth = max(1.0, width - ProfileInfoCardView.horizontalInset * 2.0)
        self.titleLabel.update(text: text, color: state.color, transition: transition, maxWidth: maxWidth)
        let size = ProfileTintText.labelSize(text, width: maxWidth)
        self.titleLabel.frame = CGRect(x: floor((width - ceil(size.width)) / 2.0), y: floor((height - ceil(size.height)) / 2.0), width: ceil(size.width), height: ceil(size.height))
        return height
    }
}

extension SettingsScreenComponent.View {
    static func editRowId(_ row: ProfileEditRow) -> String {
        return "settings_edit_\(ProfileScreenComponent.View.editRowId(row))"
    }

    /// Lays the edit page out from `nameTop` (the name's rest place) and returns its bottom.
    func layOutEditing(component: SettingsScreenComponent, data: PeerInfoScreenData, session: ProfileEditSession, theme: PresentationTheme, strings: PresentationStrings, nameTop: CGFloat, bandMinX: CGFloat, cardWidth: CGFloat, cardColors: ProfileInfoCardView.Colors, cardBackground: @escaping (CGFloat, CGFloat) -> UIColor, isColored: Bool, transition: ComponentTransition) -> CGFloat {
        let context = component.context
        let presentationData = component.presentationData
        let cardMinX = bandMinX + ProfileHeaderMetrics.cardHorizontalInset
        let placeholderColor = isColored ? cardColors.label : theme.list.itemPlaceholderTextColor
        let fontSize = presentationData.listsFontSize.itemListBaseFontSize
        let commentColor = isColored ? cardColors.label : theme.list.freeTextColor
        let commentFontSize = presentationData.listsFontSize.itemListBaseHeaderFontSize
        let rowsContext = ProfileBotRowsContext(context: context, theme: theme, strings: strings, colors: cardColors, fontSize: fontSize, commentColor: commentColor, commentFontSize: commentFontSize, botName: "")
        let contentView = self.core.pageContentView
        let pocketView = self.core.pocketView

        func comment(_ key: String, text: String, top: CGFloat, onLink: ((String) -> Void)?) -> CGFloat {
            let view = self.edit.comments[key] ?? {
                let view = ProfileCommentFooterView()
                contentView.insertSubview(view, belowSubview: pocketView)
                self.edit.comments[key] = view
                return view
            }()
            view.onLink = onLink
            guard case let .comment(attributed, _) = ProfileScreenComponent.botCommentText(text, rowsContext: rowsContext) else {
                return top
            }
            let height = view.update(text: attributed, icon: nil, width: cardWidth, context: context, theme: theme, color: commentColor, linkColor: cardColors.accentAction, linkHighlightColor: cardColors.linkHighlight, transition: .immediate)
            transition.setFrame(view: view, frame: CGRect(x: cardMinX, y: top, width: cardWidth, height: height))
            return top + height
        }

        // The photo button at the name's place (today's "Set New Photo" / "Set Photo"), the names under it.
        let photoButton = self.edit.photoButton ?? {
            let button = ProfileEditPhotoButton()
            button.onTap = { [weak self] in
                guard let self else {
                    return
                }
                // Today's (PIS:1679-1712): "Cancel upload?" while a photo uploads, else the photo setup.
                if self.core.avatarUpload?.mode.showsUploadOnAvatar == true {
                    self.controller?.profileAvatarSetup?.confirmCancelUpload()
                } else {
                    self.controller?.openSettings(.avatar)
                }
            }
            contentView.insertSubview(button, belowSubview: pocketView)
            self.edit.photoButton = button
            return button
        }()
        let hasPhoto = data.peer?.smallProfileImage != nil
        let buttonFrame = CGRect(x: cardMinX, y: nameTop, width: cardWidth, height: ProfileEditPhotoButton.height)
        photoButton.frame = buttonFrame
        photoButton.update(title: hasPhoto ? strings.Settings_ChangePhoto : strings.Settings_SetPhoto, color: cardColors.accentAction, fontSize: 17.0, size: buttonFrame.size)
        let fieldsTop = buttonFrame.maxY

        var fieldsTransition = transition
        let fieldsView: ProfileEditFieldsView
        if let current = self.edit.fields {
            fieldsView = current
        } else {
            fieldsTransition = .immediate
            fieldsView = ProfileEditFieldsView()
            fieldsView.onChange = { [weak self] first, last in
                self?.editSession?.firstName = first
                self?.editSession?.lastName = last
            }
            fieldsView.onFocus = { [weak self] _ in
                guard let self else {
                    return
                }
                self.keepFocusedEditFieldVisible(force: true, navigationHeight: self.navigationHeight, transition: ComponentTransition(animation: .curve(duration: 0.4, curve: .spring)))
            }
            contentView.insertSubview(fieldsView, belowSubview: pocketView)
            self.edit.fields = fieldsView
        }
        let fieldsHeight = fieldsView.update(firstName: session.firstName, lastName: session.lastName, theme: theme, strings: strings, fontSize: fontSize, colors: cardColors, placeholderColor: placeholderColor, background: { cardBackground(fieldsTop, $0) }, isEnabled: true, width: cardWidth, transition: fieldsTransition)
        fieldsTransition.setFrame(view: fieldsView, frame: CGRect(x: cardMinX, y: fieldsTop, width: cardWidth, height: fieldsHeight))
        var bottom = fieldsTop + fieldsHeight

        // Today's name help (`EditProfile_NameAndPhotoOrVideoHelp`).
        var usedComments = Set<String>()
        usedComments.insert("nameHelp")
        bottom = comment("nameHelp", text: strings.EditProfile_NameAndPhotoOrVideoHelp, top: bottom, onLink: nil)

        let facts = ProfileMyProfileEditPage.facts(data: data, context: context, session: session, personalChannels: self.controller?.personalChannels, strings: strings)
        var sections = profileMyProfileEditSections(facts)
        // Settings' own (spec §4.9): Add Another Account, then Log Out.
        sections.append([])
        var usedCards = Set<String>()
        var usedContents = Set<String>()
        var rowsById: [String: ProfileEditRow] = [:]
        var hasNote = false
        let cachedUserData = data.cachedData as? CachedUserData
        let currentNote = chatInputStateStringWithAppliedEntities(cachedUserData?.note?.text ?? "", entities: cachedUserData?.note?.entities ?? [])

        func card(_ key: String, rows: [ProfileInfoCardView.Row], top: CGFloat) -> CGRect {
            usedCards.insert(key)
            var cardTransition = transition
            let cardView: ProfileInfoCardView
            if let current = self.edit.cards[key] {
                cardView = current
            } else {
                cardTransition = .immediate
                cardView = ProfileInfoCardView()
                cardView.onTap = { [weak self] id, view in
                    self?.editRowTapped(id, view: view)
                }
                contentView.insertSubview(cardView, belowSubview: pocketView)
                self.edit.cards[key] = cardView
            }
            let heights = cardView.measure(rows: rows, width: cardWidth, context: context, theme: theme, colors: cardColors, transition: cardTransition)
            let frame = CGRect(x: cardMinX, y: top, width: cardWidth, height: heights.reduce(0.0, +))
            cardTransition.setFrame(view: cardView, frame: frame)
            cardView.update(size: frame.size, background: { cardBackground(frame.minY, $0) }, colors: cardColors, transition: cardTransition)
            return frame
        }

        for section in sections {
            let minY = bottom + ProfileHeaderMetrics.cardSpacing
            if section.contains(.note) {
                hasNote = true
                var cardTransition = transition
                let cardView: ProfileEditCardView
                if let current = self.edit.noteCard {
                    cardView = current
                } else {
                    cardTransition = .immediate
                    cardView = ProfileEditCardView()
                    cardView.onNoteChange = { [weak self] note in
                        self?.editSession?.about = note.string
                    }
                    cardView.onNoteAdopted = { [weak self] note in
                        self?.editSession?.adoptNote(note)
                    }
                    cardView.onLayoutRequest = { [weak self] transition in
                        guard let self, !self.isLayingOutEditing else {
                            return
                        }
                        self.state?.updated(transition: transition)
                    }
                    contentView.insertSubview(cardView, belowSubview: pocketView)
                    self.edit.noteCard = cardView
                }
                let size = cardView.update(context: context, theme: theme, strings: strings, note: currentNote, field: .bio(initial: session.about, limit: Int(context.userLimits.maxAboutLength)), colors: cardColors, placeholderColor: placeholderColor, comment: "", commentColor: commentColor, commentFontSize: commentFontSize, background: { cardBackground(minY, $0) }, width: cardWidth, transition: cardTransition)
                cardTransition.setFrame(view: cardView, frame: CGRect(x: cardMinX, y: minY, width: cardWidth, height: size.height))
                bottom = minY + cardView.cardHeight
                if section.contains(.myProfileBioPrivacy), let text = ProfileMyProfileEditPage.commentText(.myProfileBioPrivacy, facts: facts, strings: strings) {
                    usedComments.insert("bioPrivacy")
                    bottom = comment("bioPrivacy", text: text, top: bottom, onLink: { [weak self] _ in
                        self?.controller?.openBioPrivacy()
                    })
                }
                continue
            }
            if section.isEmpty {
                // Add Another Account and its comment (Premium-aware, today's), then Log Out.
                var hasPremiumAccounts = false
                if data.peer?.isPremium == true && !context.account.testingEnvironment {
                    hasPremiumAccounts = true
                }
                for (accountContext, peer, _) in data.globalSettings?.accountsAndPeers ?? [] where !accountContext.account.testingEnvironment && peer.isPremium {
                    hasPremiumAccounts = true
                    break
                }
                let addRow = self.centeredActionRow("settings_edit_addAccount", title: strings.Settings_AddAnotherAccount, color: cardColors.accentAction, fontSize: fontSize)
                usedContents.insert(addRow.id)
                let addFrame = card("addAccount", rows: [addRow], top: minY)
                usedComments.insert("addAccountHelp")
                bottom = comment("addAccountHelp", text: hasPremiumAccounts ? strings.Settings_AddAnotherAccount_PremiumHelp : strings.Settings_AddAnotherAccount_Help, top: addFrame.maxY, onLink: nil)
                let logoutRow = self.centeredActionRow("settings_edit_logout", title: strings.Settings_Logout, color: cardColors.destructiveAction, fontSize: fontSize)
                usedContents.insert(logoutRow.id)
                let logoutFrame = card("logout", rows: [logoutRow], top: bottom + ProfileHeaderMetrics.cardSpacing)
                bottom = logoutFrame.maxY
                continue
            }
            var rows: [ProfileInfoCardView.Row] = []
            for row in section {
                let id = SettingsScreenComponent.View.editRowId(row)
                if let actionRow = ProfileScreenComponent.View.editActionRow(row, strings: strings, colors: cardColors, fontSize: fontSize, compactName: "", resetIcon: nil) {
                    var actionRow = actionRow
                    actionRow.id = id
                    rowsById[id] = row
                    rows.append(actionRow)
                } else if let cardRow = ProfileMyProfileEditPage.row(row, id: id, data: data, context: context, presentationData: presentationData, session: session, rowsContext: rowsContext, contents: &self.edit.rowContents, onBirthday: { [weak self] value in
                    guard let self, let form = self.editSession?.myProfile else {
                        return
                    }
                    form.birthday = .some(value)
                    self.state?.updated(transition: .immediate)
                }) {
                    usedContents.insert(id)
                    rowsById[id] = row
                    rows.append(cardRow)
                }
            }
            if rows.isEmpty {
                continue
            }
            let key = rows.map(\.id).joined(separator: ",")
            let frame = card(key, rows: rows, top: minY)
            bottom = frame.maxY
            if let commentRow = section.first(where: { $0 == .myProfileBirthdayPrivacy || $0 == .myProfileChatAutomationInfo }), let text = ProfileMyProfileEditPage.commentText(commentRow, facts: facts, strings: strings) {
                usedComments.insert(key)
                bottom = comment(key, text: text, top: frame.maxY, onLink: commentRow == .myProfileBirthdayPrivacy ? { [weak self] _ in
                    self?.controller?.openBirthdayPrivacy()
                } : nil)
            }
        }
        self.edit.rowsById = rowsById
        for (key, view) in self.edit.cards where !usedCards.contains(key) {
            view.removeFromSuperview()
            self.edit.cards[key] = nil
        }
        for (key, view) in self.edit.comments where !usedComments.contains(key) {
            view.removeFromSuperview()
            self.edit.comments[key] = nil
        }
        self.edit.rowContents = self.edit.rowContents.filter { usedContents.contains($0.key) }
        if !hasNote, let view = self.edit.noteCard {
            self.edit.noteCard = nil
            view.removeFromSuperview()
        }
        return bottom
    }

    private func centeredActionRow(_ id: String, title: String, color: UIColor, fontSize: CGFloat) -> ProfileInfoCardView.Row {
        let content = (self.edit.rowContents[id] as? SettingsCenteredActionRowContent) ?? SettingsCenteredActionRowContent()
        self.edit.rowContents[id] = content
        content.state = SettingsCenteredActionRowContent.State(title: title, color: color, fontSize: fontSize)
        return ProfileInfoCardView.Row(id: id, label: "", value: NSAttributedString(), hasTap: true, hasMenu: false, accessibilityLabel: title, custom: content)
    }

    /// Keeps the focused field and 16 pt around it between the bar and the keyboard (as the profile's, `profileEditFocusOffset`):
    /// on a new focus, a keyboard height or a bio that grew or shrank (or at once with `force`).
    func keepFocusedEditFieldVisible(force: Bool, navigationHeight: CGFloat, transition: ComponentTransition) {
        guard self.isEditing else {
            return
        }
        let field = self.edit.fields?.focusedField ?? self.edit.noteCard?.focusedField
        let focusKey = field.map(ObjectIdentifier.init)
        let scroller = self.core.pageScroller
        let keyboardInset = scroller.bottomInset
        let noteHeight = self.edit.noteCard?.cardHeight ?? 0.0
        let changed = force || focusKey != self.edit.focusKey || keyboardInset != self.edit.keyboardInset || noteHeight != self.edit.noteHeight
        self.edit.focusKey = focusKey
        self.edit.keyboardInset = keyboardInset
        self.edit.noteHeight = noteHeight
        guard changed, let field else {
            return
        }
        let frame = field.convert(field.bounds, to: scroller.contentView)
        let viewportHeight = scroller.bounds.height
        let maxOffset = scroller.contentHeight + keyboardInset - viewportHeight
        if let target = profileEditFocusOffset(offset: scroller.offset, fieldMinY: frame.minY, fieldMaxY: frame.maxY, viewportHeight: viewportHeight, topInset: navigationHeight, keyboardHeight: keyboardInset, margin: 16.0, maxOffset: maxOffset) {
            self.core.setEditOffset(target, transition: transition)
        }
    }

    func removeEditViews() {
        for view in self.edit.allViews {
            view.removeFromSuperview()
        }
        self.edit = SettingsEditViews()
    }

    /// An edit row's tap: the birthday's picker and Remove change the drafts; the others open today's screens.
    func editRowTapped(_ id: String, view: UIView) {
        guard self.isEditing, let controller = self.controller else {
            return
        }
        switch id {
        case "settings_edit_addAccount":
            controller.openSettings(.addAccount)
            return
        case "settings_edit_logout":
            controller.openSettings(.logout)
            return
        default:
            break
        }
        guard let row = self.edit.rowsById[id], let action = profileMyProfileEditRowAction(row) else {
            return
        }
        switch action {
        case .toggleBirthdayEditing:
            if let form = self.editSession?.myProfile {
                form.isEditingBirthday.toggle()
                // Today's opens an empty birthday on 1 January (PIS:745-761).
                if form.isEditingBirthday && form.currentBirthday == nil {
                    form.birthday = .some(TelegramBirthday(day: 1, month: 1, year: nil))
                }
                self.state?.updated(transition: .spring(duration: 0.4))
            }
        case .removeBirthday:
            if let form = self.editSession?.myProfile {
                form.birthday = .some(nil)
                form.isEditingBirthday = false
                self.state?.updated(transition: .spring(duration: 0.4))
            }
        case .editPhoneNumber:
            controller.openSettings(.phoneNumber)
        case .editUsername:
            controller.openSettings(.username)
        case .openUserAppearance:
            controller.openUserAppearance()
        case .openPersonalChannelSetup:
            controller.openPersonalChannelSetup()
        case .openChatAutomation:
            controller.openChatAutomation()
        default:
            break
        }
    }

    /// Today's `activateEdit` for Settings: the keyboard down, an expanded photo collapsed, the page at its top, the tab bar
    /// hidden, the edit layout, then the content's cross-dissolve. `opensBirthday`: the birthday's picker open (today's
    /// `openBirthdaySetup`).
    func beginEditing(opensBirthday: Bool = false) {
        if self.isEditing {
            // Already editing (the birthday privacy screen's "add birthday" link): the picker opens in place.
            if opensBirthday, let form = self.editSession?.myProfile, !form.isEditingBirthday {
                form.isEditingBirthday = true
                if form.currentBirthday == nil {
                    form.birthday = .some(TelegramBirthday(day: 1, month: 1, year: nil))
                }
                self.state?.updated(transition: .spring(duration: 0.4))
            }
            return
        }
        guard let snapshot = self.core.snapshot, let data = self.component?.data else {
            return
        }
        self.controller?.view.endEditing(true)
        (self.controller?.parent as? TabBarController)?.updateIsTabBarHidden(true, transition: .animated(duration: 0.3, curve: .linear))
        // From the photo's collapse on, as the profile's: the bar fades from the glass over the photo.
        self.isSwitchingEditMode = true
        if self.core.isPhotoExpanded || abs(self.core.motion.value(.expand)) > 0.0005 {
            self.core.collapsePhoto(animated: false)
        }
        self.core.pageScroller.haltMotion()
        let previousOffset = self.core.pageScroller.offset
        let previousPocketAlpha = self.core.pocketView.alpha
        let previousPocketLift = self.core.shownPocketLift
        let previousHeaderColorPresence = self.core.shownHeaderColorPresence
        let before = self.editSwitchSnapshots()
        self.core.pageScroller.setOffset(0.0)
        let cachedUserData = data.cachedData as? CachedUserData
        var birthday = cachedUserData?.birthday
        #if DEBUG
        if settingsV2DebugNoBirthday {
            birthday = nil
        }
        #endif
        let session = ProfileEditSession(myProfileFirstName: snapshot.firstName, lastName: snapshot.lastName, about: cachedUserData?.about, birthday: birthday, isEditingBirthday: opensBirthday)
        // Today's: the picker opens on 1 January for an account without a birthday (PIS:746-757).
        if opensBirthday, let form = session.myProfile, form.currentBirthday == nil {
            form.birthday = .some(TelegramBirthday(day: 1, month: 1, year: nil))
        }
        self.editSession = session
        self.isEditing = true
        self.state?.updated(transition: .immediate)
        self.isSwitchingEditMode = false
        self.crossDissolve(before: before)
        self.core.animateEditSwitchScroll(from: previousOffset, pocketAlpha: previousPocketAlpha, pocketLift: previousPocketLift)
        self.core.animateEditSwitchHeaderColor(from: previousHeaderColorPresence)
    }

    /// Cancel, or Done once saved: the drafts dropped, the rest layout at the top, the dissolve back, the tab bar back.
    func endEditing() {
        guard self.isEditing else {
            return
        }
        self.controller?.view.endEditing(true)
        let before = self.editSwitchSnapshots()
        self.isEditing = false
        self.editSession = nil
        self.removeEditViews()
        self.core.pageScroller.haltMotion()
        let previousOffset = self.core.pageScroller.offset
        let previousPocketAlpha = self.core.pocketView.alpha
        let previousPocketLift = self.core.shownPocketLift
        let previousHeaderColorPresence = self.core.shownHeaderColorPresence
        self.core.pageScroller.setOffset(0.0)
        self.isSwitchingEditMode = true
        self.state?.updated(transition: .immediate)
        self.isSwitchingEditMode = false
        self.crossDissolve(before: before)
        self.core.animateEditSwitchScroll(from: previousOffset, pocketAlpha: previousPocketAlpha, pocketLift: previousPocketLift)
        self.core.animateEditSwitchHeaderColor(from: previousHeaderColorPresence)
        (self.controller?.parent as? TabBarController)?.updateIsTabBarHidden(false, transition: .animated(duration: 0.3, curve: .linear))
    }

    /// Done: today's My Profile save (`saveMyProfile`): an empty first name or a bio over the limit shakes and stays.
    func saveEditing() {
        guard self.isEditing, let session = self.editSession, let component = self.component else {
            return
        }
        #if DEBUG
        if settingsV2DebugNoBirthday {
            NSLog("SETTINGS-V2 fake no birthday: Done saves nothing")
            self.endEditing()
            return
        }
        #endif
        session.saveMyProfile(context: component.context, present: { [weak self] controller in
            self?.controller?.present(controller, in: .window(.root))
        }, completion: { [weak self, weak session] outcome in
            guard let self, let session, self.editSession === session else {
                return
            }
            switch outcome {
            case .leave:
                self.endEditing()
            case .invalidBio:
                self.hapticFeedback.error()
                self.edit.noteCard?.shakeField()
            case .invalidName:
                self.hapticFeedback.error()
                self.edit.fields?.shakeFirstName()
            }
        })
    }

    /// The page's shown children before a switch, with snapshots (as the profile's `editSwitchState`).
    private func editSwitchSnapshots() -> [(view: UIView, snapshot: UIView)] {
        var children: [(view: UIView, snapshot: UIView)] = []
        for view in self.core.pageContentView.subviews where !view.isHidden && view.alpha > 0.0 && view !== self.core.pocketView {
            if let snapshot = view.snapshotView(afterScreenUpdates: false) {
                snapshot.frame = view.frame
                snapshot.isUserInteractionEnabled = false
                children.append((view, snapshot))
            }
        }
        return children
    }

    /// The switch's cross-dissolve (as the profile's `crossDissolveContent`, without glass hosts: Settings has none): a
    /// child still shown dissolves, a new one fades in, one hidden or removed leaves through its snapshot.
    private func crossDissolve(before: [(view: UIView, snapshot: UIView)]) {
        let duration = ProfilePageCore.editSwitchDuration
        for subview in self.core.pageContentView.subviews where subview !== self.core.pocketView {
            let isShown = !subview.isHidden && subview.alpha > 0.0
            let wasShown = before.contains(where: { $0.view === subview })
            if isShown && wasShown {
                UIView.transition(with: subview, duration: duration, options: [.transitionCrossDissolve], animations: {
                }, completion: nil)
            } else if isShown {
                subview.layer.animateAlpha(from: 0.0, to: subview.alpha, duration: duration)
            }
        }
        for (view, snapshot) in before where view.superview !== self.core.pageContentView || view.isHidden || view.alpha <= 0.0 {
            self.core.pageContentView.insertSubview(snapshot, belowSubview: self.core.pocketView)
            snapshot.layer.animateAlpha(from: 1.0, to: 0.0, duration: duration, removeOnCompletion: false, completion: { [weak snapshot] _ in
                snapshot?.removeFromSuperview()
            })
        }
    }
}

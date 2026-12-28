import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import AccountContext
import TextFieldComponent
import ProfileModel

/// The note's card in edit mode (slice 3a; today's `PeerInfoScreenNoteListItem` and its comment): today's note field,
/// growing the card as it grows, and "Notes are only visible to you." under the card in the comment style (the
/// verification footer's). Made for one edit session and dropped with it, so nothing typed outlives a Cancel.
final class ProfileEditCardView: UIView {
    /// What the card's field edits: the contact's note, or a description — an own bot's (slice 4b) or a group's (slice
    /// 5c): plain text, today's 255 cap and "Description" placeholder, no comment, starting from `initial` and never
    /// replaced by the data.
    enum Field: Equatable {
        case note
        case description(initial: String)
        /// My Profile's bio (slice 7b): plain text from `initial`, today's placeholder and counter against `limit`.
        case bio(initial: String, limit: Int)
    }

    /// The note's draft after every change (today's `updateNote`).
    var onNoteChange: ((NSAttributedString) -> Void)?
    /// The field changed its height or its focus: the page lays out again.
    var onLayoutRequest: ((ComponentTransition) -> Void)?
    /// The field took the data's note (on its first layout, or a changed one).
    var onNoteAdopted: ((NSAttributedString) -> Void)?

    private let backgroundLayer = CAGradientLayer()
    private let noteField = ComponentView<Empty>()
    private let noteState = TextFieldComponent.ExternalState()
    private let componentState = EmptyComponentState()
    private let commentLabel = UILabel()
    /// The bio's remaining count (slice 7b).
    private let counterLabel = UILabel()
    /// The note the field last took from the data.
    private var appliedNote: NSAttributedString?
    private(set) var cardHeight: CGFloat = 0.0

    /// Today's metrics: the field 7 pt from the card's top, the card 12 pt taller than the field.
    static let fieldTop: CGFloat = 7.0
    static let fieldVerticalPadding: CGFloat = 12.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.layer.addSublayer(self.backgroundLayer)
        self.backgroundLayer.cornerCurve = .continuous
        self.backgroundLayer.cornerRadius = ProfileInfoCardView.cornerRadius
        self.backgroundLayer.masksToBounds = true
        self.commentLabel.numberOfLines = 0
        self.addSubview(self.commentLabel)
        self.counterLabel.isHidden = true
        self.addSubview(self.counterLabel)
        self.componentState._updated = { [weak self] transition, _ in
            self?.onLayoutRequest?(transition)
        }
        self.noteField.parentState = self.componentState
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The note field's view while it has the focus.
    var focusedField: UIView? {
        return self.noteState.isEditing ? self.noteField.view : nil
    }

    /// The note field's frame, in this view's coordinates.
    var noteFieldFrame: CGRect {
        return self.noteField.view?.frame ?? .zero
    }

    /// An over-limit description on Done (slice 4b).
    func shakeField() {
        self.noteField.view?.layer.addShakeAnimation()
    }

    func focusNote() {
        (self.noteField.view as? TextFieldComponent.View)?.activateInput()
    }

    /// Lays the card and its comment out `width` wide and returns their size. `note` is the data's note now: the field
    /// takes it on its first layout and whenever it changes, as today's (`profileNoteTakesUpdate`).
    func update(context: AccountContext, theme: PresentationTheme, strings: PresentationStrings, note: NSAttributedString, field: Field = .note, colors: ProfileInfoCardView.Colors, placeholderColor: UIColor, comment: String, commentColor: UIColor, commentFontSize: CGFloat, background: (CGFloat) -> UIColor, width: CGFloat, transition: ComponentTransition) -> CGSize {
        var resetText: NSAttributedString?
        var characterLimit = 128
        var placeholder = strings.PeerInfo_AddNotesPlaceholder
        var formatMenu: TextFieldComponent.FormatMenuAvailability = .available([.bold, .italic, .underline, .strikethrough, .spoiler])
        switch field {
        case .note:
            if profileNoteTakesUpdate(applied: self.appliedNote.map(ProfileNoteValue.init), incoming: ProfileNoteValue(note)) {
                self.appliedNote = note
                resetText = note
                self.onNoteAdopted?(note)
            }
            if let data = context.currentAppConfiguration.with({ $0 }).data, let value = data["contact_note_length_limit"] as? Double {
                characterLimit = Int(value)
            }
        case let .description(initial):
            if self.appliedNote == nil {
                let text = NSAttributedString(string: initial)
                self.appliedNote = text
                resetText = text
            }
            characterLimit = profileBotDescriptionCap
            placeholder = strings.Channel_Edit_AboutItem
            formatMenu = .none
        case let .bio(initial, _):
            if self.appliedNote == nil {
                let text = NSAttributedString(string: initial)
                self.appliedNote = text
                resetText = text
            }
            placeholder = strings.UserInfo_About_Placeholder
            formatMenu = .none
        }
        // Today's bio never blocks typing (`ItemListMultilineInputItem`'s limit only displays); Done checks it.
        var blocksAtLimit = true
        if case .bio = field {
            blocksAtLimit = false
        }
        let fieldSize = self.noteField.update(
            transition: .immediate,
            component: AnyComponent(TextFieldComponent(
                context: context,
                theme: theme,
                strings: strings,
                externalState: self.noteState,
                fontSize: 17.0,
                textColor: colors.value,
                accentColor: colors.accentAction,
                insets: UIEdgeInsets(top: 9.0, left: 8.0, bottom: 10.0, right: 8.0),
                hideKeyboard: false,
                customInputView: nil,
                placeholder: NSAttributedString(string: placeholder, font: Font.regular(17.0), textColor: placeholderColor),
                resetText: resetText,
                isOneLineWhenUnfocused: false,
                characterLimit: blocksAtLimit ? characterLimit : nil,
                formatMenuAvailability: formatMenu,
                convertsTypedMarkdown: formatMenu != .none,
                lockedFormatAction: {},
                present: { _ in },
                paste: { _ in }
            )),
            environment: {},
            containerSize: CGSize(width: width, height: .greatestFiniteMagnitude)
        )
        // The field's caret takes the inherited tint (the component sets none): the card's accent, as the names'.
        self.tintColor = colors.accentAction
        let cardHeight = ProfileEditCardView.fieldVerticalPadding + fieldSize.height
        self.cardHeight = cardHeight
        if let fieldView = self.noteField.view {
            if fieldView.superview == nil {
                self.addSubview(fieldView)
            }
            transition.setFrame(view: fieldView, frame: CGRect(origin: CGPoint(x: 0.0, y: ProfileEditCardView.fieldTop), size: fieldSize))
        }
        self.onNoteChange?(self.noteState.text)
        // Today's counter (`ItemListMultilineInputItem.swift:206-217`): the remaining count past 70 % of the limit, 13 pt,
        // red below zero, 16 pt from the right and 15 pt from the card's bottom.
        if case let .bio(_, limit) = field {
            let count = self.noteState.text.string.count
            let remaining = limit - count
            if count > limit * 70 / 100 {
                self.counterLabel.isHidden = false
                self.counterLabel.attributedText = NSAttributedString(string: "\(remaining)", font: Font.regular(13.0), textColor: remaining < 0 ? colors.destructiveAction : colors.label)
                let counterSize = self.counterLabel.sizeThatFits(CGSize(width: 100.0, height: 100.0))
                self.counterLabel.frame = CGRect(x: width - 16.0 - ceil(counterSize.width), y: cardHeight - 15.0 - ceil(counterSize.height), width: ceil(counterSize.width), height: ceil(counterSize.height))
            } else {
                self.counterLabel.isHidden = true
            }
        } else {
            self.counterLabel.isHidden = true
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.backgroundLayer.frame = CGRect(x: 0.0, y: 0.0, width: width, height: cardHeight)
        CATransaction.commit()
        self.updateBackground(background)

        let inset = ProfileInfoCardView.horizontalInset
        self.commentLabel.attributedText = NSAttributedString(string: comment, font: Font.regular(commentFontSize), textColor: commentColor)
        let commentSize = self.commentLabel.sizeThatFits(CGSize(width: max(1.0, width - inset * 2.0), height: .greatestFiniteMagnitude))
        let commentFrame = CGRect(x: inset, y: cardHeight + ProfileVerificationFooterView.verticalInset, width: ceil(commentSize.width), height: ceil(commentSize.height))
        transition.setFrame(view: self.commentLabel, frame: commentFrame)
        return CGSize(width: width, height: commentFrame.maxY + ProfileVerificationFooterView.verticalInset)
    }

    /// Re-samples the card's colour over the screen-fixed gradient (`background(y)`: the colour at `y` in the card).
    func updateBackground(_ background: (CGFloat) -> UIColor, writer: ProfileMotionWriter? = nil) {
        profileApplyCardBackground(self.backgroundLayer, background, writer: writer)
    }
}

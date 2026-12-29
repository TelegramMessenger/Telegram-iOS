import Foundation
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import TextFormat
import TelegramPresentationData
import PresentationDataUtils
import PhoneNumberFormat
import ProfileModel

/// One edit session's drafts (slice 3a, Decision 5): made on entering edit mode from the peer's values, written by
/// the fields and the note, dropped on leaving, so a Cancel leaves no trace and the next Edit starts from the peer.
final class ProfileEditSession {
    let originalFirstName: String
    let originalLastName: String
    /// The note as the field last took it from the data (today's `chatInputStateStringWithAppliedEntities` of the
    /// note's text and entities): the one on entering, or a changed one the field took later (`adoptNote`).
    private(set) var originalNote: NSAttributedString

    var firstName: String
    var lastName: String
    /// The note's draft: nil until the field has reported (today's `updateNote`).
    var note: NSAttributedString?

    private let saveDisposable = MetaDisposable()

    /// An own bot's session (slice 4b): the name in `firstName`, the description in `about`.
    let isBot: Bool
    /// The bot's editable info on entering, today's comparison base (nil: not loaded, Done does not save the bot).
    let botEditableInfo: ProfileBotEditableInfo?
    var about: String

    /// A group's session (slice 5c): the title in `firstName`, the description in `about`. The right to edit them is the
    /// page's live one (today's re-reads `canEditPeerInfo` at layout and at Done; review Minor 2).
    struct GroupForm {
        let isLegacy: Bool
        /// A broadcast's (slice 6c): its title's placeholder is the channel's.
        var isChannel: Bool = false
        let originalAbout: String?
    }
    let group: GroupForm?

    /// My Profile's session (slice 7b, O §6): the names, the bio in `about`, the birthday's draft and its picker.
    final class MyProfileForm {
        let originalAbout: String
        let originalBirthday: TelegramBirthday?
        /// The birthday's draft (today's `updatingBirthDate`): nil untouched, `.some(nil)` removed.
        var birthday: TelegramBirthday??
        /// The picker is open (today's `isEditingBirthDate`).
        var isEditingBirthday: Bool

        init(originalAbout: String, originalBirthday: TelegramBirthday?, isEditingBirthday: Bool) {
            self.originalAbout = originalAbout
            self.originalBirthday = originalBirthday
            self.birthday = nil
            self.isEditingBirthday = isEditingBirthday
        }

        /// The birthday the page shows: the draft, else the data's.
        var currentBirthday: TelegramBirthday? {
            if let draft = self.birthday {
                return draft
            }
            return self.originalBirthday
        }

        var birthdayChanged: Bool {
            guard let draft = self.birthday else {
                return false
            }
            return draft != self.originalBirthday
        }
    }
    let myProfile: MyProfileForm?

    /// One name field: a bot's name, a group's title.
    var hasSingleName: Bool {
        return self.isBot || self.group != nil
    }

    init(firstName: String, lastName: String, note: NSAttributedString) {
        self.originalFirstName = firstName
        self.originalLastName = lastName
        self.originalNote = note
        self.firstName = firstName
        self.lastName = lastName
        self.note = nil
        self.isBot = false
        self.botEditableInfo = nil
        self.about = ""
        self.group = nil
        self.myProfile = nil
    }

    /// A group's: the title and description fields start from the group's (today's `editingTextForKey` defaults).
    init(groupTitle: String, about: String?, isLegacy: Bool, isChannel: Bool = false) {
        self.originalFirstName = groupTitle
        self.originalLastName = ""
        self.originalNote = NSAttributedString()
        self.firstName = groupTitle
        self.lastName = ""
        self.note = nil
        self.isBot = false
        self.botEditableInfo = nil
        self.about = about ?? ""
        self.group = GroupForm(isLegacy: isLegacy, isChannel: isChannel, originalAbout: about)
        self.myProfile = nil
    }

    /// My Profile's (slice 7b): the fields start from the account's names, bio and birthday; `isEditingBirthday` opens the
    /// picker at once (the birthday menu's Edit, today's `isEditingBirthDate`).
    init(myProfileFirstName firstName: String, lastName: String, about: String?, birthday: TelegramBirthday?, isEditingBirthday: Bool) {
        self.originalFirstName = firstName
        self.originalLastName = lastName
        self.originalNote = NSAttributedString()
        self.firstName = firstName
        self.lastName = lastName
        self.note = nil
        self.isBot = false
        self.botEditableInfo = nil
        self.about = about ?? ""
        self.group = nil
        self.myProfile = MyProfileForm(originalAbout: about ?? "", originalBirthday: birthday, isEditingBirthday: isEditingBirthday)
    }

    /// An own bot's: the fields start from today's texts (`name`, `about`), Done compares with `editableInfo`.
    init(botName name: String, about: String, editableInfo: ProfileBotEditableInfo?) {
        self.originalFirstName = name
        self.originalLastName = ""
        self.originalNote = NSAttributedString()
        self.firstName = name
        self.lastName = ""
        self.note = nil
        self.isBot = true
        self.botEditableInfo = editableInfo
        self.about = about
        self.group = nil
        self.myProfile = nil
    }

    deinit {
        self.saveDisposable.dispose()
    }

    /// How My Profile's Done ended for the page.
    enum MyProfileSaveOutcome {
        case leave
        case invalidBio
        case invalidName
    }

    /// Today's Done for My Profile (`PeerInfoScreen.swift:1760-1859`), decided by `profileMyProfileSave`: a bio over the
    /// account's limit or an empty first name stays; nothing changed leaves; otherwise the overlay (cancelling it drops the
    /// save), the name, the bio (errors swallowed) and the birthday (a flood raises today's alert) together, then leave.
    func saveMyProfile(context: AccountContext, present: @escaping (ViewController) -> Void, completion: @escaping (MyProfileSaveOutcome) -> Void) {
        guard let form = self.myProfile else {
            completion(.leave)
            return
        }
        switch profileMyProfileSave(firstName: self.firstName, lastName: self.lastName, bio: self.about, bioLimit: Int(context.userLimits.maxAboutLength), originalFirstName: self.originalFirstName, originalLastName: self.originalLastName, originalBio: form.originalAbout, birthdayChanged: form.birthdayChanged) {
        case .leave:
            completion(.leave)
        case .invalidBio:
            completion(.invalidBio)
        case .invalidName:
            completion(.invalidName)
        case let .save(name, bio, birthday):
            enum UpdateInfoError {
                case generic
                case birthdayFlood
            }
            var signals: [Signal<Never, UpdateInfoError>] = []
            if name {
                signals.append(context.engine.accountData.updateAccountPeerName(firstName: self.firstName, lastName: self.lastName)
                |> ignoreValues
                |> castError(UpdateInfoError.self))
            }
            if bio {
                signals.append(context.engine.accountData.updateAbout(about: self.about)
                |> ignoreValues
                |> `catch` { _ -> Signal<Never, UpdateInfoError> in
                    return .complete()
                })
            }
            if birthday, let draft = form.birthday {
                signals.append(context.engine.accountData.updateBirthday(birthday: draft)
                |> `catch` { error -> Signal<Never, UpdateInfoError> in
                    if case .flood = error {
                        return .fail(.birthdayFlood)
                    }
                    return .complete()
                })
            }
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            var dismissStatus: (() -> Void)?
            let statusController = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: {
                dismissStatus?()
            }))
            dismissStatus = { [weak self, weak statusController] in
                self?.saveDisposable.set(nil)
                statusController?.dismiss()
            }
            present(statusController)
            self.saveDisposable.set((combineLatest(signals)
            |> deliverOnMainQueue).startStrict(error: { [weak statusController] error in
                statusController?.dismiss()
                if case .birthdayFlood = error {
                    present(textAlertController(context: context, title: nil, text: presentationData.strings.Birthday_FloodError, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]))
                }
                completion(.leave)
            }, completed: { [weak statusController] in
                statusController?.dismiss()
                completion(.leave)
            }))
        }
    }

    /// How an own bot's Done ended for the page.
    enum BotSaveOutcome {
        case leave
        case invalidName
        case aboutTooLong
    }

    /// Today's Done for an own bot (`PeerInfoScreen.swift:1846-1902`), decided by `profileBotSave` against the editable
    /// info: nothing changed leaves at once; an over-limit description or an empty name stays; otherwise the overlay
    /// (cancelling it drops the save and stays), the name and the description together, errors swallowed, then leave.
    func saveBot(context: AccountContext, peerId: EnginePeer.Id, present: (ViewController) -> Void, completion: @escaping (BotSaveOutcome) -> Void) {
        guard let editable = self.botEditableInfo else {
            completion(.leave)
            return
        }
        switch profileBotSave(name: self.firstName, about: self.about, originalName: editable.name, originalAbout: editable.about, maxAboutLength: Int(context.userLimits.maxAboutLength)) {
        case .unchanged:
            completion(.leave)
        case .aboutTooLong:
            completion(.aboutTooLong)
        case .invalidName:
            completion(.invalidName)
        case let .save(name, about):
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            var dismissStatus: (() -> Void)?
            let statusController = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: {
                dismissStatus?()
            }))
            dismissStatus = { [weak self, weak statusController] in
                self?.saveDisposable.set(nil)
                statusController?.dismiss()
            }
            present(statusController)
            var nameSignal: Signal<Void, NoError> = .complete()
            if let name {
                nameSignal = context.engine.peers.updateBotName(peerId: peerId, name: name)
                |> `catch` { _ -> Signal<Void, NoError> in
                    return .complete()
                }
            }
            var aboutSignal: Signal<Void, NoError> = .complete()
            if let about {
                aboutSignal = context.engine.peers.updateBotAbout(peerId: peerId, about: about)
                |> `catch` { _ -> Signal<Void, NoError> in
                    return .complete()
                }
            }
            self.saveDisposable.set((combineLatest(nameSignal, aboutSignal)
            |> deliverOnMainQueue).startStrict(completed: { [weak statusController] in
                statusController?.dismiss()
                completion(.leave)
            }))
        }
    }

    /// How a group's Done ended for the page.
    enum GroupSaveOutcome {
        case leave
        case invalidTitle(haptic: Bool)
    }

    /// Today's Done for a group (`PeerInfoScreen.swift:2013-2133`), decided by `profileGroupSave`: no right to edit the
    /// info, or nothing changed, leaves; an empty title stays; otherwise the overlay (cancelling it drops the save and
    /// stays), the title and the description together, then leave, an error too, without an alert.
    func saveGroup(context: AccountContext, peerId: EnginePeer.Id, canEditInfo: Bool, present: (ViewController) -> Void, completion: @escaping (GroupSaveOutcome) -> Void) {
        guard let group = self.group else {
            completion(.leave)
            return
        }
        switch profileGroupSave(title: self.firstName, about: self.about, originalTitle: self.originalFirstName, originalAbout: group.originalAbout, canEditInfo: canEditInfo, isLegacy: group.isLegacy) {
        case .leave:
            completion(.leave)
        case let .invalidTitle(haptic):
            completion(.invalidTitle(haptic: haptic))
        case let .save(title, about):
            var signals: [Signal<Never, Void>] = []
            if let title {
                signals.append(context.engine.peers.updatePeerTitle(peerId: peerId, title: title)
                |> ignoreValues
                |> mapError { _ -> Void in
                    return Void()
                })
            }
            if let about {
                signals.append(context.engine.peers.updatePeerDescription(peerId: peerId, description: about)
                |> ignoreValues
                |> mapError { _ -> Void in
                    return Void()
                })
            }
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            var dismissStatus: (() -> Void)?
            let statusController = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: {
                dismissStatus?()
            }))
            dismissStatus = { [weak self, weak statusController] in
                self?.saveDisposable.set(nil)
                statusController?.dismiss()
            }
            present(statusController)
            self.saveDisposable.set((combineLatest(signals)
            |> deliverOnMainQueue).startStrict(error: { [weak statusController] _ in
                statusController?.dismiss()
                completion(.leave)
            }, completed: { [weak statusController] in
                statusController?.dismiss()
                completion(.leave)
            }))
        }
    }

    /// The note field took a changed note from the data: Done compares with that one.
    func adoptNote(_ note: NSAttributedString) {
        self.originalNote = note
    }

    /// Today's Done for a contact (`PeerInfoScreen.swift:1903-2002`), decided by `profileContactSave`:
    /// - nothing changed: `completion(true)` at once, no overlay;
    /// - both names empty: `completion(false)` (the page shakes the first name and stays);
    /// - otherwise the overlay at once (cancelling it drops the save and stays), the name and the note in parallel;
    ///   an error leaves without an alert; a success writes the names into the device's records of the peer's phone,
    ///   then leaves.
    ///
    /// The names are compared with what the fields showed on entering, so a rename from elsewhere meanwhile is not
    /// overwritten by a Done that changed nothing; the note with the last note the field took from the data.
    func save(context: AccountContext, peerId: EnginePeer.Id, present: (ViewController) -> Void, completion: @escaping (Bool) -> Void) {
        let decision = profileContactSave(firstName: self.firstName, lastName: self.lastName, originalFirstName: self.originalFirstName, originalLastName: self.originalLastName, note: self.note.map(ProfileNoteValue.init), originalNote: ProfileNoteValue(self.originalNote))
        switch decision {
        case .unchanged:
            completion(true)
        case .invalidName:
            completion(false)
        case let .save(name, note):
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            var dismissStatus: (() -> Void)?
            let statusController = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: {
                dismissStatus?()
            }))
            dismissStatus = { [weak self, weak statusController] in
                self?.saveDisposable.set(nil)
                statusController?.dismiss()
            }
            present(statusController)

            enum ContactUpdateError {
                case generic
            }
            let nameSignal: Signal<Never, ContactUpdateError>
            if let name {
                nameSignal = context.engine.contacts.updateContactName(peerId: peerId, firstName: name.first, lastName: name.last)
                |> mapError { _ -> ContactUpdateError in
                    return .generic
                }
                |> ignoreValues
            } else {
                nameSignal = .complete()
            }
            let noteSignal: Signal<Never, ContactUpdateError>
            if note != nil, let note = self.note.map({ ProfileNoteValue(convertMarkdownToAttributes($0)) }) {
                noteSignal = context.engine.contacts.updateContactNote(peerId: peerId, text: note.text, entities: note.entities)
                |> mapError { _ -> ContactUpdateError in
                    return .generic
                }
            } else {
                noteSignal = .complete()
            }
            let firstName = self.firstName
            let lastName = self.lastName
            self.saveDisposable.set(combineLatest(queue: Queue.mainQueue(), nameSignal, noteSignal).startStrict(error: { _ in
                dismissStatus?()
                completion(true)
            }, completed: {
                dismissStatus?()
                ProfileEditSession.writeDeviceContact(context: context, peerId: peerId, firstName: firstName, lastName: lastName)
                completion(true)
            }))
        }
    }

    /// Today's device-contact write after a contact's save: the names into every device record of the peer's phone.
    private static func writeDeviceContact(context: AccountContext, peerId: EnginePeer.Id, firstName: String, lastName: String) {
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        |> mapToSignal { peer -> Signal<Void, NoError> in
            guard case let .user(user) = peer, let phone = user.phone, !phone.isEmpty, let contactDataManager = context.sharedContext.contactDataManager else {
                return .complete()
            }
            return contactDataManager.basicDataForNormalizedPhoneNumber(DeviceContactNormalizedPhoneNumber(rawValue: formatPhoneNumber(context: context, number: phone)))
            |> take(1)
            |> mapToSignal { records -> Signal<Void, NoError> in
                var signals: [Signal<DeviceContactExtendedData?, NoError>] = []
                for (id, basicData) in records {
                    signals.append(contactDataManager.appendContactData(DeviceContactExtendedData(basicData: DeviceContactBasicData(firstName: firstName, lastName: lastName, phoneNumbers: basicData.phoneNumbers), middleName: "", prefix: "", suffix: "", organization: "", jobTitle: "", department: "", emailAddresses: [], urls: [], addresses: [], birthdayDate: nil, socialProfiles: [], instantMessagingProfiles: [], note: ""), to: id))
                }
                return combineLatest(signals)
                |> mapToSignal { _ -> Signal<Void, NoError> in
                    return .complete()
                }
            }
        }).startStandalone()
    }
}

/// A note as saved: its text and the entities the field's attributes make (today's `generateChatInputTextEntities`).
/// The draft and the original go through the same conversion, so an untouched note compares equal. The entities
/// compare in any order (`profileSameElements`): the conversion walks each run's attributes in a dictionary's order,
/// which can differ between two builds of one note.
struct ProfileNoteValue: Equatable {
    let text: String
    let entities: [MessageTextEntity]

    init(_ note: NSAttributedString) {
        self.text = note.string
        self.entities = generateChatInputTextEntities(note)
    }

    static func ==(lhs: ProfileNoteValue, rhs: ProfileNoteValue) -> Bool {
        return lhs.text == rhs.text && profileSameElements(lhs.entities, rhs.entities)
    }
}

import Foundation
import AccountContext

private let supportHiddenItemIds: Set<String> = [
    "edit"
]

private let supportHiddenItemSections: [String] = [
    "edit/first-name",
    "edit/last-name",
    "edit/bio",
    "edit/change-number",
    "edit/username",
    "edit/your-color",
    "edit/channel",
    "edit/birthday",
    "emoji-status",
    "profile-photo",
    "profile-color",
    "saved-messages",
    "calls",
    "notifications/in-app-sounds",
    "notifications/in-app-vibrate",
    "notifications/in-app-preview",
    "notifications/new-contacts",
    "privacy/gifts",
    "privacy/passkey",
    "privacy/data-settings",
    "data/auto-download",
    "business/do-not-hide-ads",
    "stars",
    "send-gift",
    "my-profile",
    "ask-question"
]

func supportHidesSettingsSearchItem(id: String) -> Bool {
    return supportHiddenItemIds.contains(id) || supportHiddenItemSections.contains(where: { id == $0 || id.hasPrefix($0 + "/") })
}

func supportVisibleSettingsItems(_ items: [SettingsSearchableItem], context: AccountContext) -> [SettingsSearchableItem] {
    guard context.supportContext != nil else {
        return items
    }
    return items.filter { item in
        guard let id = item.id.base as? String else {
            return true
        }
        return !supportHidesSettingsSearchItem(id: id)
    }
}

func supportSearchableItems(context: AccountContext) -> [SettingsSearchableItem] {
    guard context.supportContext != nil else {
        return []
    }

    let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
    let title = strings.Support_Settings_Title
    let item: (String, String, [String], [String], SupportSettingsEntryTag?) -> SettingsSearchableItem = { id, itemTitle, alternate, breadcrumbs, itemTag in
        return SettingsSearchableItem(
            id: id,
            title: itemTitle,
            alternate: alternate,
            icon: .support,
            breadcrumbs: breadcrumbs,
            present: { context, _, present in
                present(.push, supportSettingsController(context: context, focusOnItemTag: itemTag))
            }
        )
    }

    return [
        item("support", title, synonyms(strings.SettingsSearch_Synonyms_Support), [], nil),
        item("support/silent", strings.Support_Settings_SendSilently, synonyms(strings.Support_Settings_SendSilentlySynonyms), [title], .sendSilently),
        item("support/chats-period", strings.Support_ChatLoading_SearchPeriod, synonyms(strings.Support_ChatLoading_SearchPeriodSynonyms), [title], .period),
        item("support/load-more", strings.Support_ChatLoading_SearchLoadMore, synonyms(strings.Support_ChatLoading_SearchLoadMoreSynonyms), [title], .loadMore),
        item("support/auto-download", strings.Support_Quiet_AutoDownload, synonyms(strings.Support_Quiet_AutoDownloadSynonyms), [title], .automaticMediaDownload),
        item("support/in-app-notifications", strings.Support_Quiet_InAppNotifications, synonyms(strings.Support_Quiet_InAppNotificationsSynonyms), [title], .inAppNotifications),
        item("support/template-repos", strings.Support_Templates_Repos, synonyms(strings.Support_Templates_ReposSynonyms), [title], .templateRepos)
    ]
}

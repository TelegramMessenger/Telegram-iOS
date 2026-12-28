use serde_json::{json, Value};

fn crash(cases: &[(&str, &str, u32)]) {
    super::require_linked_backend();
    let inputs: Vec<Value> = cases.iter().map(|case| json!({"item": case.0})).collect();
    let results = crate::common::batch("linked-x1_data_traps", &inputs);
    assert_eq!(results.len(), cases.len());
    for (result, case) in results.iter().zip(cases) {
        assert_eq!(
            result,
            &super::expected_trap(
                "x1_data_traps",
                case.0,
                json!({"trap": [format!("TelegramCore/{}", case.1), case.2, ""]})
            ),
            "{}",
            case.0
        );
    }
}

#[test]
fn configuration_and_list_items_crash_when_given_a_view_of_another_kind() {
    crash(&[
        ("ChatList.FiltersDisplayTags", "ChatListData.swift", 18),
        ("Configuration.App", "ConfigurationData.swift", 269),
        ("Configuration.Limits", "ConfigurationData.swift", 290),
        ("Configuration.UserLimits", "ConfigurationData.swift", 313),
        (
            "Configuration.SuggestedLocalization",
            "ConfigurationData.swift",
            334,
        ),
        ("Configuration.SearchBots", "ConfigurationData.swift", 355),
        (
            "Configuration.ApplicationSpecificPreference",
            "ConfigurationData.swift",
            378,
        ),
        (
            "Configuration.ContentSettings",
            "ConfigurationData.swift",
            399,
        ),
        (
            "Configuration.LocalizationList",
            "ConfigurationData.swift",
            420,
        ),
        ("Configuration.PremiumPromo", "ConfigurationData.swift", 441),
        (
            "Configuration.GlobalAutoremoveTimeout",
            "ConfigurationData.swift",
            462,
        ),
        ("Configuration.Links", "ConfigurationData.swift", 483),
        (
            "Configuration.GlobalPrivacy",
            "ConfigurationData.swift",
            504,
        ),
        (
            "Configuration.StoryConfigurationState",
            "ConfigurationData.swift",
            525,
        ),
        (
            "Configuration.AudioTranscriptionTrial",
            "ConfigurationData.swift",
            546,
        ),
        (
            "Configuration.AvailableColorOptions",
            "ConfigurationData.swift",
            578,
        ),
        (
            "Configuration.ContactsSettings",
            "ConfigurationData.swift",
            599,
        ),
        ("Configuration.EmojiGame", "ConfigurationData.swift", 620),
        ("Contacts.List", "ContactsData.swift", 31),
        ("Contacts.CloseFriends", "ContactsData.swift", 72),
        ("ItemCache.Item", "ItemCacheData.swift", 23),
        ("Notices.Notice", "NoticesData.swift", 21),
        (
            "Collections.FeaturedStickerPacks",
            "OrderedListsData.swift",
            18,
        ),
        (
            "Collections.FeaturedEmojiPacks",
            "OrderedListsData.swift",
            38,
        ),
        (
            "OrderedLists.NewBotConnectionReviews",
            "OrderedListsData.swift",
            60,
        ),
        ("OrderedLists.ListItems", "OrderedListsData.swift", 83),
        (
            "ItemCollections.InstalledPackInfos",
            "OrderedListsData.swift",
            106,
        ),
        (
            "ItemCollections.InstalledPackIds",
            "OrderedListsData.swift",
            127,
        ),
    ]);
}

#[test]
fn message_items_crash_when_given_a_view_of_another_kind() {
    crash(&[
        ("Messages.Message", "MessagesData.swift", 125),
        ("Messages.MessageGroup", "MessagesData.swift", 149),
        ("Messages.Messages", "MessagesData.swift", 170),
        ("Messages.PeerReadCounters", "MessagesData.swift", 198),
        ("Messages.PeerUnreadCount", "MessagesData.swift", 225),
        ("Messages.PeerUnreadState", "MessagesData.swift", 258),
        ("Messages.TotalReadCounters", "MessagesData.swift", 280),
        ("Messages.ChatListIndex", "MessagesData.swift", 307),
        ("Messages.ChatListGroup", "MessagesData.swift", 331),
        ("Messages.MessageCount", "MessagesData.swift", 368),
        (
            "Messages.ReactionTagMessageCount",
            "MessagesData.swift",
            402,
        ),
        ("Messages.TopMessage", "MessagesData.swift", 426),
        ("Messages.SavedMessageTagStats", "MessagesData.swift", 452),
        ("Messages.ThreadInfo", "MessagesData.swift", 481),
        ("Messages.GlobalPostSearchState", "MessagesData.swift", 499),
    ]);
}

#[test]
fn peer_identity_and_profile_items_crash_when_given_a_view_of_another_kind() {
    crash(&[
        ("NotificationSettings.Global", "PeersData.swift", 158),
        ("Peer.Peer", "PeersData.swift", 187),
        ("Peer.MainPeer", "PeersData.swift", 214),
        ("Peer.RenderedPeer", "PeersData.swift", 244),
        ("Peer.Presence", "PeersData.swift", 286),
        ("Peer.NotificationSettings", "PeersData.swift", 317),
        ("Peer.ThreadNotificationSettings", "PeersData.swift", 343),
        ("Peer.CachedData", "PeersData.swift", 370),
        ("Peer.ParticipantCount", "PeersData.swift", 394),
        ("Peer.MigratedFromGroupId", "PeersData.swift", 430),
        ("Peer.Wallpaper", "PeersData.swift", 454),
        ("Peer.SendPaidMessageStars", "PeersData.swift", 488),
        ("Peer.SendMessageToChannelPrice", "PeersData.swift", 518),
        ("Peer.GroupCallDescription", "PeersData.swift", 546),
        ("Peer.ExportedInvitation", "PeersData.swift", 580),
        ("Peer.StatsDatacenterId", "PeersData.swift", 614),
        ("Peer.ChatTheme", "PeersData.swift", 646),
        ("Peer.IsContact", "PeersData.swift", 681),
        ("Peer.CanSetStickerPack", "PeersData.swift", 705),
        ("Peer.StickerPack", "PeersData.swift", 733),
        ("Peer.EmojiPack", "PeersData.swift", 760),
        ("Peer.AllowedReactions", "PeersData.swift", 787),
        ("Peer.ReactionSettings", "PeersData.swift", 827),
        ("Peer.CallJoinAsPeerId", "PeersData.swift", 857),
        ("Peer.CommonGroupCount", "PeersData.swift", 887),
        ("Peer.StarGiftsCount", "PeersData.swift", 915),
        ("Peer.LinkedDiscussionPeerId", "PeersData.swift", 946),
        ("Peer.StatusSettings", "PeersData.swift", 979),
        ("Peer.PeerSettings", "PeersData.swift", 1011),
        ("Peer.AreVideoCallsAvailable", "PeersData.swift", 1043),
        ("Peer.AreVoiceCallsAvailable", "PeersData.swift", 1071),
        ("Peer.AreVoiceMessagesAvailable", "PeersData.swift", 1099),
        ("Peer.AboutText", "PeersData.swift", 1127),
        ("Peer.Photo", "PeersData.swift", 1159),
        ("Peer.PersonalPhoto", "PeersData.swift", 1195),
        ("Peer.PublicPhoto", "PeersData.swift", 1227),
        ("Peer.Birthday", "PeersData.swift", 1259),
        ("Peer.CanViewStats", "PeersData.swift", 1287),
        ("Peer.CanViewRevenue", "PeersData.swift", 1315),
        ("Peer.CanManageEmojiStatus", "PeersData.swift", 1345),
        ("Peer.CanViewStarsRevenue", "PeersData.swift", 1373),
        ("Peer.StarGiftsAvailable", "PeersData.swift", 1402),
        ("Peer.PaidMediaAllowed", "PeersData.swift", 1430),
    ]);
}

#[test]
fn peer_business_and_bot_items_crash_when_given_a_view_of_another_kind() {
    crash(&[
        ("Peer.BoostsToUnrestrict", "PeersData.swift", 1458),
        ("Peer.AppliedBoosts", "PeersData.swift", 1486),
        ("Peer.MessageReadStatsAreHidden", "PeersData.swift", 1514),
        ("Peer.CanDeleteHistory", "PeersData.swift", 1548),
        ("Peer.AntiSpamEnabled", "PeersData.swift", 1576),
        ("Peer.IsBlocked", "PeersData.swift", 1604),
        ("Peer.IsBlockedFromStories", "PeersData.swift", 1632),
        ("Peer.TranslationHidden", "PeersData.swift", 1660),
        ("Peer.SlowmodeTimeout", "PeersData.swift", 1692),
        ("Peer.SlowmodeValidUntilTimeout", "PeersData.swift", 1719),
        ("Peer.CanAvoidGroupRestrictions", "PeersData.swift", 1746),
        ("Peer.LegacyGroupParticipants", "PeersData.swift", 1837),
        ("Peer.SecretChatKeyFingerprint", "PeersData.swift", 1869),
        ("Peer.SecretChatLayer", "PeersData.swift", 1898),
        ("Peer.ThreadData", "PeersData.swift", 1949),
        ("Peer.StoryStats", "PeersData.swift", 1974),
        ("Peer.DisplaySavedChatsAsTopics", "PeersData.swift", 1997),
        ("Peer.BusinessHours", "PeersData.swift", 2026),
        ("Peer.BusinessLocation", "PeersData.swift", 2054),
        ("Peer.BusinessGreetingMessage", "PeersData.swift", 2082),
        ("Peer.BusinessAwayMessage", "PeersData.swift", 2110),
        ("Peer.BusinessIntro", "PeersData.swift", 2138),
        ("Peer.BusinessConnectedBot", "PeersData.swift", 2166),
        ("Peer.ChatManagingBot", "PeersData.swift", 2194),
        ("Peer.BotBiometricsState", "PeersData.swift", 2222),
        ("Peer.BotStorageValue", "PeersData.swift", 2253),
        ("Peer.BusinessChatLinks", "PeersData.swift", 2281),
        ("Peer.PersonalChannel", "PeersData.swift", 2305),
        ("Peer.AdsRestricted", "PeersData.swift", 2333),
        ("Peer.AdsEnabled", "PeersData.swift", 2361),
        ("Peer.CopyProtectionEnabled", "PeersData.swift", 2389),
        ("Peer.MyCopyProtectionEnabled", "PeersData.swift", 2424),
        ("Peer.BotPreview", "PeersData.swift", 2452),
        ("Peer.BotMenu", "PeersData.swift", 2480),
        ("Peer.BotAppSettings", "PeersData.swift", 2508),
        ("Peer.BotCommands", "PeersData.swift", 2536),
        ("Peer.ProfileMainTab", "PeersData.swift", 2564),
        ("Peer.BotPrivacyPolicyUrl", "PeersData.swift", 2594),
        ("Peer.BotGroupAdminRights", "PeersData.swift", 2622),
        ("Peer.BotChannelAdminRights", "PeersData.swift", 2650),
        ("Peer.StarRefProgram", "PeersData.swift", 2694),
        ("Peer.Verification", "PeersData.swift", 2719),
        ("Peer.DisallowedGifts", "PeersData.swift", 2746),
        ("Peer.AutoTranslateEnabled", "PeersData.swift", 2774),
    ]);
}

#[test]
fn a_premium_requirement_lookup_crashes_when_a_requested_view_is_missing() {
    crash(&[
        ("premium.account", "PeersData.swift", 1784),
        ("premium.target", "PeersData.swift", 1788),
        ("premium.cached", "PeersData.swift", 1792),
    ]);
}

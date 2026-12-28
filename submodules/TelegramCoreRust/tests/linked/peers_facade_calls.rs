use serde_json::{json, Map, Value};

type Bytes = Vec<u8>;
const BOOL_ERROR: &str = "TEST_ERROR";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}
fn vector(items: &[Bytes]) -> Bytes {
    join(&[words(&[0x1cb5c415, items.len() as u32]), items.concat()])
}
fn input_user() -> Bytes {
    join(&[words(&[0xf21158c6]), long(31), long(1031)])
}
fn input_peer_user() -> Bytes {
    join(&[words(&[0xdde8a54c]), long(31), long(1031)])
}
fn input_channel() -> Bytes {
    join(&[words(&[0xf35aec28]), long(33), long(2033)])
}
fn input_peer_channel() -> Bytes {
    join(&[words(&[0x27bcbbfc]), long(33), long(2033)])
}
fn chats() -> Bytes {
    words(&[0x64ff9fd5, 0x1cb5c415, 0])
}
fn empty_vector() -> Bytes {
    words(&[0x1cb5c415, 0])
}
fn errors(count: usize) -> Value {
    json!(vec![BOOL_ERROR; count])
}
fn run(replies: Value, trace: Vec<(&str, Value)>, requests: Vec<(&str, Vec<Bytes>)>) {
    super::require_linked_backend();
    let actions: Vec<&str> = trace.iter().map(|(name, _)| *name).collect();
    let methods: Vec<&str> = requests.iter().map(|(name, _)| *name).collect();
    let open: Vec<&str> = trace
        .iter()
        .filter(|(_, events)| events.to_string().contains("\"pending\""))
        .map(|(name, _)| *name)
        .collect();
    let input = json!({"replies":replies,"actions":actions,"open":open,"methods":methods});
    let expected_requests: Map<String, Value> = requests
        .iter()
        .map(|(name, payloads)| (name.to_string(), json!(payloads)))
        .collect();
    let expected_trace: Vec<Value> = trace
        .iter()
        .map(|(name, events)| json!([name, events]))
        .collect();
    assert_eq!(
        crate::common::batch("linked-peers_facade_calls", &[input]),
        vec![json!({"trace":expected_trace,"requests":expected_requests})]
    );
}
fn failed() -> Value {
    json!([["error", "generic"]])
}
fn done() -> Value {
    json!(["done"])
}
fn next(value: Value) -> Value {
    json!([["next", value], "done"])
}
fn pending() -> Value {
    json!(["pending"])
}

#[test]
fn address_name_calls_forward_their_arguments_and_map_rpc_failures() {
    run(
        json!({
            "account.updateUsername":errors(1),
            "account.toggleUsername":errors(1),
            "account.reorderUsernames":errors(1),
            "channels.deactivateAllUsernames":errors(1),
            "channels.getAdminedPublicChannels":[BOOL_ERROR, chats(), chats()],
            "stories.getChatsToSend":[chats()],
            "channels.checkUsername":errors(1),
            "bots.checkUsername":errors(1)
        }),
        vec![
            ("updateAddressName", failed()),
            ("deactivateAllAddressNames", failed()),
            ("toggleAddressNameActive", failed()),
            ("reorderAddressNames", failed()),
            (
                "checkPublicChannelCreationAvailability",
                next(json!("false")),
            ),
            ("adminedPublicChannels", next(json!(0))),
            ("channelsForStories", next(json!([]))),
            ("channelsForPublicReaction", next(json!([]))),
            (
                "channelAddressNameAssignmentAvailability",
                next(json!("addressNameLimitReached")),
            ),
            ("checkBotUsername", next(json!("invalid"))),
        ],
        vec![
            (
                "account.updateUsername",
                vec![join(&[words(&[0x3e0bdd7c]), text("newname")])],
            ),
            (
                "account.toggleUsername",
                vec![join(&[
                    words(&[0x58d6b376]),
                    text("alias"),
                    words(&[0x997275b5]),
                ])],
            ),
            (
                "account.reorderUsernames",
                vec![join(&[words(&[0xef500eab]), vector(&[text("first")])])],
            ),
            (
                "channels.deactivateAllUsernames",
                vec![join(&[words(&[0x0a245dd3]), input_channel()])],
            ),
            (
                "channels.getAdminedPublicChannels",
                vec![
                    words(&[0xf8b036af, 2]),
                    words(&[0xf8b036af, 0]),
                    words(&[0xf8b036af, 0]),
                ],
            ),
            ("stories.getChatsToSend", vec![words(&[0xa56a8b60])]),
            (
                "channels.checkUsername",
                vec![join(&[words(&[0x10e6bd2c, 0xee8c1e86]), text("username")])],
            ),
            (
                "bots.checkUsername",
                vec![join(&[words(&[0xe3ac4c61, 0]), text("helper_bot")])],
            ),
        ],
    );
}

#[test]
fn chat_creation_and_administration_calls_resolve_peers_before_sending() {
    run(
        json!({
            "messages.migrateChat":errors(1),
            "messages.createChat":errors(1),
            "messages.setHistoryTTL":errors(1),
            "channels.createChannel":errors(2),
            "channels.setStickers":errors(1),
            "channels.setEmojiStickers":errors(1),
            "channels.getGroupsForDiscussion":errors(1),
            "channels.setDiscussionGroup":["LINK_NOT_MODIFIED"],
            "messages.getOnlines":errors(1),
            "channels.getSendAs":[
                join(&[words(&[0xf496b0c6]), empty_vector(), empty_vector(), empty_vector()]),
                join(&[words(&[0xf496b0c6]), empty_vector(), empty_vector(), empty_vector()])
            ],
            "channels.setMainProfileTab":errors(1)
        }),
        vec![
            ("chatOnlineMembers", next(json!("0"))),
            ("convertGroupToSupergroup", failed()),
            ("createGroup", failed()),
            ("createSecretChat", failed()),
            ("setTimeoutCloud", done()),
            ("setTimeoutSecret", done()),
            ("updateChannelSlowModeInteractively", failed()),
            (
                "channelAdminEventLog",
                json!(["ChannelAdminEventLogContext"]),
            ),
            ("createChannel", failed()),
            ("createSupergroup", failed()),
            ("deleteChannel", failed()),
            ("updateChannelHistoryAvailability", failed()),
            ("updateChannelRestrictAdMessages", failed()),
            ("toggleShouldChannelMessagesSignatures", done()),
            ("toggleMessageCopyProtection", done()),
            ("requestPeerPhotos", next(json!(0))),
            ("updateGroupSpecificStickerset", failed()),
            ("updateGroupSpecificEmojiset", failed()),
            ("availableGroupsForChannelDiscussion", failed()),
            ("updateGroupDiscussionForChannel", next(json!("true"))),
            ("peerCommands", next(json!(0))),
            ("peerSpecificStickerPack", next(json!([true, false]))),
            ("peerSpecificEmojiPack", next(json!([true, false]))),
            ("sendAsAvailablePeers", next(json!(0))),
            ("updatePeerSendAsPeer", failed()),
            ("liveStorySendAsAvailablePeers", next(json!(0))),
            ("updatePeerReactionSettings", failed()),
            ("setMainProfileTab", done()),
        ],
        vec![
            (
                "messages.getOnlines",
                vec![join(&[words(&[0x6e2be050]), input_peer_channel()])],
            ),
            (
                "messages.migrateChat",
                vec![join(&[words(&[0xa2875319]), long(32)])],
            ),
            (
                "messages.createChat",
                vec![join(&[
                    words(&[0x92ceddd4, 1]),
                    vector(&[input_user()]),
                    text("Team"),
                    words(&[60]),
                ])],
            ),
            (
                "messages.setHistoryTTL",
                vec![join(&[
                    words(&[0xb80e5fe4]),
                    input_peer_user(),
                    words(&[86400]),
                ])],
            ),
            (
                "channels.createChannel",
                vec![
                    join(&[words(&[0x91006707, 1]), text("News"), text("About")]),
                    join(&[words(&[0x91006707, 2]), text("Talk"), text("")]),
                ],
            ),
            (
                "channels.setStickers",
                vec![join(&[
                    words(&[0xea8ca4f9]),
                    input_channel(),
                    words(&[0xffb62b95]),
                ])],
            ),
            (
                "channels.setEmojiStickers",
                vec![join(&[
                    words(&[0x3cd930b7]),
                    input_channel(),
                    words(&[0xffb62b95]),
                ])],
            ),
            (
                "channels.getGroupsForDiscussion",
                vec![words(&[0xf5dad378])],
            ),
            (
                "channels.setDiscussionGroup",
                vec![words(&[0x40582bb2, 0xee8c1e86, 0xee8c1e86])],
            ),
            (
                "channels.getSendAs",
                vec![
                    join(&[words(&[0xe785a43f, 0]), input_peer_channel()]),
                    join(&[words(&[0xe785a43f, 2]), input_peer_channel()]),
                ],
            ),
            (
                "channels.setMainProfileTab",
                vec![join(&[
                    words(&[0x3583fcb1]),
                    input_channel(),
                    words(&[0x4d4bd46a]),
                ])],
            ),
        ],
    );
}

#[test]
fn recent_peer_and_bot_history_calls_update_local_state_and_send_rating_resets() {
    let reset = |category: u32| join(&[words(&[0x1ae373ac, category]), input_peer_user()]);
    run(
        json!({
            "contacts.getTopPeers":[words(&[0xb52c939d]), words(&[0xde266ef5])],
            "contacts.resetTopPeerRating":errors(3),
            "contacts.toggleTopPeers":errors(1)
        }),
        vec![
            ("removePeerChat", next(json!("void"))),
            ("removeRecentPeer", done()),
            ("updateRecentPeersEnabled", next(json!("void"))),
            ("recentPeers", next(json!("disabled"))),
            (
                "managedUpdatedRecentPeers",
                json!([["next", "void"], "pending"]),
            ),
            ("removeRecentPeer", done()),
            ("recentApps", next(json!([]))),
            (
                "managedUpdatedRecentApps",
                json!([["next", "void"], "pending"]),
            ),
            ("addRecentlyUsedInlineBot", next(json!("void"))),
            ("recentlyUsedInlineBots", next(json!([[31, 1]]))),
            ("removeRecentlyUsedInlineBot", done()),
            ("removeRecentlyUsedApp", done()),
        ],
        vec![
            (
                "contacts.getTopPeers",
                vec![
                    join(&[words(&[0x973478b6, 1, 0, 50]), long(0)]),
                    join(&[words(&[0x973478b6, 0x10000, 0, 50]), long(0)]),
                ],
            ),
            (
                "contacts.resetTopPeerRating",
                vec![reset(0x637b7ed), reset(0x148677e2), reset(0xfd9e7bec)],
            ),
            (
                "contacts.toggleTopPeers",
                vec![words(&[0x8514bdda, 0xbc799737])],
            ),
        ],
    );
}

#[test]
fn invitation_calls_complete_silently_when_the_peer_is_missing() {
    run(
        json!({"account.getNotifyExceptions":[
            join(&[words(&[0x74ae4240]), empty_vector(), empty_vector(), empty_vector(), words(&[7, 0])]),
            join(&[words(&[0x74ae4240]), empty_vector(), empty_vector(), empty_vector(), words(&[7, 0])])
        ]}),
        vec![
            ("createPeerExportedInvitation", done()),
            ("editPeerExportedInvitation", done()),
            ("revokePeerExportedInvitation", done()),
            ("deletePeerExportedInvitation", done()),
            ("deleteAllRevokedPeerExportedInvitations", done()),
            ("peerExportedInvitationsCreators", next(json!(0))),
            ("directPeerExportedInvitations", next(json!(true))),
            (
                "peerExportedInvitations",
                json!(["PeerExportedInvitationsContext"]),
            ),
            ("revokePersistentPeerExportedInvitation", done()),
            (
                "peerInvitationImporters",
                json!(["PeerInvitationImportersContext"]),
            ),
            ("notificationExceptionsList", next(json!([0, 0]))),
        ],
        vec![(
            "account.getNotifyExceptions",
            vec![words(&[0x53577479, 2]), words(&[0x53577479, 4])],
        )],
    );
}

#[test]
fn pins_joins_widgets_and_folder_links_forward_to_their_requests() {
    run(
        json!({
            "messages.checkChatInvite":errors(1),
            "phone.getGroupCall":errors(2),
            "bots.editProfileWidgetData":errors(1),
            "chatlists.checkChatlistInvite":errors(1),
            "chatlists.joinChatlistInvite":errors(1),
            "chatlists.getChatlistUpdates":errors(1),
            "chatlists.leaveChatlist":errors(1),
            "chatlists.getLeaveChatlistSuggestions":errors(1)
        }),
        vec![
            ("toggleItemPinned", next(json!("done"))),
            (
                "getPinnedItemIds",
                next(json!(["peer(0:Id(rawValue: 31))"])),
            ),
            ("reorderPinnedItemIds", next(json!("true"))),
            ("joinLinkInformation", next(json!("state"))),
            ("joinCallLinkInformation", failed()),
            ("joinCallInvitationInformation", failed()),
            (
                "requestBotProfileWidgetQueryAnswer",
                json!([["error", "failed"]]),
            ),
            ("requestBotProfileWidgetPublicData", failed()),
            ("pollBotProfileWidgetPublicData", pending()),
            ("editBotProfileWidgetData", failed()),
            ("editBotProfileWidgetChatData", failed()),
            ("checkChatFolderLink", failed()),
            ("joinChatFolderLink", failed()),
            ("pollChatFolderUpdates", json!([true])),
            ("leaveChatFolder", done()),
            ("requestLeaveChatFolderSuggestions", next(json!([]))),
            ("generateNewChatListFilterId", json!([true])),
            ("updateChatListFiltersDisplayTags", json!([true])),
            ("updatedChatListFilters", next(json!([]))),
            ("checkPeerChatServiceActions", next(json!("void"))),
        ],
        vec![
            (
                "messages.checkChatInvite",
                vec![join(&[words(&[0x3eadb1bb]), text("hash")])],
            ),
            (
                "phone.getGroupCall",
                vec![
                    join(&[words(&[0x041845db, 0xfe06823f]), text("hash"), words(&[4])]),
                    words(&[0x041845db, 0x8c10603f, 3, 4]),
                ],
            ),
            (
                "bots.editProfileWidgetData",
                vec![join(&[words(&[0x35ff9572, 0]), text("{}")])],
            ),
            (
                "chatlists.checkChatlistInvite",
                vec![join(&[words(&[0x41c10fff]), text("slug")])],
            ),
            (
                "chatlists.joinChatlistInvite",
                vec![join(&[words(&[0xa6b1e39a]), text("slug"), empty_vector()])],
            ),
            (
                "chatlists.getChatlistUpdates",
                vec![words(&[0x89419521, 0xf3e0da33, 7])],
            ),
            (
                "chatlists.leaveChatlist",
                vec![join(&[words(&[0x74fae13a, 0xf3e0da33, 7]), empty_vector()])],
            ),
            (
                "chatlists.getLeaveChatlistSuggestions",
                vec![words(&[0xfdbcd714, 0xf3e0da33, 7])],
            ),
        ],
    );
}

#[test]
fn sound_forum_and_media_calls_report_their_local_preconditions() {
    run(
        json!({}),
        vec![
            (
                "uploadedPeerPhoto",
                json!(["Signal<UploadedPeerPhotoData, NoError>"]),
            ),
            (
                "uploadedPeerVideo",
                json!(["Signal<UploadedPeerPhotoData, NoError>"]),
            ),
            ("getFutureCreatorAfterLeave", next(Value::Null)),
            ("fetchAndUpdateCachedPeerData", pending()),
            ("notificationSoundList", next(Value::Null)),
            ("saveNotificationSound", failed()),
            ("removeNotificationSound", failed()),
            ("deleteNotificationSound", failed()),
            ("setChannelForumMode", done()),
            ("createForumChannelTopic", failed()),
            (
                "fetchForumChannelTopic",
                json!([["next", "progress"], ["next", "result(nil)"], "done"]),
            ),
            ("editForumChannelTopic", failed()),
            ("setForumChannelTopicClosed", failed()),
            ("setForumChannelTopicHidden", failed()),
            ("setForumChannelPinnedTopics", failed()),
            ("forumChannelTopicNotificationExceptions", next(json!(0))),
            ("localShareTheme", next(json!(true))),
            ("preloadShareTheme", pending()),
            ("keepPeerUpdated", pending()),
            ("updatePeerStoriesHidden", json!([true])),
        ],
        vec![],
    );
}

#[test]
fn share_theme_paid_message_and_birthday_calls_forward_to_their_requests() {
    let toggle = |flags: u32| join(&[words(&[0xfe2eda76, flags]), input_user()]);
    run(
        json!({
            "messages.getShareThemeBackdrops":[join(&[words(&[0xaaeadce0, 5]), empty_vector()])],
            "account.toggleNoPaidMessagesException":errors(2),
            "users.suggestBirthday":errors(1)
        }),
        vec![
            ("shareThemeBackdrops", next(json!(0))),
            ("setShareTheme", failed()),
            ("getPaidMessagesRevenue", next(Value::Null)),
            ("addNoPaidMessagesException", done()),
            ("reinstateNoPaidMessagesException", done()),
            ("updateChannelPaidMessagesStars", done()),
            ("suggestBirthday", failed()),
        ],
        vec![
            (
                "messages.getShareThemeBackdrops",
                vec![words(&[0xf4599ef2, 0])],
            ),
            (
                "account.toggleNoPaidMessagesException",
                vec![toggle(1), toggle(4)],
            ),
            (
                "users.suggestBirthday",
                vec![join(&[
                    words(&[0xfc533372]),
                    input_user(),
                    words(&[0x6c8e1e06, 1, 2, 3, 1990]),
                ])],
            ),
        ],
    );
}

#[test]
fn collectible_recommendation_and_local_bot_state_calls_observe_their_outcomes() {
    run(
        json!({"fragment.getCollectibleInfo":errors(2),"bots.getAdminedBots":[empty_vector()],"channels.getAdminedPublicChannels":[chats()]}),
        vec![
            ("recommendedBots", next(json!(true))),
            ("requestRecommendedBots", done()),
            ("isPremiumRequiredToContact", next(json!(0))),
            ("getCollectibleUsernameInfo", next(json!(true))),
            ("assignCollectibleUsername", failed()),
            ("getCollectiblePhoneNumberInfo", next(json!(true))),
            ("updateBotBiometricsState", json!([true])),
            ("botsWithBiometricState", next(json!([31]))),
            ("secureBotStorageUuid", next(json!(true))),
            ("setBotStorageValue", done()),
            ("clearBotStorage", done()),
            ("toggleChatManagingBotIsPaused", json!([true])),
            ("removeChatManagingBot", json!([true])),
            ("setStarsReactionDefaultPrivacy", json!([true])),
            ("updateStarRefProgram", done()),
            (
                "connectedStarRefBots",
                json!(["EngineConnectedStarRefBotsContext"]),
            ),
            (
                "suggestedStarRefBots",
                json!(["EngineSuggestedStarRefBotsContext"]),
            ),
            ("connectStarRefBot", failed()),
            ("getStarRefBotConnection", next(json!(true))),
            ("getPossibleStarRefBotTargets", next(json!([]))),
        ],
        vec![
            (
                "fragment.getCollectibleInfo",
                vec![
                    join(&[words(&[0xbe1e85ba, 0xe39460a9]), text("gift")]),
                    join(&[words(&[0xbe1e85ba, 0xa2e214a4]), text("888")]),
                ],
            ),
            ("bots.getAdminedBots", vec![words(&[0xb0711d83])]),
            (
                "channels.getAdminedPublicChannels",
                vec![words(&[0xf8b036af, 0])],
            ),
        ],
    );
}

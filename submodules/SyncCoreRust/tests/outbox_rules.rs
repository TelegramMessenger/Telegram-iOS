mod common;

#[test]
fn each_operation_uses_its_own_key_merge_cancellation_delay_and_priority() {
    let tags = [
        "pinnedChats",
        "pinnedSavedChats",
        "groupedPeers",
        "installedStickers",
        "installedMasks",
        "installedEmoji",
        "featuredSeen",
        "savedStickers",
        "savedGifs",
        "recentStickers",
        "consumeContents",
        "drafts",
        "cloudRemove",
        "viewedStories",
        "chatListFilters",
        "appLog",
        "peerStories",
        "localization",
        "emojiKeywords",
    ];
    let actual = common::run("OutboxRules", &tags);
    let expected = [
        "folder replaceKeepBase true 2000 threeWay false",
        "global replaceKeepBase true 2000 threeWay false",
        "global append false 0 lastWriter false",
        "global replaceKeepBase false 0 threeWay false",
        "global replaceKeepBase false 0 threeWay false",
        "global replaceKeepBase false 0 threeWay false",
        "global union true 0 fireAndForget false",
        "global onePendingSync false 0 serverWins false",
        "global onePendingSync false 0 serverWins false",
        "global onePendingSync false 0 serverWins false",
        "peer union false 0 fireAndForget false",
        "thread replace true 2000 lastWriter false",
        "peer append false 0 apply false",
        "peer keepHighest true 0 fireAndForget false",
        "global replaceKeepBase true 0 threeWay false",
        "global append false 30000 fireAndForget true",
        "peer keepExisting false 0 serverWins true",
        "global keepExisting false 0 serverWins true",
        "language keepExisting false 0 serverWins true",
    ];
    for ((tag, result), rule) in tags.iter().zip(actual).zip(expected) {
        assert_eq!(result, rule, "{tag}");
    }
}

#[test]
fn absent_thread_zero_thread_and_foreign_peers_never_share_a_draft_slot() {
    let pairs = [
        "drafts/5/-/1/5 drafts/5/0/1/5",
        "drafts/5/0/1/5 drafts/6/0/1/5",
        "drafts/5/7/1/5 drafts/5/8/1/5",
        "drafts/5/7/1/5 drafts/5/7/1/5",
        "drafts/5/-/1/5 drafts/5/-/5/9",
    ];
    let actual = common::run("OutboxRules", &pairs);
    assert_eq!(
        actual,
        [
            "false false false -",
            "false false false -",
            "false false false -",
            "true true true 1-5",
            "true false false 1-9"
        ]
    );
}

#[test]
fn folder_language_and_tag_identity_precede_sequence_comparisons() {
    let pairs = [
        "pinnedChats/0/-/8/9 pinnedChats/1/-/8/9",
        "emojiKeywords/2/-/8/9 emojiKeywords/3/-/8/9",
        "installedEmoji/0/-/8/9 installedMasks/0/-/8/9",
        "consumeContents/4/-/8/9 cloudRemove/4/-/8/9",
        "viewedStories/4/-/8/9 viewedStories/5/-/8/9",
    ];
    let actual = common::run("OutboxRules", &pairs);
    assert_eq!(actual, ["false false false -"; 5]);
}

#[test]
fn distinct_queue_positions_can_still_represent_nested_ranges() {
    let pairs = [
        "cloudRemove/4/-/2/9 cloudRemove/4/-/3/9",
        "cloudRemove/4/-/2/9 cloudRemove/4/-/2/10",
        "savedStickers/0/-/2/9 savedStickers/0/-/3/8",
        "consumeContents/4/-/3/8 consumeContents/4/-/2/9",
        "viewedStories/4/-/12/12 viewedStories/4/-/1/2",
        "pinnedChats/4/-/0/1 pinnedChats/4/-/1/18446744073709551616",
    ];
    let actual = common::run("OutboxRules", &pairs);
    assert_eq!(
        actual,
        [
            "false false true 2-9",
            "true true false 2-10",
            "false false true 2-9",
            "true true false 2-9",
            "true false false 1-12",
            "true false false 0-18446744073709551616"
        ]
    );
}

#[test]
fn catchup_holds_installed_pack_edits_without_reclassifying_them_as_background() {
    let actual = common::run(
        "OutboxRules",
        &[
            "hold installedStickers",
            "hold installedMasks",
            "hold installedEmoji",
            "hold savedStickers",
            "hold recentStickers",
            "hold savedGifs",
        ],
    );
    assert_eq!(
        actual,
        [
            "outbox true true",
            "outbox true true",
            "outbox true true",
            "outbox false true",
            "outbox false true",
            "outbox false true",
        ]
    );
}

#[test]
fn background_tags_stay_held_while_interactive_edits_can_start() {
    let background = common::run(
        "OutboxRules",
        &[
            "hold appLog",
            "hold localization",
            "hold peerStories",
            "hold emojiKeywords",
        ],
    );
    assert_eq!(background, ["background true true"; 4]);
    let ordinary = common::run(
        "OutboxRules",
        &[
            "hold pinnedChats",
            "hold pinnedSavedChats",
            "hold groupedPeers",
            "hold featuredSeen",
            "hold drafts",
            "hold cloudRemove",
            "hold consumeContents",
            "hold viewedStories",
            "hold chatListFilters",
        ],
    );
    assert_eq!(ordinary, ["outbox false true"; 9]);
}

mod common;

const REFRESH_ENTRIES: &str = concat!(
    "appConfiguration termsOfService appUpdate promoData contactBirthdays globalNotificationSettings ",
    "archiveStats suggestedChatListFilters joinedCommunities availableReactions attachMenuBots ",
    "messageEffects recentReactions topReactions defaultTagReactions recentStatusEmoji featuredStatusEmoji ",
    "featuredChannelStatusEmoji uniqueStarGifts profilePhotoEmoji groupPhotoEmoji backgroundIconEmoji ",
    "disabledChannelStatusEmoji greetingStickers premiumStickers allPremiumStickers animatedEmoji ",
    "animatedEmojiAnimations genericEmojiEffects iconStatusEmoji iconChannelStatusEmoji iconTopicEmoji ",
    "emojiGroups emojiStatusGroups emojiProfilePhotoGroups emojiStickerGroups notificationSounds peerColors ",
    "peerProfileColors starGifts savedMusicIds emojiGame cloudAITextStyles premiumPromo ",
    "autodownloadSettings webBrowserSettings chatThemes cloudTheme transcriptionModels recentInlineBots"
);

fn isolated_result(outbox: &str, effects: &str) -> String {
    let entries = REFRESH_ENTRIES.split_whitespace().map(|name| {
        format!("{{ entry := SyncCore.Refresh.Entry.{name}, due := false, inFlight := none, failures := 0, timer := none, expired := false }}")
    }).collect::<Vec<_>>().join(", ");
    [
        "{ state := { account := { policy := { gapWaitMillis := 2000, kind := SyncCore.Account.PolicyKind.mainApp }, stored := none, queue := [], status := SyncCore.SyncStatus.catchingUp, nextToken := 0, resets := 0, channelResets := SyncCore.Account.ChannelResets.none }, ",
        "channels := { policy := { limit := 100, kind := SyncCore.Channels.PolicyKind.mainApp }, channels := [], accountAsked := [], nextToken := 0 }, ",
        "chatList := { wanted := [], running := none, waiting := [], nextToken := 0 }, ",
        "history := { wanted := [], running := [], waiting := [], paused := [], nextToken := 0 }, ",
        "topicList := { wanted := [], running := [], waiting := [], nextToken := 0 }, ",
        "readState := { wanted := [], running := [], waiting := [], nextToken := 0 }, ",
        "outbox := ", outbox, ", ",
        "priority := { policy := { kind := SyncCore.Priority.PolicyKind.mainApp, capMillis := 10000 }, phase := SyncCore.Priority.Status.catchingUp, committed := false, known := false, firstPage := [], holeAbove := false, pending := [], held := false, timer := none, nextToken := 0 }, ",
        "refs := { wanted := [], running := [], waiting := [], nextToken := 0 }, ",
        "counters := { visible := [], arriving := [], asked := [], ended := [], unsettled := [], wanted := [], running := [], waiting := [], reAsk := [], reAskTimers := [], settleTimers := [], quietTimer := none, capTimer := none, nextToken := 0 }, ",
        "refresh := { entries := [", &entries, "], held := true, launched := false, nextToken := 0 } }, effects := ",
        effects, " }",
    ].concat()
}

#[test]
fn complete_results_keep_every_unrelated_domain_at_launch_defaults_during_a_write() {
    let actual = common::run(
        "SyncEdges",
        &[
            "result:story",
            "result:story,ack",
            "result:story,ack,done",
            "result:ack",
        ],
    );
    let entry = "{ slot := { tag := SyncCore.Outbox.Tag.viewedStories, key := SyncCore.Outbox.EntryKey.peer 8 }, first := 9, last := 9 }";
    let request = format!("{{ wanted := [], running := [{{ token := {{ n := 0 }}, entry := {entry}, failures := 0, stage := SyncCore.Outbox.Stage.request, request := {{ n := 0 }} }}], waiting := [], nextToken := 1 }}");
    let commit = format!("{{ wanted := [], running := [{{ token := {{ n := 1 }}, entry := {entry}, failures := 0, stage := SyncCore.Outbox.Stage.committing, request := {{ n := 0 }} }}], waiting := [], nextToken := 2 }}");
    let send = format!(
        "#[SyncCore.Sync.Effect.outbox (SyncCore.Outbox.Effect.send {{ n := 0 }} {entry})]"
    );
    let write = format!("#[SyncCore.Sync.Effect.outbox (SyncCore.Outbox.Effect.commit {{ n := 1 }} {{ n := 0 }} (SyncCore.Outbox.Plan.applied {entry} 37))]");
    assert_eq!(
        actual,
        [
            isolated_result(&request, &send),
            isolated_result(&commit, &write),
            isolated_result(
                "{ wanted := [], running := [], waiting := [], nextToken := 2 }",
                "#[]"
            ),
            isolated_result(
                "{ wanted := [], running := [], waiting := [], nextToken := 0 }",
                "#[]"
            ),
        ]
    );
}

#[test]
fn all_eleven_input_and_effect_discriminants_preserve_nested_domains_and_output_order() {
    let actual = common::run("SyncEdges", &[
        "route:launch,open,root,history,topics,read,story,chain,refs,counter,held,clear,forget,remove,later,ack,cap,release",
        "route:chain,held,tick,idle,due",
    ]);
    assert_eq!(
        actual,
        [
            concat!(
                "0.0>0.0;1.5>1.0;2.0>2.0;3.0>3.0;4.0>4.0;5.0>5.0;6.0>6.0;",
                "7.0>7.0+7.3;8.0>8.0;9.3>9.0;10.0>;2.1>2.3;5.2>5.3;8.1>8.3;",
                "6.0>6.3+6.0;6.2>;7.5>7.1;10.3>10.0+10.1+10.0+10.1+10.0+10.1+10.0+10.1"
            ),
            "7.0>7.0+7.3;10.0>;10.6>;7.2>7.2+7.1;10.1>",
        ]
    );
}

#[test]
fn priority_release_requires_host_forwarding_and_refresh_leases_share_only_refresh_tokens() {
    let actual = common::run(
        "SyncEdges",
        &[
            "effects:chain,held,idle",
            "effects:chain,held,idle,due",
            "effects:chain,held,idle,release",
            "effects:chain,held,idle,release,cap",
            "effects:chain,held,idle,release,cap,tick",
        ],
    );
    let pair = |token: u32, entry: &str, hash: bool| {
        format!("SyncCore.Sync.Effect.refresh (SyncCore.Refresh.Effect.send {{ n := {token} }} (SyncCore.Refresh.Entry.{entry}) {hash}), SyncCore.Sync.Effect.refresh (SyncCore.Refresh.Effect.startTimer {{ n := {token} }} 30000)")
    };
    let initial = [
        pair(0, "appConfiguration", true),
        pair(1, "termsOfService", false),
        pair(2, "appUpdate", false),
        pair(3, "promoData", false),
    ]
    .join(", ");
    assert_eq!(actual, [
        "#[SyncCore.Sync.Effect.priority (SyncCore.Priority.Effect.status (SyncCore.Priority.Status.idle)), SyncCore.Sync.Effect.priority (SyncCore.Priority.Effect.release (SyncCore.Priority.Class.background) false)]".to_owned(),
        "#[]".to_owned(), format!("#[{initial}]"), "#[]".to_owned(),
        format!("#[{}]", pair(4, "contactBirthdays", false)),
    ]);
}

#[test]
fn step_identity_distinguishes_equal_state_with_different_last_effects_and_payloads() {
    let actual = common::run(
        "SyncEdges",
        &[
            "same:ack:done",
            "same:story,ack:story,other",
            "state:story,ack:story,other",
            "same:story,ack,done:story,other,done",
            "same:story,ack,done:ack",
            "same:read,refs:refs,read",
            "state:read,refs:refs,read",
            "same:read,refs,done:refs,read,done",
            "state:chain,held,idle:chain,held,idle,release",
            "same:story,later,ack:story,later,done",
            "same:story,later:story,later,ack",
            "same:root,clear,done:refs,remove,done",
            "same:history,story,ack:story,history,ack",
        ],
    );
    assert_eq!(
        actual,
        [
            "true", "false", "true", "true", "false", "false", "true", "true", "false", "true",
            "false", "false", "true",
        ]
    );
}

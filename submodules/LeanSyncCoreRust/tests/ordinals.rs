mod common;

fn check_lean_of_nat(declarations: &[(&str, &str)]) {
    let mut inputs = Vec::new();
    let mut expected = Vec::new();
    for (name, constructors) in declarations {
        let names: Vec<_> = constructors.split_whitespace().collect();
        for (ordinal, &constructor) in names.iter().enumerate() {
            inputs.push(format!("{name}:{ordinal}"));
            expected.push(constructor);
        }
        let last = *names.last().unwrap();
        for overflow in [
            names.len().to_string(),
            "18446744073709551616".to_owned(),
            "340282366920938463463374607431768211456".to_owned(),
        ] {
            inputs.push(format!("{name}:{overflow}"));
            expected.push(last);
        }
    }
    let args: Vec<_> = inputs.iter().map(String::as_str).collect();
    let actual = common::run("Ordinals", &args);
    assert_eq!(actual.len(), expected.len());
    for ((input, output), constructor) in args.iter().zip(actual).zip(expected) {
        assert_eq!(output, constructor, "Lean ofNat for {input}");
    }
}

#[test]
fn refresh_entries_end_in_recent_inline_bots_even_beyond_machine_word_size() {
    check_lean_of_nat(&[(
        "Refresh.Entry",
        "
        appConfiguration termsOfService appUpdate promoData contactBirthdays
        globalNotificationSettings archiveStats suggestedChatListFilters joinedCommunities
        availableReactions attachMenuBots messageEffects recentReactions topReactions
        defaultTagReactions recentStatusEmoji featuredStatusEmoji featuredChannelStatusEmoji
        uniqueStarGifts profilePhotoEmoji groupPhotoEmoji backgroundIconEmoji
        disabledChannelStatusEmoji greetingStickers premiumStickers allPremiumStickers
        animatedEmoji animatedEmojiAnimations genericEmojiEffects iconStatusEmoji
        iconChannelStatusEmoji iconTopicEmoji emojiGroups emojiStatusGroups
        emojiProfilePhotoGroups emojiStickerGroups notificationSounds peerColors
        peerProfileColors starGifts savedMusicIds emojiGame cloudAITextStyles premiumPromo
        autodownloadSettings webBrowserSettings chatThemes cloudTheme transcriptionModels
        recentInlineBots
    ",
    )]);
}

#[test]
fn outbox_tags_and_policy_enums_have_independent_constructor_orders() {
    check_lean_of_nat(&[
        ("Outbox.Tag", "
            pinnedChats pinnedSavedChats groupedPeers installedStickers installedMasks
            installedEmoji featuredSeen savedStickers savedGifs recentStickers consumeContents
            drafts cloudRemove viewedStories chatListFilters appLog peerStories localization emojiKeywords
        "),
        ("Outbox.KeyKind", "global peer thread folder language"),
        ("Outbox.Coalescing", "replace replaceKeepBase keepHighest union append keepExisting onePendingSync"),
        ("Outbox.Merge", "threeWay serverWins lastWriter fireAndForget apply"),
        ("Outbox.Stage", "request committing"),
    ]);
}

#[test]
fn one_machine_and_scheduler_keep_priority_and_scheduling_classes_distinct() {
    check_lean_of_nat(&[
        ("One.Domain", "account channels chatList history topicList readState outbox priority refs counters refresh"),
        ("One.BeforeStart", "runs dropped kept"),
        ("One.ClockKind", "up connected"),
        ("Priority.Class", "catchUp visible outbox refs background"),
        ("Priority.Status", "catchingUp chatListCurrent idle"),
        ("Priority.PolicyKind", "mainApp notificationExtension"),
        ("Sched.Class", "catchUp visible edit refs background pull"),
        ("Sched.Order", "newestFirst oldestFirst ranked table"),
        ("Sched.Requeue", "keep front back backIfShown"),
    ]);
}

#[test]
fn account_and_channels_have_different_plan_origins_and_shared_policy_order() {
    check_lean_of_nat(&[
        ("SyncStatus", "catchingUp idle"),
        ("Account.FollowUp", "apply awaitGap poll"),
        ("Account.PlanOrigin", "batch difference"),
        ("Account.PolicyKind", "mainApp notificationExtension"),
        ("Channels.PlanOrigin", "push difference tooLong reset"),
        ("Channels.PolicyKind", "mainApp notificationExtension"),
    ]);
}

#[test]
fn list_and_history_commits_saturate_at_their_own_rejection_outcome() {
    check_lean_of_nat(&[
        ("ChatList.CommitResult", "applied holeGone"),
        ("TopicList.CommitResult", "applied boundaryMoved"),
        (
            "History.Source",
            "opener view sparse thread preload validation",
        ),
        ("History.CommitResult", "applied stale guarded raced"),
        ("ReadState.CommitResult", "applied superseded"),
        ("Refs.CommitResult", "applied tooOld"),
    ]);
}

#[test]
fn reference_and_counter_kinds_and_request_stages_follow_declaration_order() {
    check_lean_of_nat(&[
        ("Counters.Kind", "mention reaction pollVote"),
        ("Refs.Kind", "reply message story topic emoji"),
        ("Counters.Stage", "request committing"),
        ("Refs.Stage", "request committing"),
        ("ReadState.Stage", "request committing"),
    ]);
}

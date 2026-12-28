mod common;

const RULES: &[(&str, Option<u64>, bool, bool)] = &[
    ("appConfiguration", Some(3_600_000), false, true),
    ("termsOfService", Some(3_600_000), false, false),
    ("appUpdate", Some(43_200_000), false, false),
    ("promoData", Some(600_000), false, false),
    ("contactBirthdays", Some(28_800_000), false, false),
    ("globalNotificationSettings", None, false, false),
    ("archiveStats", None, false, false),
    ("suggestedChatListFilters", None, false, false),
    ("joinedCommunities", None, false, false),
    ("availableReactions", Some(3_600_000), false, true),
    ("attachMenuBots", Some(7_200_000), true, false),
    ("messageEffects", Some(3_600_000), false, true),
    ("recentReactions", Some(10_800_000), true, true),
    ("topReactions", Some(10_800_000), false, true),
    ("defaultTagReactions", Some(10_800_000), false, true),
    ("recentStatusEmoji", Some(10_800_000), true, true),
    ("featuredStatusEmoji", Some(10_800_000), false, true),
    ("featuredChannelStatusEmoji", Some(10_800_000), false, true),
    ("uniqueStarGifts", Some(3_600_000), false, true),
    ("profilePhotoEmoji", Some(10_800_000), false, true),
    ("groupPhotoEmoji", Some(10_800_000), false, true),
    ("backgroundIconEmoji", Some(10_800_000), false, true),
    ("disabledChannelStatusEmoji", Some(10_800_000), false, true),
    ("greetingStickers", Some(10_800_000), false, true),
    ("premiumStickers", Some(10_800_000), false, true),
    ("allPremiumStickers", Some(10_800_000), false, true),
    ("animatedEmoji", Some(7_200_000), false, true),
    ("animatedEmojiAnimations", Some(7_200_000), false, true),
    ("genericEmojiEffects", Some(7_200_000), false, true),
    ("iconStatusEmoji", None, false, true),
    ("iconChannelStatusEmoji", None, false, true),
    ("iconTopicEmoji", None, false, true),
    ("emojiGroups", Some(3_600_000), false, true),
    ("emojiStatusGroups", Some(3_600_000), false, true),
    ("emojiProfilePhotoGroups", Some(3_600_000), false, true),
    ("emojiStickerGroups", Some(3_600_000), false, true),
    ("notificationSounds", Some(3_600_000), true, true),
    ("peerColors", Some(7_200_000), false, true),
    ("peerProfileColors", Some(7_200_000), false, true),
    ("starGifts", Some(3_600_000), false, true),
    ("savedMusicIds", Some(1_800_000), false, false),
    ("emojiGame", Some(3_600_000), true, false),
    ("cloudAITextStyles", Some(3_600_000), true, true),
    ("premiumPromo", Some(36_000_000), false, false),
    ("autodownloadSettings", Some(3_600_000), false, false),
    ("webBrowserSettings", Some(3_600_000), true, true),
    ("chatThemes", Some(3_600_000), false, true),
    ("cloudTheme", Some(3_600_000), true, false),
    ("transcriptionModels", None, false, false),
    ("recentInlineBots", None, false, false),
];

#[test]
fn catalog_assigns_each_entry_its_period_reset_trigger_and_hash_policy() {
    let actual = common::run("RefreshPayload", &["catalog", "reset"]);
    let catalog: Vec<_> = actual[0].split(',').collect();
    assert_eq!(catalog.len(), RULES.len());
    for (row, &(entry, period, reset, hash)) in catalog.iter().zip(RULES) {
        let period = period.map_or_else(|| "-".into(), |time| time.to_string());
        assert_eq!(
            *row,
            format!("{entry}/{period}/{}/{}", u8::from(reset), u8::from(hash))
        );
    }
    assert_eq!(
        actual[1],
        "attachMenuBots,recentReactions,recentStatusEmoji,notificationSounds,emojiGame,cloudAITextStyles,webBrowserSettings,cloudTheme"
    );
}

#[test]
fn launch_emits_catalog_order_and_matches_each_request_to_its_lease() {
    let actual = common::run("RefreshPayload", &["launch"]);
    let effects: Vec<_> = actual[0].split(',').collect();
    let mut outstanding = 0;
    let mut completed = 0;
    let mut next_entry = 0;
    let mut pos = 0;
    while next_entry < RULES.len() || outstanding != 0 {
        if outstanding == 4 || next_entry == RULES.len() {
            if let Some(period) = RULES[completed].1 {
                let token = pos - next_entry;
                assert_eq!(effects[pos], format!("0/{token}/{period}"));
                pos += 1;
            }
            completed += 1;
            outstanding -= 1;
        } else {
            let (entry, _, _, hash) = RULES[next_entry];
            let token = pos - next_entry;
            assert_eq!(
                effects[pos],
                format!("1/{token}/{entry}/{}", u8::from(hash))
            );
            assert_eq!(effects[pos + 1], format!("0/{token}/30000"));
            pos += 2;
            next_entry += 1;
            outstanding += 1;
        }
    }
    assert_eq!(pos, effects.len());
    assert_eq!(completed, 50);
}

#[test]
fn answer_payload_overrides_default_period_and_retains_zero_and_large_waits() {
    let actual = common::run(
        "RefreshPayload",
        &[
            "exchange:premiumPromo:-",
            "exchange:premiumPromo:17",
            "exchange:premiumPromo:0",
            "exchange:iconStatusEmoji:-",
            "exchange:recentInlineBots:18446744073709551616",
            "exchange:emojiGame:60001",
        ],
    );
    assert_eq!(
        actual,
        [
            "1/91/premiumPromo/0,0/91/30000|0/92/36000000|1/93/premiumPromo/0,0/93/30000",
            "1/91/premiumPromo/0,0/91/30000|0/92/17|1/93/premiumPromo/0,0/93/30000",
            "1/91/premiumPromo/0,0/91/30000|0/92/0|1/93/premiumPromo/0,0/93/30000",
            "1/91/iconStatusEmoji/1,0/91/30000||",
            "1/91/recentInlineBots/0,0/91/30000|0/92/18446744073709551616|1/93/recentInlineBots/0,0/93/30000",
            "1/91/emojiGame/0,0/91/30000|0/92/60001|1/93/emojiGame/0,0/93/30000",
        ]
    );
}

#[test]
fn repeated_reset_coalesces_with_an_in_flight_refresh_and_preserves_its_timer() {
    let actual = common::run(
        "RefreshPayload",
        &[
            "trace:due/cloudTheme,hold/1,reset,reset,answer/91/0,tick/91,hold/0,answer/93/-,answer/94/-,answer/95/-,answer/96/-,answer/98/-,answer/100/-,answer/102/-,tick/92,answer/104/-,tick/92",
        ],
    );
    assert_eq!(
        actual,
        [concat!(
            "1/91/cloudTheme/0,0/91/30000||||0/92/0||",
            "1/93/attachMenuBots/0,0/93/30000,1/94/recentReactions/1,0/94/30000,",
            "1/95/recentStatusEmoji/1,0/95/30000,1/96/notificationSounds/1,0/96/30000|",
            "0/97/7200000,1/98/emojiGame/0,0/98/30000|",
            "0/99/10800000,1/100/cloudAITextStyles/1,0/100/30000|",
            "0/101/10800000,1/102/webBrowserSettings/1,0/102/30000|",
            "0/103/3600000,1/104/cloudTheme/0,0/104/30000|",
            "0/105/3600000|0/106/3600000|0/107/3600000||",
            "0/108/3600000,1/109/cloudTheme/0,0/109/30000|",
        )]
    );
}

fn distinguish(kind: &str, variants: &[&str]) {
    let mut args = Vec::new();
    for a in variants {
        for b in variants {
            args.push(format!("{kind}:{a}:{b}"));
        }
    }
    let inputs: Vec<_> = args.iter().map(String::as_str).collect();
    let values = common::run("RefreshPayload", &inputs);
    for (index, value) in values.iter().enumerate() {
        let equal = index / variants.len() == index % variants.len();
        assert_eq!(
            value,
            if equal { "true" } else { "false" },
            "{}",
            args[index]
        );
    }
}

#[test]
fn inputs_distinguish_entry_boolean_token_and_optional_schedule() {
    distinguish(
        "input",
        &[
            "launch/0",
            "launch/1",
            "hold/0",
            "hold/1",
            "reset",
            "due/chatThemes",
            "due/cloudTheme",
            "answer/0/-",
            "answer/0/0",
            "answer/0/1",
            "answer/1/-",
            "answer/18446744073709551616/-",
            "fail/0",
            "fail/1",
            "tick/0",
            "tick/1",
        ],
    );
}

#[test]
fn effect_identity_and_send_classification_preserve_every_payload_field() {
    distinguish(
        "effect",
        &[
            "send/0/chatThemes/1",
            "send/0/chatThemes/0",
            "send/0/cloudTheme/1",
            "send/1/chatThemes/1",
            "timer/0/0",
            "timer/0/1",
            "timer/1/0",
        ],
    );
    let actual = common::run(
        "RefreshPayload",
        &[
            "classify:send/0/chatThemes/0",
            "classify:send/0/chatThemes/1",
            "classify:timer/0/0",
        ],
    );
    assert_eq!(actual, ["1/0/chatThemes/0", "1/0/chatThemes/1", "0/0/0"]);
}

#[test]
fn reverse_triggers_under_hold_coalesce_and_refill_in_catalog_order_after_lease_expiry() {
    let mut commands = vec!["quiet".to_string(), "hold:on".to_string()];
    let mut expected = vec!["quiet".to_string(), "-".to_string()];
    for &(name, ..) in RULES.iter().rev() {
        commands.push(format!("due:{name}"));
        expected.push("-".into());
    }
    commands.extend(["reset", "state", "hold:off"].map(String::from));
    expected.extend(["-", "state:1:1:91:0:0:50"].map(String::from));
    let sends: Vec<_> = RULES
        .iter()
        .enumerate()
        .map(|(index, &(name, _, _, hash))| {
            let token = 91 + index;
            format!("send:{token}:{name}:{}+timer:{token}:30000", u8::from(hash))
        })
        .collect();
    expected.push(sends[..4].join("+"));
    for (index, send) in sends.iter().skip(4).enumerate() {
        commands.push(format!("tick:{}", 91 + index));
        expected.push(send.clone());
    }
    commands.extend(
        [
            "state", "tick:91", "fail:91", "tick:141", "state", "tick:140", "state",
        ]
        .map(String::from),
    );
    expected.extend(
        [
            "state:1:0:141:50:4:0",
            "-",
            "timer:141:200",
            "-",
            "state:1:0:142:49:4:1",
            "send:142:appConfiguration:1+timer:142:30000",
            "state:1:0:143:50:4:0",
        ]
        .map(String::from),
    );
    assert_eq!(
        common::run("Refresh", &[&commands.join(",")]),
        [expected.join("|")]
    );
}

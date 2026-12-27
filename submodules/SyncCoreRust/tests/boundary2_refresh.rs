mod common;

#[test]
fn refresh_entry_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Refresh",
        &[
            "eq:Refresh.Entry:5:5",
            "repr:Refresh.Entry:5:5",
            "argument:Refresh.Entry:5:5",
            "match:Refresh.Entry:5:5",
            "default:Refresh.Entry:5:5",
        ],
    );
    let expected = [
        concat!(
            "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21/22/23/24/25/26/27/28/29/",
            "30/31/32/33/34/35/36/37/38/39/40/41/42/43/44/45/46/47/48/49"
        ),
        concat!(
            "SyncCore.Refresh.Entry.appConfiguration | ",
            "SyncCore.Refresh.Entry.termsOfService | SyncCore.Refresh.Entry.appUpdate | ",
            "SyncCore.Refresh.Entry.promoData | SyncCore.Refresh.Entry.contactBirthdays | ",
            "SyncCore.Refresh.Entry.globalNotificationSettings | ",
            "SyncCore.Refresh.Entry.archiveStats | ",
            "SyncCore.Refresh.Entry.suggestedChatListFilters | ",
            "SyncCore.Refresh.Entry.joinedCommunities | ",
            "SyncCore.Refresh.Entry.availableReactions | ",
            "SyncCore.Refresh.Entry.attachMenuBots | SyncCore.Refresh.Entry.messageEffects | ",
            "SyncCore.Refresh.Entry.recentReactions | SyncCore.Refresh.Entry.topReactions | ",
            "SyncCore.Refresh.Entry.defaultTagReactions | ",
            "SyncCore.Refresh.Entry.recentStatusEmoji | ",
            "SyncCore.Refresh.Entry.featuredStatusEmoji | ",
            "SyncCore.Refresh.Entry.featuredChannelStatusEmoji | ",
            "SyncCore.Refresh.Entry.uniqueStarGifts | ",
            "SyncCore.Refresh.Entry.profilePhotoEmoji | ",
            "SyncCore.Refresh.Entry.groupPhotoEmoji | ",
            "SyncCore.Refresh.Entry.backgroundIconEmoji | ",
            "SyncCore.Refresh.Entry.disabledChannelStatusEmoji | ",
            "SyncCore.Refresh.Entry.greetingStickers | ",
            "SyncCore.Refresh.Entry.premiumStickers | ",
            "SyncCore.Refresh.Entry.allPremiumStickers | ",
            "SyncCore.Refresh.Entry.animatedEmoji | ",
            "SyncCore.Refresh.Entry.animatedEmojiAnimations | ",
            "SyncCore.Refresh.Entry.genericEmojiEffects | ",
            "SyncCore.Refresh.Entry.iconStatusEmoji | ",
            "SyncCore.Refresh.Entry.iconChannelStatusEmoji | ",
            "SyncCore.Refresh.Entry.iconTopicEmoji | SyncCore.Refresh.Entry.emojiGroups | ",
            "SyncCore.Refresh.Entry.emojiStatusGroups | ",
            "SyncCore.Refresh.Entry.emojiProfilePhotoGroups | ",
            "SyncCore.Refresh.Entry.emojiStickerGroups | ",
            "SyncCore.Refresh.Entry.notificationSounds | SyncCore.Refresh.Entry.peerColors | ",
            "SyncCore.Refresh.Entry.peerProfileColors | SyncCore.Refresh.Entry.starGifts | ",
            "SyncCore.Refresh.Entry.savedMusicIds | SyncCore.Refresh.Entry.emojiGame | ",
            "SyncCore.Refresh.Entry.cloudAITextStyles | ",
            "SyncCore.Refresh.Entry.premiumPromo | ",
            "SyncCore.Refresh.Entry.autodownloadSettings | ",
            "SyncCore.Refresh.Entry.webBrowserSettings | SyncCore.Refresh.Entry.chatThemes | ",
            "SyncCore.Refresh.Entry.cloudTheme | ",
            "SyncCore.Refresh.Entry.transcriptionModels | ",
            "SyncCore.Refresh.Entry.recentInlineBots"
        ),
        concat!(
            "(SyncCore.Refresh.Entry.appConfiguration) | ",
            "(SyncCore.Refresh.Entry.termsOfService) | (SyncCore.Refresh.Entry.appUpdate) | ",
            "(SyncCore.Refresh.Entry.promoData) | ",
            "(SyncCore.Refresh.Entry.contactBirthdays) | ",
            "(SyncCore.Refresh.Entry.globalNotificationSettings) | ",
            "(SyncCore.Refresh.Entry.archiveStats) | ",
            "(SyncCore.Refresh.Entry.suggestedChatListFilters) | ",
            "(SyncCore.Refresh.Entry.joinedCommunities) | ",
            "(SyncCore.Refresh.Entry.availableReactions) | ",
            "(SyncCore.Refresh.Entry.attachMenuBots) | ",
            "(SyncCore.Refresh.Entry.messageEffects) | ",
            "(SyncCore.Refresh.Entry.recentReactions) | ",
            "(SyncCore.Refresh.Entry.topReactions) | ",
            "(SyncCore.Refresh.Entry.defaultTagReactions) | ",
            "(SyncCore.Refresh.Entry.recentStatusEmoji) | ",
            "(SyncCore.Refresh.Entry.featuredStatusEmoji) | ",
            "(SyncCore.Refresh.Entry.featuredChannelStatusEmoji) | ",
            "(SyncCore.Refresh.Entry.uniqueStarGifts) | ",
            "(SyncCore.Refresh.Entry.profilePhotoEmoji) | ",
            "(SyncCore.Refresh.Entry.groupPhotoEmoji) | ",
            "(SyncCore.Refresh.Entry.backgroundIconEmoji) | ",
            "(SyncCore.Refresh.Entry.disabledChannelStatusEmoji) | ",
            "(SyncCore.Refresh.Entry.greetingStickers) | ",
            "(SyncCore.Refresh.Entry.premiumStickers) | ",
            "(SyncCore.Refresh.Entry.allPremiumStickers) | ",
            "(SyncCore.Refresh.Entry.animatedEmoji) | ",
            "(SyncCore.Refresh.Entry.animatedEmojiAnimations) | ",
            "(SyncCore.Refresh.Entry.genericEmojiEffects) | ",
            "(SyncCore.Refresh.Entry.iconStatusEmoji) | ",
            "(SyncCore.Refresh.Entry.iconChannelStatusEmoji) | ",
            "(SyncCore.Refresh.Entry.iconTopicEmoji) | ",
            "(SyncCore.Refresh.Entry.emojiGroups) | ",
            "(SyncCore.Refresh.Entry.emojiStatusGroups) | ",
            "(SyncCore.Refresh.Entry.emojiProfilePhotoGroups) | ",
            "(SyncCore.Refresh.Entry.emojiStickerGroups) | ",
            "(SyncCore.Refresh.Entry.notificationSounds) | ",
            "(SyncCore.Refresh.Entry.peerColors) | ",
            "(SyncCore.Refresh.Entry.peerProfileColors) | ",
            "(SyncCore.Refresh.Entry.starGifts) | (SyncCore.Refresh.Entry.savedMusicIds) | ",
            "(SyncCore.Refresh.Entry.emojiGame) | ",
            "(SyncCore.Refresh.Entry.cloudAITextStyles) | ",
            "(SyncCore.Refresh.Entry.premiumPromo) | ",
            "(SyncCore.Refresh.Entry.autodownloadSettings) | ",
            "(SyncCore.Refresh.Entry.webBrowserSettings) | ",
            "(SyncCore.Refresh.Entry.chatThemes) | (SyncCore.Refresh.Entry.cloudTheme) | ",
            "(SyncCore.Refresh.Entry.transcriptionModels) | ",
            "(SyncCore.Refresh.Entry.recentInlineBots)"
        ),
        concat!(
            "appConfiguration,termsOfService,appUpdate,promoData,contactBirthdays,",
            "globalNotificationSettings,archiveStats,suggestedChatListFilters,",
            "joinedCommunities,availableReactions,attachMenuBots,messageEffects,",
            "recentReactions,topReactions,defaultTagReactions,recentStatusEmoji,",
            "featuredStatusEmoji,featuredChannelStatusEmoji,uniqueStarGifts,",
            "profilePhotoEmoji,groupPhotoEmoji,backgroundIconEmoji,",
            "disabledChannelStatusEmoji,greetingStickers,premiumStickers,allPremiumStickers,",
            "animatedEmoji,animatedEmojiAnimations,genericEmojiEffects,iconStatusEmoji,",
            "iconChannelStatusEmoji,iconTopicEmoji,emojiGroups,emojiStatusGroups,",
            "emojiProfilePhotoGroups,emojiStickerGroups,notificationSounds,peerColors,",
            "peerProfileColors,starGifts,savedMusicIds,emojiGame,cloudAITextStyles,",
            "premiumPromo,autodownloadSettings,webBrowserSettings,chatThemes,cloudTheme,",
            "transcriptionModels,recentInlineBots"
        ),
        concat!(
            "SyncCore.Refresh.Entry.appConfiguration | ",
            "SyncCore.Refresh.Entry.appConfiguration"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn refresh_rule_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Refresh",
        &[
            "eq:Refresh.Rule:5:5",
            "repr:Refresh.Rule:5:5",
            "argument:Refresh.Rule:5:5",
            "default:Refresh.Rule:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "{ period := some 5, pushSignalled := true, sendsHash := true } | ",
            "{ period := none, pushSignalled := false, sendsHash := false }"
        ),
        concat!(
            "{ period := some 5, pushSignalled := true, sendsHash := true } | ",
            "{ period := none, pushSignalled := false, sendsHash := false }"
        ),
        concat!(
            "{ period := none, pushSignalled := false, sendsHash := false } | ",
            "{ period := none, pushSignalled := false, sendsHash := false }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn refresh_input_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Refresh",
        &[
            "eq:Refresh.Input:5:5",
            "repr:Refresh.Input:5:5",
            "argument:Refresh.Input:5:5",
            "match:Refresh.Input:5:5",
            "default:Refresh.Input:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14",
        concat!(
            "SyncCore.Refresh.Input.launched true | SyncCore.Refresh.Input.launched false | ",
            "SyncCore.Refresh.Input.due (SyncCore.Refresh.Entry.appConfiguration) | ",
            "SyncCore.Refresh.Input.sessionReset | SyncCore.Refresh.Input.held true | ",
            "SyncCore.Refresh.Input.held false | ",
            "SyncCore.Refresh.Input.answered { n := 5 } (some 6) | ",
            "SyncCore.Refresh.Input.answered { n := 5 } none | ",
            "SyncCore.Refresh.Input.failed { n := 5 } | ",
            "SyncCore.Refresh.Input.timerFired { n := 5 }"
        ),
        concat!(
            "(SyncCore.Refresh.Input.launched true) | ",
            "(SyncCore.Refresh.Input.launched false) | ",
            "(SyncCore.Refresh.Input.due (SyncCore.Refresh.Entry.appConfiguration)) | ",
            "(SyncCore.Refresh.Input.sessionReset) | (SyncCore.Refresh.Input.held true) | ",
            "(SyncCore.Refresh.Input.held false) | ",
            "(SyncCore.Refresh.Input.answered { n := 5 } (some 6)) | ",
            "(SyncCore.Refresh.Input.answered { n := 5 } none) | ",
            "(SyncCore.Refresh.Input.failed { n := 5 }) | ",
            "(SyncCore.Refresh.Input.timerFired { n := 5 })"
        ),
        "launched,due,sessionReset,held,answered,failed,timerFired",
        "SyncCore.Refresh.Input.launched false | SyncCore.Refresh.Input.launched false",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn refresh_effect_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Refresh",
        &[
            "eq:Refresh.Effect:5:5",
            "repr:Refresh.Effect:5:5",
            "argument:Refresh.Effect:5:5",
            "match:Refresh.Effect:5:5",
            "default:Refresh.Effect:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6",
        concat!(
            "SyncCore.Refresh.Effect.send { n := 5 } (SyncCore.Refresh.Entry.appConfiguration) true | ",
            "SyncCore.Refresh.Effect.send { n := 5 } (SyncCore.Refresh.Entry.appConfiguration) false | ",
            "SyncCore.Refresh.Effect.startTimer { n := 5 } 6"
        ),
        concat!(
            "(SyncCore.Refresh.Effect.send { n := 5 } (SyncCore.Refresh.Entry.appConfiguration) true) | ",
            "(SyncCore.Refresh.Effect.send { n := 5 } (SyncCore.Refresh.Entry.appConfiguration) false) | ",
            "(SyncCore.Refresh.Effect.startTimer { n := 5 } 6)"
        ),
        "send,startTimer",
        concat!(
            "SyncCore.Refresh.Effect.send { n := 0 } (SyncCore.Refresh.Entry.appConfiguration) false | ",
            "SyncCore.Refresh.Effect.send { n := 0 } (SyncCore.Refresh.Entry.appConfiguration) false"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn refresh_entry_state_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Refresh",
        &[
            "eq:Refresh.EntryState:5:5",
            "repr:Refresh.EntryState:5:5",
            "argument:Refresh.EntryState:5:5",
            "default:Refresh.EntryState:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8",
        concat!(
            "{ entry := SyncCore.Refresh.Entry.appConfiguration, due := true, ",
            "inFlight := some { n := 7 }, failures := 8, timer := some { n := 9 }, ",
            "expired := true } | { entry := SyncCore.Refresh.Entry.appConfiguration, ",
            "due := false, inFlight := none, failures := 8, timer := none, expired := false }"
        ),
        concat!(
            "{ entry := SyncCore.Refresh.Entry.appConfiguration, due := true, ",
            "inFlight := some { n := 7 }, failures := 8, timer := some { n := 9 }, ",
            "expired := true } | { entry := SyncCore.Refresh.Entry.appConfiguration, ",
            "due := false, inFlight := none, failures := 8, timer := none, expired := false }"
        ),
        concat!(
            "{ entry := SyncCore.Refresh.Entry.appConfiguration, due := false, ",
            "inFlight := none, failures := 0, timer := none, expired := false } | ",
            "{ entry := SyncCore.Refresh.Entry.appConfiguration, due := false, ",
            "inFlight := none, failures := 0, timer := none, expired := false }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn refresh_state_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Refresh",
        &[
            "eq:Refresh.State:5:5",
            "repr:Refresh.State:5:5",
            "argument:Refresh.State:5:5",
            "default:Refresh.State:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6",
        concat!(
            "{ entries := [{ entry := SyncCore.Refresh.Entry.appConfiguration, due := true, ",
            "inFlight := some { n := 7 }, failures := 8, timer := some { n := 9 }, ",
            "expired := true }], held := true, launched := true, nextToken := 8 } | ",
            "{ entries := [], held := false, launched := false, nextToken := 8 } | ",
            "{ entries := [{ entry := SyncCore.Refresh.Entry.appConfiguration, due := true, ",
            "inFlight := some { n := 7 }, failures := 8, timer := some { n := 9 }, ",
            "expired := true }, { entry := SyncCore.Refresh.Entry.termsOfService, ",
            "due := true, inFlight := some { n := 7 }, failures := 8, ",
            "timer := some { n := 9 }, expired := true }], held := true, launched := true, ",
            "nextToken := 8 }"
        ),
        concat!(
            "{ entries := [{ entry := SyncCore.Refresh.Entry.appConfiguration, due := true, ",
            "inFlight := some { n := 7 }, failures := 8, timer := some { n := 9 }, ",
            "expired := true }], held := true, launched := true, nextToken := 8 } | ",
            "{ entries := [], held := false, launched := false, nextToken := 8 } | ",
            "{ entries := [{ entry := SyncCore.Refresh.Entry.appConfiguration, due := true, ",
            "inFlight := some { n := 7 }, failures := 8, timer := some { n := 9 }, ",
            "expired := true }, { entry := SyncCore.Refresh.Entry.termsOfService, ",
            "due := true, inFlight := some { n := 7 }, failures := 8, ",
            "timer := some { n := 9 }, expired := true }], held := true, launched := true, ",
            "nextToken := 8 }"
        ),
        concat!(
            "{ entries := [], held := true, launched := false, nextToken := 0 } | ",
            "{ entries := [], held := true, launched := false, nextToken := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn refresh_stepped_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Refresh",
        &[
            "eq:Refresh.Stepped:5:5",
            "repr:Refresh.Stepped:5:5",
            "argument:Refresh.Stepped:5:5",
            "default:Refresh.Stepped:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "{ state := { entries := [{ entry := SyncCore.Refresh.Entry.appConfiguration, ",
            "due := true, inFlight := some { n := 7 }, failures := 8, ",
            "timer := some { n := 9 }, expired := true }], held := true, launched := true, ",
            "nextToken := 8 }, ",
            "effects := #[SyncCore.Refresh.Effect.send { n := 6 } (SyncCore.Refresh.Entry.appConfiguration) true] } | ",
            "{ state := { entries := [{ entry := SyncCore.Refresh.Entry.appConfiguration, ",
            "due := true, inFlight := some { n := 7 }, failures := 8, ",
            "timer := some { n := 9 }, expired := true }], held := true, launched := true, ",
            "nextToken := 8 }, effects := #[] } | ",
            "{ state := { entries := [{ entry := SyncCore.Refresh.Entry.appConfiguration, ",
            "due := true, inFlight := some { n := 7 }, failures := 8, ",
            "timer := some { n := 9 }, expired := true }], held := true, launched := true, ",
            "nextToken := 8 }, ",
            "effects := #[SyncCore.Refresh.Effect.send { n := 6 } (SyncCore.Refresh.Entry.appConfiguration) true, ",
            "SyncCore.Refresh.Effect.send { n := 7 } (SyncCore.Refresh.Entry.appConfiguration) true] }"
        ),
        concat!(
            "{ state := { entries := [{ entry := SyncCore.Refresh.Entry.appConfiguration, ",
            "due := true, inFlight := some { n := 7 }, failures := 8, ",
            "timer := some { n := 9 }, expired := true }], held := true, launched := true, ",
            "nextToken := 8 }, ",
            "effects := #[SyncCore.Refresh.Effect.send { n := 6 } (SyncCore.Refresh.Entry.appConfiguration) true] } | ",
            "{ state := { entries := [{ entry := SyncCore.Refresh.Entry.appConfiguration, ",
            "due := true, inFlight := some { n := 7 }, failures := 8, ",
            "timer := some { n := 9 }, expired := true }], held := true, launched := true, ",
            "nextToken := 8 }, effects := #[] } | ",
            "{ state := { entries := [{ entry := SyncCore.Refresh.Entry.appConfiguration, ",
            "due := true, inFlight := some { n := 7 }, failures := 8, ",
            "timer := some { n := 9 }, expired := true }], held := true, launched := true, ",
            "nextToken := 8 }, ",
            "effects := #[SyncCore.Refresh.Effect.send { n := 6 } (SyncCore.Refresh.Entry.appConfiguration) true, ",
            "SyncCore.Refresh.Effect.send { n := 7 } (SyncCore.Refresh.Entry.appConfiguration) true] }"
        ),
        concat!(
            "{ state := { entries := [], held := true, launched := false, nextToken := 0 }, ",
            "effects := #[] } | { state := { entries := [], held := true, launched := false, ",
            "nextToken := 0 }, effects := #[] }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn every_entry_keeps_its_period_push_and_hash_rule() {
    let actual = common::run("Boundary2Refresh", &["rules:5"]);
    let expected = [
        concat!(
            "appConfiguration:3600000h termsOfService:3600000 appUpdate:43200000 promoData:600000 contactBirthdays:28800000 globalNotificationSettings:0 archiveStats:0 suggestedChatListFilters:0 joinedCommunities:0 availableReactions:3600000h attachMenuBots:7200000p messageEffects:3600000h recentReactions:10800000ph topReactions:10800000h defaultTagReactions:10800000h recentStatusEmoji:10800000ph featuredStatusEmoji:10800000h featuredChannelStatusEmoji:10800000h uniqueStarGifts:3600000h profilePhotoEmoji:10800000h groupPhotoEmoji:10800000h backgroundIconEmoji:10800000h disabledChannelStatusEmoji:10800000h greetingStickers:10800000h premiumStickers:10800000h allPremiumStickers:10800000h animatedEmoji:7200000h animatedEmojiAnimations:7200000h genericEmojiEffects:7200000h iconStatusEmoji:0h iconChannelStatusEmoji:0h iconTopicEmoji:0h emojiGroups:3600000h emojiStatusGroups:3600000h emojiProfilePhotoGroups:3600000h emojiStickerGroups:3600000h notificationSounds:3600000ph peerColors:7200000h peerProfileColors:7200000h starGifts:3600000h savedMusicIds:1800000 emojiGame:3600000p cloudAITextStyles:3600000ph premiumPromo:36000000 autodownloadSettings:3600000 webBrowserSettings:3600000ph chatThemes:3600000h cloudTheme:3600000p transcriptionModels:0 recentInlineBots:0 [true, ",
            "false]"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn lookups_timers_and_single_starts_respect_slots_and_leases() {
    let actual = common::run("Boundary2Refresh", &["pieces:5"]);
    let expected = [concat!(
        "[[appConfiguration, -, appConfiguration], [promoData, -, promoData], [-, -, ",
        "-]] [5, 0, 0] appUpdate | ",
        "timer 4 77 => held=false launched=true n5 waiting=46 [appConfiguration:false,0,",
        "0,-,false;termsOfService:false,1,0,-,false;appUpdate:false,2,0,4,",
        "false;promoData:false,3,0,-,false] | ",
        " => held=false launched=true n4 waiting=46 [appConfiguration:false,0,0,-,",
        "false;termsOfService:false,1,0,-,false;appUpdate:false,2,0,-,",
        "false;promoData:false,3,0,-,false] | send 4 contactBirthdays false,",
        "timer 4 30000 => held=false launched=true n5 waiting=45 [appConfiguration:false,",
        "0,0,-,false;termsOfService:false,1,0,-,false;appUpdate:false,2,0,-,",
        "false;promoData:false,3,0,-,true;contactBirthdays:false,4,0,-,false] | ",
        " => held=false launched=true n4 waiting=46 [appConfiguration:false,0,0,-,",
        "false;termsOfService:false,1,0,-,false;appUpdate:false,2,0,-,",
        "false;promoData:false,3,0,-,true] |  => held=false launched=true n4 waiting=0 []"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn stepping_the_machine_traces_hold_lease_retry_and_schedule() {
    let actual = common::run("Boundary2Refresh", &["consume:5"]);
    let expected = [concat!(
        " => held=true launched=false n0 waiting=1 [] | ",
        " => held=true launched=true n0 waiting=50 [] | send 0 appConfiguration true,",
        "timer 0 30000,send 1 termsOfService false,timer 1 30000,send 2 appUpdate false,",
        "timer 2 30000,send 3 promoData false,",
        "timer 3 30000 => held=false launched=true n4 waiting=46 [appConfiguration:false,",
        "0,0,-,false;termsOfService:false,1,0,-,false;appUpdate:false,2,0,-,",
        "false;promoData:false,3,0,-,false] | send 4 contactBirthdays false,",
        "timer 4 30000 => held=false launched=true n5 waiting=45 [appConfiguration:false,",
        "0,0,-,false;termsOfService:false,1,0,-,false;appUpdate:false,2,0,-,",
        "false;promoData:false,3,0,-,true;contactBirthdays:false,4,0,-,false] | ",
        "timer 5 200,send 6 globalNotificationSettings false,",
        "timer 6 30000 => held=false launched=true n7 waiting=44 [appConfiguration:false,",
        "-,1,5,false;termsOfService:false,1,0,-,false;appUpdate:false,2,0,-,",
        "false;promoData:false,3,0,-,true;contactBirthdays:false,4,0,-,",
        "false;globalNotificationSettings:false,6,0,-,false] | timer 7 5,",
        "send 8 archiveStats false,",
        "timer 8 30000 => held=false launched=true n9 waiting=43 [appConfiguration:false,",
        "-,1,5,false;termsOfService:false,-,0,7,false;appUpdate:false,2,0,-,",
        "false;promoData:false,3,0,-,true;contactBirthdays:false,4,0,-,",
        "false;globalNotificationSettings:false,6,0,-,false;archiveStats:false,8,0,-,",
        "false] | timer 9 43200000,send 10 suggestedChatListFilters false,",
        "timer 10 30000 => held=false launched=true n11 waiting=42 [appConfiguration:false,",
        "-,1,5,false;termsOfService:false,-,0,7,false;appUpdate:false,-,0,9,",
        "false;promoData:false,3,0,-,true;contactBirthdays:false,4,0,-,",
        "false;globalNotificationSettings:false,6,0,-,false;archiveStats:false,8,0,-,",
        "false;suggestedChatListFilters:false,10,0,-,false] | ",
        " => held=false launched=true n11 waiting=42 [appConfiguration:false,-,1,5,",
        "false;termsOfService:false,-,0,7,false;appUpdate:false,-,0,9,",
        "false;promoData:false,3,0,-,true;contactBirthdays:false,4,0,-,",
        "false;globalNotificationSettings:false,6,0,-,false;archiveStats:false,8,0,-,",
        "false;suggestedChatListFilters:false,10,0,-,false] | ",
        " => held=false launched=true n11 waiting=42 [appConfiguration:false,-,1,5,",
        "false;termsOfService:false,-,0,7,false;appUpdate:false,-,0,9,",
        "false;promoData:false,3,0,-,true;contactBirthdays:false,4,0,-,",
        "false;globalNotificationSettings:false,6,0,-,false;archiveStats:false,8,0,-,",
        "false;suggestedChatListFilters:false,10,0,-,false] | ",
        " => held=false launched=true n11 waiting=42 [appConfiguration:false,-,1,5,",
        "false;termsOfService:false,-,0,7,false;appUpdate:false,-,0,9,",
        "false;promoData:false,3,0,-,true;contactBirthdays:false,4,0,-,",
        "false;globalNotificationSettings:false,6,0,-,false;archiveStats:false,8,0,-,",
        "false;suggestedChatListFilters:false,10,0,-,false]"
    )];
    assert_eq!(actual, expected);
}

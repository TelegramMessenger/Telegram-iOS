use serde_json::{json, Value};

type Bytes = Vec<u8>;
const REPORT: &str = "account.reportPeer";
const PHOTO: &str = "account.reportProfilePhoto";
const SPAM: &str = "messages.reportSpam";
const ENCRYPTED: &str = "messages.reportEncryptedSpam";
const HIDE: &str = "messages.hidePeerSettingsBar";
const NOT_SPAM: &str = "messages.reportNotSpam";
const REACTION: &str = "messages.reportReaction";
const BLOCK: &str = "contacts.blockFromReplies";
const NOTIFY: &str = "account.updateNotifySettings";
const YES: u32 = 0x997275b5;
const NO: u32 = 0xbc799737;
const VECTOR: u32 = 0x1cb5c415;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn text(s: &str) -> Bytes {
    assert!(s.len() < 254);
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn user(id: u32) -> Value {
    json!({"peer":[0,id],"name":"Fixture","hash":id+1000,"bot":false})
}
fn group(id: u32) -> Value {
    json!({"peer":[1,id],"name":"Group"})
}
fn channel(id: u32) -> Value {
    json!({"peer":[2,id],"name":"Forum","hash":id+2000})
}
fn secret(id: u32, regular: u32) -> Value {
    json!({"peer":[3,id],"name":"","hash":id+4000,"user":[0,regular]})
}
fn input_user(id: u32) -> Bytes {
    words(&[0xdde8a54c, id, 0, id + 1000, 0])
}
fn input_channel(id: u32) -> Bytes {
    words(&[0x27bcbbfc, id, 0, id + 2000, 0])
}
fn call(method: u32, peer: Bytes) -> Bytes {
    [words(&[method]), peer].concat()
}
fn check(cases: Vec<(Value, Value, Value, Value, Value)>) {
    super::require_linked_backend();
    let mut inputs = vec![];
    let mut expected = vec![];
    for (peers, replies, actions, trace, requests) in cases {
        let methods: Vec<_> = requests.as_object().unwrap().keys().collect();
        inputs.push(json!({"peers":peers,"replies":replies,"actions":actions,"methods":methods}));
        expected.push(json!({"trace":trace,"requests":requests}));
    }
    assert_eq!(
        crate::common::batch("linked-peer_reports", &inputs),
        expected
    );
}

#[test]
fn report_reasons_and_empty_photo_reference_preserve_status_across_false_and_error_replies() {
    let reasons: [(&str, u32); 10] = [
        ("spam", 0x58dbcab8),
        ("fake", 0xf5ddd6e7),
        ("violence", 0x1e22c78d),
        ("porno", 0x2e59d922),
        ("childAbuse", 0xadf44ee3),
        ("copyright", 0x9b89f93a),
        ("irrelevantLocation", 0xdbd4feed),
        ("illegalDrugs", 0x0a8eb2be),
        ("personalDetails", 0x9ec7863d),
        ("custom", 0xc1e4a2b1),
    ];
    let message = "Review ☃️";
    let status = json!([10, "Retained", null]);
    let mut actions = vec![json!(["cache", [0, 31], "user", status])];
    let mut reports = vec![];
    for (name, code) in reasons {
        actions.push(json!(["report", [0, 31], name, message, null]));
        reports.push(
            [
                call(0xc5ba3d86, input_user(31)),
                words(&[code]),
                text(message),
            ]
            .concat(),
        );
    }
    actions.extend([
        json!(["report", [0, 999], "spam", "", null]),
        json!(["photo", [0, 31], "fake", "", null]),
        json!(["photo", [0, 31], "personalDetails", message, null]),
        json!(["photo", [0, 999], "fake", "", null]),
        json!(["status", [0, 31]]),
    ]);
    let photos = [(0xf5ddd6e7, ""), (0x9ec7863d, message)].map(|(reason, body)| {
        [
            call(0xfa8cc6f5, input_user(31)),
            words(&[0x1cd7bf0d, reason]),
            text(body),
        ]
        .concat()
    });
    let mut replies = vec![json!(words(&[YES])); 10];
    replies[1] = json!(words(&[NO]));
    replies[2] = json!("INVALID");
    let mut trace = vec![json!(true); 14];
    trace.push(status);
    check(vec![(
        json!([user(31)]),
        json!({(REPORT):replies,(PHOTO):[words(&[NO]),"INVALID"]}),
        json!(actions),
        json!(trace),
        json!({(REPORT):reports,(PHOTO):photos}),
    )]);
}

#[test]
fn spam_clears_flags_on_either_boolean_preserves_metadata_and_ignores_rpc_errors() {
    let original = json!([522, "Keep", 45]);
    let cleared = json!([0, "Keep", 45]);
    let ordinary = [
        input_user(41),
        input_user(41),
        words(&[0x35a95cb9, 42, 0]),
        input_channel(43),
    ]
    .map(|peer| call(0xcf1592db, peer));
    let encrypted = words(&[0x4b0c8c0f, 0xf141b5e1, 44, 4044, 0]);
    check(vec![(
        json!([user(41), group(42), channel(43), secret(44, 41)]),
        json!({(SPAM):["INVALID",words(&[NO]),words(&[YES]),words(&[YES])],(ENCRYPTED):["INVALID",words(&[NO])]}),
        json!([
            ["cache", [0, 41], "user", original],
            ["cache", [1, 42], "group", original],
            ["cache", [2, 43], "channel", null],
            ["cache", [3, 44], "user", original],
            ["spam", [0, 41], null],
            ["status", [0, 41]],
            ["spam", [0, 41], null],
            ["status", [0, 41]],
            ["spam", [1, 42], null],
            ["status", [1, 42]],
            ["spam", [2, 43], null],
            ["status", [2, 43]],
            ["spam", [3, 44], null],
            ["status", [3, 44]],
            ["spam", [3, 44], null],
            ["status", [3, 44]],
            ["spam", [0, 999], null],
            ["status", [0, 999]]
        ]),
        json!([
            true,
            original,
            true,
            cleared,
            true,
            cleared,
            true,
            [0, null, null],
            true,
            original,
            true,
            cleared,
            true,
            null
        ]),
        json!({(SPAM):ordinary,(ENCRYPTED):[encrypted,encrypted]}),
    )]);
}

#[test]
fn encrypted_reports_leave_secret_cache_intact_and_absent_user_cache_is_not_created() {
    let original = json!([522, "Keep", 45]);
    let mut cases = vec![];
    for reply in [YES, NO] {
        cases.push((json!([user(41),secret(44,41)]),json!({(SPAM):[words(&[reply])],(ENCRYPTED):[words(&[reply])]}),
            json!([["cache",[3,44],"secret",original],["spam",[3,44],null],["status",[3,44]],["spam",[0,41],null],["status",[0,41]]]),
            json!([true,original,true,null]),json!({(SPAM):[call(0xcf1592db,input_user(41))],(ENCRYPTED):[words(&[0x4b0c8c0f,0xf141b5e1,44,4044,0])]})));
    }
    check(cases);
}

#[test]
fn bot_invitation_requires_inviter_report_permission_and_access_hash_and_consumes_permission_once()
{
    let bot = json!({"peer":[0,51],"name":"Bot","hash":1051,"bot":true});
    let unavailable = json!({"peer":[0,52],"name":"Unavailable","hash":null,"bot":true});
    let initial = json!([10, "Retained", 57]);
    let request = call(0xcf1592db, input_user(51));
    check(vec![(
        json!([bot, unavailable, user(53)]),
        json!({(SPAM):[words(&[NO]),"INVALID",words(&[YES])]}),
        json!([
            ["cache", [0, 53], "user", initial],
            ["cache", [0, 52], "user", initial],
            ["cache", [0, 51], "user", [2, null, null]],
            ["bot", [0, 51]],
            ["bot", [0, 52]],
            ["bot", [0, 53]],
            ["bot", [0, 999]],
            ["cache", [0, 51], "user", initial],
            ["bot", [0, 51]],
            ["status", [0, 51]],
            ["bot", [0, 51]],
            ["status", [0, 51]],
            ["bot", [0, 51]],
            ["status", [0, 51]],
            ["bot", [0, 51]],
            ["status", [0, 51]]
        ]),
        json!([
            false,
            false,
            false,
            false,
            false,
            initial,
            false,
            initial,
            true,
            [8, "Retained", 57],
            false,
            [8, "Retained", 57]
        ]),
        json!({(SPAM):vec![request;3]}),
    )]);
}

#[test]
fn dismissal_keeps_only_user_spam_and_not_spam_unarchives_and_resets_mute_even_offline() {
    let initial = json!([650, "Keep", null]);
    let cleared = json!([0, "Keep", null]);
    let hides = [
        input_user(61),
        words(&[0x35a95cb9, 62, 0]),
        input_channel(63),
    ]
    .map(|peer| call(0x4facb138, peer));
    check(vec![(
        json!([user(61), group(62), channel(63), secret(64, 61)]),
        json!({(HIDE):["INVALID",words(&[NO]),words(&[YES])],(NOT_SPAM):["OFFLINE"]}),
        json!([
            ["cache", [0, 61], "user", initial],
            ["cache", [1, 62], "group", initial],
            ["cache", [2, 63], "channel", initial],
            ["cache", [3, 64], "secret", initial],
            ["dismiss", [0, 61]],
            ["status", [0, 61]],
            ["dismiss", [1, 62]],
            ["status", [1, 62]],
            ["dismiss", [2, 63]],
            ["status", [2, 63]],
            ["dismiss", [3, 64]],
            ["status", [3, 64]],
            ["dismiss", [0, 999]],
            ["cache", [0, 61], "user", initial],
            ["archive", [0, 61], 1, 2, 300, i32::MAX],
            ["notSpam", [2, 63]],
            ["notSpam", [0, 999]],
            ["notSpam", [0, 61]],
            ["inclusion", [0, 61]],
            ["effective", [0, 61]],
            ["status", [0, 61]]
        ]),
        json!([
            true,
            [512, "Keep", null],
            true,
            cleared,
            true,
            cleared,
            true,
            cleared,
            true,
            true,
            true,
            true,
            [0, null, 300],
            ["unmuted", "default", "default", 0, 0, "default"],
            [10, "Keep", null]
        ]),
        json!({(HIDE):hides,(NOT_SPAM):[call(0xcbc097bb,input_user(61))],"users.getFullUser":[]}),
    )]);
}

#[test]
fn source_message_resolves_hashless_author_and_cloud_replies_encode_all_flag_combinations() {
    let author = json!({"peer":[0,72],"name":"Author","hash":null,"bot":false});
    let source = json!([0, 71, 0, 99]);
    let via = [words(&[0xa87b0a1c]), input_user(71), words(&[99, 72, 0])].concat();
    let report = [call(0xc5ba3d86, via.clone()), words(&[0xc1e4a2b1, 0])].concat();
    let reactions = [via, input_user(71)]
        .map(|author| [call(0x3f64c076, input_user(71)), words(&[99]), author].concat());
    let updates = words(&[0x74ae4240, VECTOR, 0, VECTOR, 0, VECTOR, 0, 0, 0]);
    let mut actions = vec![
        json!(["report", [0, 72], "custom", "", source]),
        json!(["report", [0, 72], "custom", "", null]),
        json!(["reaction", [0, 72], source]),
        json!(["reaction", [0, 71], source]),
        json!(["reaction", [0, 72], [0, 999, 0, 99]]),
        json!(["reaction", [0, 999], source]),
        json!(["messages", [0, 71], [source], "spam", ""]),
        json!(["story", [0, 71], 7, "spam", ""]),
        json!(["replies", [0, 71, 1, 99], true, true, true]),
        json!(["replies", [0, 71, 3, 99], true, true, true]),
    ];
    let mut blocks = vec![];
    let mut replies = vec![json!(updates); 8];
    replies[2] = json!("INVALID");
    for flags in 0..8 {
        actions.push(json!([
            "replies",
            source,
            flags & 1 != 0,
            flags & 2 != 0,
            flags & 4 != 0
        ]));
        blocks.push(words(&[0x29a8962c, flags, 99]));
    }
    check(vec![(
        json!([user(71), author]),
        json!({(REPORT):[words(&[YES])],(REACTION):["INVALID",words(&[YES])],(BLOCK):replies}),
        json!(actions),
        json!(vec![true; 18]),
        json!({(REPORT):[report],(REACTION):reactions,(BLOCK):blocks,"messages.report":[],"stories.report":[]}),
    )]);
}

#[test]
fn source_resolution_also_applies_to_profile_photos_and_spam_and_rejects_missing_source_peers() {
    let author = json!({"peer":[0,72],"name":"Author","hash":null,"bot":false});
    let via = [words(&[0xa87b0a1c]), input_user(71), words(&[99, 72, 0])].concat();
    let photo = [
        call(0xfa8cc6f5, via.clone()),
        words(&[0x1cd7bf0d, 0x58dbcab8]),
        text("abc"),
    ]
    .concat();
    check(vec![(
        json!([user(71), author]),
        json!({(PHOTO):[words(&[YES])],(SPAM):[words(&[NO])]}),
        json!([
            ["cache", [0, 72], "user", [10, "Author", null]],
            ["photo", [0, 72], "spam", "abc", [0, 999, 0, 99]],
            ["photo", [0, 72], "spam", "abc", [0, 71, 0, 99]],
            ["spam", [0, 72], null],
            ["status", [0, 72]],
            ["spam", [0, 72], [0, 71, 0, 99]],
            ["status", [0, 72]]
        ]),
        json!([
            true,
            true,
            true,
            [10, "Author", null],
            true,
            [0, "Author", null]
        ]),
        json!({(PHOTO):[photo],(SPAM):[call(0xcf1592db,via)]}),
    )]);
}

#[test]
fn notification_push_promotes_pending_edits_on_error_and_resets_message_and_story_settings_independently(
) {
    let id = [0, 101];
    let sound = 9_007_199_254_740_993i64;
    let settings = json!([i32::MAX, ["cloud", sound], "show", 1, 1, "none"]);
    let reset = json!(["default", "default", "default", 0, 0, "default"]);
    let prefix = [words(&[0x84be5b93, 0xb8bc5b0c]), input_user(101)].concat();
    let custom = [
        prefix.clone(),
        words(&[0xcacb6ae2, 0x1cd, YES, 0x7fffffff, 0xff6c8049]),
        sound.to_le_bytes().to_vec(),
        words(&[NO, YES, 0x6f0c34df]),
    ]
    .concat();
    let defaults = [prefix, words(&[0xcacb6ae2, 0x108, 0x97e8bebe, 0x97e8bebe])].concat();
    check(vec![(
        json!([user(101)]),
        json!({(NOTIFY):["INVALID",words(&[YES])]}),
        json!([
            ["mute", id, i32::MAX],
            ["preview", id, true],
            ["sound", id, sound],
            ["storyMute", id, 1],
            ["storyHide", id, 1],
            ["storySound", id, null],
            ["pending", id],
            ["push", id],
            ["pending", id],
            ["effective", id],
            ["clear", id],
            ["pending", id],
            ["clearStories", id],
            ["pending", id],
            ["push", id],
            ["pending", id],
            ["effective", id]
        ]),
        json!([
            true,
            true,
            true,
            true,
            true,
            true,
            settings,
            true,
            null,
            settings,
            true,
            ["default", "default", "default", 1, 1, "none"],
            true,
            reset,
            true,
            null,
            reset
        ]),
        json!({(NOTIFY):[custom,defaults]}),
    )]);
}

#[test]
fn secret_toggles_target_the_user_but_explicit_edits_stage_on_the_secret_and_push_locally() {
    let u = [0, 111];
    let s = [3, 112];
    let direct = json!(["unmuted", ["cloud", 725], "show", 1, 2, "none"]);
    check(vec![(
        json!([user(111), secret(112, 111)]),
        json!({}),
        json!([
            ["current", u, i32::MAX, 725, true, 2, 2, null],
            ["toggle", s],
            ["pending", u],
            ["toggleStories", s],
            ["pending", u],
            ["pending", s],
            ["preview", s, false],
            ["pending", s],
            ["sound", s, null],
            ["pending", s],
            ["mute", s, i32::MAX],
            ["pending", s],
            ["storyMute", s, 2],
            ["pending", s],
            ["storyHide", s, 1],
            ["pending", s],
            ["storySound", s, 726],
            ["pending", s],
            ["push", s],
            ["pending", s],
            ["pending", u]
        ]),
        json!([
            true,
            ["unmuted", ["cloud", 725], "show", 2, 2, "none"],
            true,
            direct,
            null,
            true,
            ["unmuted", ["cloud", 725], "hide", 1, 2, "none"],
            true,
            ["unmuted", "none", "show", 1, 2, "none"],
            true,
            [i32::MAX, ["cloud", 725], "show", 1, 2, "none"],
            true,
            ["unmuted", ["cloud", 725], "show", 2, 2, "none"],
            true,
            ["unmuted", ["cloud", 725], "show", 1, 1, "none"],
            true,
            ["unmuted", ["cloud", 725], "show", 1, 2, ["cloud", 726]],
            true,
            null,
            direct
        ]),
        json!({(NOTIFY):[]}),
    )]);
}

#[test]
fn story_defaults_distinguish_fifth_and_sixth_recent_peers_and_disabled_cache() {
    let top = [1, 2, 3, 4, 91, 92];
    let fifth = [0, 91];
    let sixth = [0, 92];
    let muted = json!(["unmuted", "default", "default", 2, 0, "default"]);
    let unmuted = json!(["unmuted", "default", "default", 1, 0, "default"]);
    check(vec![(
        json!([user(91), user(92)]),
        json!({}),
        json!([
            ["recent", fifth, true, top],
            ["toggleStories", fifth],
            ["pending", fifth],
            ["toggleStories", sixth],
            ["pending", sixth],
            ["toggleStories", sixth],
            ["pending", sixth],
            ["toggleStories", fifth],
            ["pending", fifth],
            ["clearStories", fifth],
            ["recent", fifth, false, top],
            ["toggleStories", fifth],
            ["pending", fifth],
            ["toggleStories", [0, 999]],
            ["pending", [0, 999]]
        ]),
        json!([
            true, muted, true, unmuted, true, muted, true, unmuted, true, true, unmuted, true, null
        ]),
        json!({(NOTIFY):[]}),
    )]);
}

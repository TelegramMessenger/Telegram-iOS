use serde_json::{json, Map, Value};

const STARTED: &[&str] = &[
    "contacts.getTopPeers",
    "messages.getAvailableReactions",
    "messages.getAvailableEffects",
    "messages.getEmojiGroups",
    "messages.getEmojiStatusGroups",
    "messages.getEmojiProfilePhotoGroups",
    "messages.getEmojiStickerGroups",
    "messages.getAttachMenuBots",
    "account.getSavedRingtones",
    "communities.getJoinedCommunities",
    "account.getRecentEmojiStatuses",
    "account.getDefaultEmojiStatuses",
    "account.getChannelDefaultEmojiStatuses",
    "account.getCollectibleEmojiStatuses",
    "account.getDefaultProfilePhotoEmojis",
    "account.getDefaultGroupPhotoEmojis",
    "account.getDefaultBackgroundEmojis",
    "account.getChannelRestrictedStatusEmojis",
    "messages.getRecentReactions",
    "messages.getTopReactions",
    "messages.getDefaultTagReactions",
    "help.getPeerColors",
    "help.getPeerProfileColors",
    "payments.getStarGifts",
    "account.getSavedMusicIds",
    "messages.getEmojiGameInfo",
    "aicompose.getTones",
    "help.getPremiumPromo",
    "account.getAutoDownloadSettings",
    "account.getWebBrowserSettings",
    "help.getTermsOfServiceUpdate",
    "help.getAppUpdate",
    "contacts.getBirthdays",
];

const PRODUCTION_ONLY: &[&str] = &["messages.getTranscriptionModels", "account.getChatThemes"];

fn run(steps: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = steps.into_iter().unzip();
    let observed = crate::common::batch("linked-acct_tasks", &[json!({"steps":inputs})]);
    let observed = observed[0].as_array().expect("step list").clone();
    for (index, (actual, wanted)) in observed.iter().zip(&expected).enumerate() {
        assert_eq!(actual, wanted, "step {index}: {}", inputs[index]);
    }
    assert_eq!(observed.len(), expected.len());
}

fn done(step: Value) -> (Value, Value) {
    (step, Value::Null)
}

fn word(value: u32) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn string(value: &str) -> Vec<u8> {
    let mut result = vec![value.len() as u8];
    result.extend_from_slice(value.as_bytes());
    while result.len() % 4 != 0 {
        result.push(0);
    }
    result
}

fn counted(groups: &[(&[&str], u32)]) -> (Value, Value) {
    let mut methods = Vec::new();
    let mut expected = Map::new();
    for (names, count) in groups {
        for name in names.iter() {
            methods.push(*name);
            expected.insert(name.to_string(), json!(count));
        }
    }
    (
        json!({"op":"requested","methods":methods,"atLeast":expected.clone()}),
        Value::Object(expected),
    )
}

fn settled(groups: &[(&[&str], u32)]) -> (Value, Value) {
    let (mut step, expected) = counted(groups);
    step["op"] = json!("counts");
    (step, expected)
}

fn start(main_app: bool, testing: bool) -> Vec<(Value, Value)> {
    let difference = [word(0x5d75a138), word(2), word(0)].concat();
    vec![
        done(json!({"op":"authorize"})),
        done(json!({"op":"reply","method":"updates.getDifference","replies":[difference]})),
        done(json!({"op":"create","mainApp":main_app,"testing":testing})),
        done(json!({"op":"reset"})),
    ]
}

fn server_configuration() -> (Value, Value) {
    let number = |key: &str, value: f64| {
        [
            word(0xc0de1bd9),
            string(key),
            word(0x2be0dfa4),
            value.to_le_bytes().to_vec(),
        ]
        .concat()
    };
    let config = [
        word(0xdd18782e),
        word(7),
        word(0x99c1d49d),
        word(0x1cb5c415),
        word(2),
        number("ios_lean_sync_core", 2.0),
        number("ios_killswitch_disable_proved_history_index", 1.0),
    ]
    .concat();
    done(json!({"op":"reply","method":"help.getAppConfig","replies":[config]}))
}

#[test]
fn the_main_app_starts_every_pull_at_its_first_idle_and_records_the_server_keys() {
    let mut steps = vec![server_configuration()];
    steps.extend(start(true, false));
    let recorded = json!({
        "index":[["self",true]],
        "writes":[["self",false]],
        "keys":[["self",true,2]]
    });
    steps.push(counted(&[
        (STARTED, 1),
        (PRODUCTION_ONLY, 1),
        (&["messages.getStickers"], 3),
        (&["help.getAppConfig", "help.getPromoData"], 1),
    ]));
    steps.push(settled(&[(&["account.getThemes"], 0)]));
    steps.push((json!({"op":"awaitShared","expected":recorded}), recorded));
    steps.push(done(json!({"op":"premium"})));
    steps.push((
        json!({"op":"awaitCount","method":"messages.getTopReactions","count":2}),
        json!(2),
    ));
    steps.push(done(json!({"op":"release"})));
    run(steps);
}

#[test]
fn a_test_datacenter_skips_the_speech_models_chat_themes_and_server_keys() {
    let mut steps = vec![server_configuration()];
    steps.extend(start(true, true));
    steps.push(counted(&[(STARTED, 1)]));
    steps.push(settled(&[(PRODUCTION_ONLY, 0)]));
    steps.push((
        json!({"op":"shared"}),
        json!({"index":null,"writes":null,"keys":null}),
    ));
    run(steps);
}

#[test]
fn an_extension_fetches_nothing_until_a_reload_or_a_premium_change() {
    let mut steps = start(false, false);
    steps.push((
        json!({"op":"awaitCount","method":"updates.getDifference","count":1}),
        json!(1),
    ));
    steps.push(settled(&[
        (STARTED, 0),
        (PRODUCTION_ONLY, 0),
        (
            &[
                "messages.getStickers",
                "help.getAppConfig",
                "help.getPromoData",
            ],
            0,
        ),
    ]));
    steps.push(done(json!({"op":"reload"})));
    steps.push(counted(&[(&["help.getAppConfig", "help.getPromoData"], 1)]));
    steps.push(done(json!({"op":"premium"})));
    steps.push((
        json!({"op":"awaitCount","method":"messages.getTopReactions","count":1}),
        json!(1),
    ));
    steps.push((
        json!({"op":"shared"}),
        json!({"index":null,"writes":null,"keys":null}),
    ));
    run(steps);
}

#[test]
fn on_the_lean_path_a_reload_leaves_the_refresh_to_the_core() {
    let difference = [word(0x5d75a138), word(2), word(0)].concat();
    run(vec![
        done(json!({"op":"authorize"})),
        done(json!({"op":"reply","method":"updates.getDifference","replies":[difference]})),
        done(json!({"op":"create","mainApp":true,"testing":false,"lean":true})),
        done(json!({"op":"reset"})),
        counted(&[(&["help.getAppConfig", "help.getPromoData"], 1)]),
        done(json!({"op":"reload"})),
        done(json!({"op":"premium"})),
        settled(&[(&["help.getAppConfig", "help.getPromoData"], 1)]),
        done(json!({"op":"release"})),
    ]);
}

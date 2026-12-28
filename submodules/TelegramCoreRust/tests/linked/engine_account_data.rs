use serde_json::{json, Value};

type Bytes = Vec<u8>;
const PROFILE: &str = "account.updateProfile";
const COLOR: &str = "account.updateColor";
const BIRTHDAY: &str = "account.updateBirthday";
const BIRTHDAYS: &str = "contacts.getBirthdays";
const STATUS: &str = "account.updateEmojiStatus";
const HOURS: &str = "account.updateBusinessWorkHours";
const LOCATION: &str = "account.updateBusinessLocation";
const ADS: &str = "account.toggleSponsoredMessages";
const CONFIG: &str = "help.getAppConfig";
const PHOTO: &str = "photos.updateProfilePhoto";
const USERS: &str = "users.getUsers";
const YES: u32 = 0x997275b5;
const NO: u32 = 0xbc799737;
const VECTOR: u32 = 0x1cb5c415;
const ME: u32 = 1000;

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
fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}
fn double(value: f64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn user(id: u32, first: &str, last: &str) -> Bytes {
    join(&[
        words(&[0xb1b8cc83, 1 | 2 | 4, 0, id, 0, id + 1000, 0]),
        text(first),
        text(last),
    ])
}
fn vector(items: &[Bytes]) -> Bytes {
    let mut data = words(&[VECTOR, items.len() as u32]);
    for item in items {
        data.extend(item);
    }
    data
}
fn run(replies: Value, actions: Value, trace: Value, requests: Value) {
    super::require_linked_backend();
    let methods: Vec<_> = requests.as_object().unwrap().keys().collect();
    let input = json!({"replies":replies,"actions":actions,"methods":methods});
    assert_eq!(
        crate::common::batch("linked-engine_account_data", &[input])[0],
        json!({"trace":trace,"requests":requests})
    );
}
fn done() -> Value {
    json!(["done"])
}
fn value() -> Value {
    json!(["value", "done"])
}
fn failed(name: &str) -> Value {
    json!([["error", name]])
}

#[test]
fn profile_edits_send_only_given_fields_and_store_the_returned_account_user() {
    let profile = |flags: u32, fields: &[&str]| {
        let mut data = words(&[0x78515775, flags]);
        for field in fields {
            data.extend(text(field));
        }
        data
    };
    run(
        json!({(PROFILE):[
            user(ME, "Ann", "Lee"),
            user(ME, "Ann", "Lee"),
            words(&[0xd3bc4b7a, ME, 0]),
            user(5, "Other", "User"),
            "BROKEN",
            "BROKEN",
            "BROKEN",
            user(ME, "Bo", "Ray"),
        ]}),
        json!([
            ["self"],
            ["cache"],
            ["updateProfile", null, null, null],
            ["updateProfile", "Ann", "Lee", null],
            ["user"],
            ["cached"],
            ["updateProfile", null, null, "Bio"],
            ["cached"],
            ["updateProfile", "X", null, null],
            ["updateProfile", null, "Y", null],
            ["updateProfile", "Z", null, null],
            ["peerName", "P", "Q"],
            ["about", "Nope"],
            ["about", "Kept"],
            ["user"],
            ["cached"],
        ]),
        json!([
            true,
            true,
            value(),
            value(),
            ["Ann", "Lee", null, null, null, null, null],
            ["Old", null, null, null, false],
            value(),
            ["Bio", null, null, null, false],
            failed("generic"),
            failed("generic"),
            failed("generic"),
            value(),
            failed("generic"),
            value(),
            ["Bo", "Ray", null, null, null, null, null],
            ["Kept", null, null, null, false],
        ]),
        json!({(PROFILE):[
            profile(3, &["Ann", "Lee"]),
            profile(4, &["Bio"]),
            profile(1, &["X"]),
            profile(2, &["Y"]),
            profile(1, &["Z"]),
            profile(3, &["P", "Q"]),
            profile(4, &["Nope"]),
            profile(4, &["Kept"]),
        ]}),
    );
}

#[test]
fn name_and_profile_colors_apply_each_accepted_half_and_fail_when_either_is_refused() {
    let request = |profile: bool, color: Bytes| {
        join(&[words(&[0x684d214e, if profile { 6 } else { 4 }]), color])
    };
    let preset = |flags: u32, parts: &[u32]| {
        let mut data = words(&[0xb54b5acf, flags]);
        data.extend(words(parts));
        data
    };
    run(
        json!({(COLOR):[
            words(&[YES]), words(&[YES]),
            words(&[YES]), words(&[NO]),
            words(&[NO]), words(&[YES]),
            "BROKEN", words(&[YES]),
        ]}),
        json!([
            ["preset", 1, null, null, null],
            ["self"],
            ["preset", 3, 77, 5, null],
            ["user"],
            ["collectible", 88, 9, null, 11],
            ["user"],
            ["preset", 2, null, 6, 12],
            ["user"],
            ["preset", 4, null, null, null],
            ["user"],
        ]),
        json!([
            failed("generic"),
            true,
            done(),
            ["Fixture 1000", null, ["preset", 3], 77, 5, null, null],
            failed("generic"),
            ["Fixture 1000", null, ["collectible", 88], 9, 5, null, null],
            failed("generic"),
            ["Fixture 1000", null, ["collectible", 88], 9, 6, 12, null],
            failed("generic"),
            [
                "Fixture 1000",
                null,
                ["collectible", 88],
                9,
                null,
                null,
                null
            ],
        ]),
        json!({(COLOR):[
            request(false, preset(3, &[3, 77, 0])),
            request(true, preset(1, &[5])),
            request(false, words(&[0xb8ea86a9, 88, 0])),
            request(true, preset(2, &[11, 0])),
            request(false, preset(1, &[2])),
            request(true, preset(3, &[6, 12, 0])),
            request(false, preset(1, &[4])),
            request(true, preset(0, &[])),
        ]}),
    );
}

#[test]
fn birthday_edits_map_flood_and_refusals_and_store_only_an_accepted_value() {
    run(
        json!({(BIRTHDAY):["FLOOD_WAIT_3", "INVALID", words(&[NO]), words(&[YES]), words(&[YES]), words(&[YES])]}),
        json!([
            ["birthday", [5, 6, 1990]],
            ["birthday", [5, 6, 1990]],
            ["birthday", [5, 6, 1990]],
            ["cached"],
            ["birthday", [5, 6, 1990]],
            ["cached"],
            ["birthday", [31, 12, null]],
            ["cached"],
            ["birthday", null],
            ["cached"],
        ]),
        json!([
            failed("flood"),
            failed("generic"),
            failed("generic"),
            null,
            done(),
            [null, [5, 6, 1990], null, null, false],
            done(),
            [null, [31, 12, null], null, null, false],
            done(),
            [null, null, null, null, false],
        ]),
        json!({(BIRTHDAY):[
            words(&[0xcc6e0c11, 1, 0x6c8e1e06, 1, 5, 6, 1990]),
            words(&[0xcc6e0c11, 1, 0x6c8e1e06, 1, 5, 6, 1990]),
            words(&[0xcc6e0c11, 1, 0x6c8e1e06, 1, 5, 6, 1990]),
            words(&[0xcc6e0c11, 1, 0x6c8e1e06, 1, 5, 6, 1990]),
            words(&[0xcc6e0c11, 1, 0x6c8e1e06, 0, 31, 12]),
            words(&[0xcc6e0c11, 0]),
        ]}),
    );
}

#[test]
fn contact_birthdays_skip_the_account_itself_and_reach_the_state_manager() {
    let entry = |id: u32, birthday: &[u32]| {
        let mut data = words(&[0x1d998733, id, 0, 0x6c8e1e06]);
        data.extend(words(birthday));
        data
    };
    let answer = join(&[
        words(&[0x114ff30d]),
        vector(&[
            entry(22, &[1, 3, 4, 2000]),
            entry(ME, &[0, 9, 9]),
            entry(21, &[0, 1, 2]),
        ]),
        vector(&[user(21, "Cy", "One"), user(22, "Di", "Two")]),
    ]);
    let request = words(&[0xdaeda864]);
    run(
        json!({(BIRTHDAYS):[answer.clone(), "INVALID", answer]}),
        json!([
            ["contactBirthdays"],
            ["contactBirthdays"],
            ["managedBirthdays"],
        ]),
        json!([
            [
                "answered(nextMillis: nil)",
                "done",
                [[[21, [1, 2, null]], [22, [3, 4, 2000]]]]
            ],
            ["refused", "done", []],
            [[21, [1, 2, null]], [22, [3, 4, 2000]]],
        ]),
        json!({(BIRTHDAYS):[request.clone(), request.clone(), request]}),
    );
}

#[test]
fn emoji_status_writes_media_recents_and_account_status_only_when_accepted() {
    let status = |flags: u32, id: u32, until: Option<u32>| {
        let mut data = words(&[0xfbd3de6b, 0xe7ff068a, flags, id, 0]);
        if let Some(until) = until {
            data.extend(words(&[until]));
        }
        data
    };
    let empty = words(&[0xfbd3de6b, 0x2de11aae]);
    run(
        json!({(STATUS):[words(&[YES]), words(&[YES]), words(&[NO]), "BROKEN", "BROKEN", words(&[YES])]}),
        json!([
            ["self"],
            ["emoji", 5, null, true],
            ["user"],
            ["recentStatus"],
            ["emoji", 8, 2000000000, false],
            ["user"],
            ["recentStatus"],
            ["storedFiles", [5, 8, 9]],
            ["emoji", 9, null, true],
            ["emoji", 9, null, true],
            ["emoji", 9, null, false],
            ["user"],
            ["emoji", null, null, true],
            ["user"],
            ["recentStatus"],
        ]),
        json!([
            true,
            done(),
            [
                "Fixture 1000",
                null,
                null,
                null,
                null,
                null,
                ["emoji", 5, null]
            ],
            [5],
            done(),
            [
                "Fixture 1000",
                null,
                null,
                null,
                null,
                null,
                ["emoji", 8, 2000000000]
            ],
            [8, 5],
            [true, true, false],
            failed("generic"),
            failed("generic"),
            done(),
            [
                "Fixture 1000",
                null,
                null,
                null,
                null,
                null,
                ["emoji", 8, 2000000000]
            ],
            done(),
            ["Fixture 1000", null, null, null, null, null, null],
            [8, 5],
        ]),
        json!({(STATUS):[
            status(0, 5, None),
            status(1, 8, Some(2000000000)),
            status(0, 9, None),
            status(0, 9, None),
            status(0, 9, None),
            empty,
        ]}),
    );
}

#[test]
fn collectible_status_needs_model_pattern_and_backdrop() {
    let gift = |model: Value, pattern: Value, colors: Value| json!({"id":900,"title":"Gem","slug":"gem-1","model":model,"pattern":pattern,"colors":colors});
    let full = gift(json!(6), json!(7), json!([1, 2, 3, 4]));
    let request = |flags: u32, until: Option<u32>| {
        let mut data = words(&[0xfbd3de6b, 0x07141dbf, flags, 900, 0]);
        if let Some(until) = until {
            data.extend(words(&[until]));
        }
        data
    };
    run(
        json!({(STATUS):[words(&[YES]), words(&[YES]), "BROKEN"]}),
        json!([
            ["self"],
            [
                "gift",
                gift(json!(null), json!(7), json!([1, 2, 3, 4])),
                null,
                true
            ],
            [
                "gift",
                gift(json!(6), json!(null), json!([1, 2, 3, 4])),
                null,
                true
            ],
            ["gift", gift(json!(6), json!(7), json!(null)), null, false],
            ["gift", full, 2000000000, true],
            ["user"],
            ["storedFiles", [6, 7]],
            ["recentStatus"],
            ["gift", full, null, false],
            ["user"],
            ["gift", full, null, true],
        ]),
        json!([
            true,
            failed("generic"),
            failed("generic"),
            done(),
            done(),
            [
                "Fixture 1000",
                null,
                null,
                null,
                null,
                null,
                ["gift", 900, 6, "Gem", "gem-1", 7, 1, 2, 3, 4, 2000000000]
            ],
            [true, true],
            [],
            done(),
            [
                "Fixture 1000",
                null,
                null,
                null,
                null,
                null,
                ["gift", 900, 6, "Gem", "gem-1", 7, 1, 2, 3, 4, null]
            ],
            failed("generic"),
        ]),
        json!({(STATUS):[request(1, Some(2000000000)), request(0, None), request(0, None)]}),
    );
}

#[test]
fn business_hours_and_location_are_cached_before_the_server_answers() {
    let hours = join(&[
        words(&[0x4b00e066, 1, 0x8c92b098, 0]),
        text("Europe/Rome"),
        words(&[VECTOR, 2, 0x120b1ab9, 60, 120, 0x120b1ab9, 1500, 1600]),
    ]);
    let placed = join(&[
        words(&[0x9e6b131a, 3, 0x48222faf, 0]),
        double(1.5),
        double(-2.25),
        text("Pier 1"),
    ]);
    let unplaced = join(&[words(&[0x9e6b131a, 1]), text("Pier 2")]);
    run(
        json!({(HOURS):["REFUSED", words(&[YES])],(LOCATION):[words(&[YES]), "REFUSED", words(&[NO])]}),
        json!([
            ["hours", ["Europe/Rome", [[60, 120], [1500, 1600]]]],
            ["cached"],
            ["location", ["Pier 1", [1.5, -2.25]]],
            ["cached"],
            ["location", ["Pier 2", null]],
            ["cached"],
            ["hours", null],
            ["location", null],
            ["cached"],
        ]),
        json!([
            done(),
            [
                null,
                null,
                ["Europe/Rome", [[60, 120], [1500, 1600]]],
                null,
                false
            ],
            done(),
            [
                null,
                null,
                ["Europe/Rome", [[60, 120], [1500, 1600]]],
                ["Pier 1", [1.5, -2.25]],
                false
            ],
            done(),
            [
                null,
                null,
                ["Europe/Rome", [[60, 120], [1500, 1600]]],
                ["Pier 2", null],
                false
            ],
            done(),
            done(),
            [null, null, null, null, false],
        ]),
        json!({
            (HOURS):[hours, words(&[0x4b00e066, 0])],
            (LOCATION):[placed, unplaced, words(&[0x9e6b131a, 0])],
        }),
    );
}

#[test]
fn sponsored_message_setting_changes_the_cached_flag_only_on_acceptance() {
    let request = |enabled: u32| words(&[0xb9d9a38d, enabled]);
    run(
        json!({(ADS):["BROKEN", words(&[NO]), words(&[YES]), words(&[YES]), words(&[YES])]}),
        json!([
            ["ads", true],
            ["cache"],
            ["ads", true],
            ["cached"],
            ["ads", true],
            ["cached"],
            ["ads", false],
            ["cached"],
            ["self"],
            ["ads", true],
        ]),
        json!([
            failed("generic"),
            true,
            failed("generic"),
            ["Old", null, null, null, false],
            done(),
            ["Old", null, null, null, true],
            done(),
            ["Old", null, null, null, false],
            true,
            done(),
        ]),
        json!({(ADS):[request(YES), request(YES), request(YES), request(NO), request(YES)]}),
    );
}

#[test]
fn account_photo_calls_without_a_resource_ask_the_server_to_clear_them() {
    let clear = |flags: u32| words(&[0x09e82039, flags, 0x1cd7bf0d]);
    let cleared = join(&[words(&[0x20212ca8, 0x2331b22d, 0, 0]), vector(&[])]);
    let existing = join(&[
        words(&[0x09e82039, 0, 0x3bb3b94a, 41, 0, 2, 0]),
        vec![1, 3, 0, 0],
    ]);
    run(
        json!({
            (PHOTO):[cleared.clone(), cleared.clone(), "BROKEN", cleared],
            (USERS):[vector(&[user(ME, "Fresh", "Name")]), vector(&[])],
        }),
        json!([
            ["self"],
            ["removePhoto"],
            ["user"],
            ["removeFallback"],
            ["existingPhoto", 41],
            ["existingPhoto", 41],
        ]),
        json!([
            true,
            ["value", "done"],
            ["Fresh", "Name", null, null, null, null, null],
            ["value", "done"],
            done(),
            [null, "done"],
        ]),
        json!({
            (PHOTO):[clear(0), clear(1), existing.clone(), existing],
            (USERS):[words(&[0x0d91a548, VECTOR, 1, 0xf7c1b13f])],
        }),
    );
}

#[test]
fn refreshed_app_configuration_returns_the_stored_value_after_success_or_failure() {
    let entry = |key: &str, value: Bytes| join(&[words(&[0xc0de1bd9]), text(key), value]);
    let config = join(&[
        words(&[0xdd18782e, 77, 0x99c1d49d]),
        vector(&[
            entry("fixture_value", join(&[words(&[0x2be0dfa4]), double(12.5)])),
            entry("sim_bind_enabled", words(&[0xc7345e6a, YES])),
            entry("sim_bind_native", words(&[0xc7345e6a, YES])),
        ]),
    ]);
    let request = words(&[0x61e3f854, 0]);
    run(
        json!({(CONFIG):["BROKEN", config, "BROKEN"]}),
        json!([
            ["switches"],
            ["config"],
            ["config"],
            ["switches"],
            ["config"],
        ]),
        json!([
            [false, false],
            [[0, null, null], "done"],
            [[77, 12.5, true], "done"],
            [true, true],
            [[77, 12.5, true], "done"],
        ]),
        json!({(CONFIG):[request.clone(), request.clone(), request]}),
    );
}

#[test]
fn sim_binding_reads_saved_state_and_stays_inert_without_a_state_context() {
    run(
        json!({}),
        json!([
            ["simState"],
            ["simInert"],
            ["saveSimState", [true, false, true, 99, true, false, true]],
            ["simState"],
            [
                "saveSimState",
                [false, true, false, null, false, true, false]
            ],
            ["simState"],
        ]),
        json!([
            null,
            [done(), [true, "done"], ["pending"], 0],
            true,
            [true, false, true, 99, true, false, true, null],
            true,
            [false, true, false, null, false, true, false, null],
        ]),
        json!({}),
    );
}

#[test]
fn app_log_events_drop_stale_times_and_the_given_peer_and_keep_platform_rules() {
    let mut events = vec![];
    if super::reference_platform() != "macos" {
        events.extend([
            json!(["plain", true, 0, "dictionary([:])", false]),
            json!(["number", true, 0, "number(2.0)", false]),
            json!(["about", true, 0, "string(\"s\")", false]),
        ]);
    }
    events.push(json!(["scoped", true, 0, "bool(true)", true]));
    run(
        json!({}),
        json!([["appLog"], ["colorsObserved"]]),
        json!([events, 0]),
        json!({}),
    );
}

#[test]
fn shortcut_and_time_zone_entry_points_reach_their_server_methods() {
    run(
        json!({
            "messages.editQuickReplyShortcut":["REFUSED"],
            "messages.reorderQuickReplies":["REFUSED"],
        }),
        json!([
            ["shortcuts"],
            ["wait", "messages.editQuickReplyShortcut", 1],
            ["wait", "messages.reorderQuickReplies", 1],
            ["keepShortcuts"],
        ]),
        json!([[true, 0, true], 1, 1, true]),
        json!({
            "messages.editQuickReplyShortcut":[join(&[words(&[0x5c003cef, 1]), text("hi")])],
            "messages.reorderQuickReplies":[words(&[0x60331907, VECTOR, 2, 2, 1])],
            "messages.getQuickReplies":[words(&[0xd483f2a8, 0, 0])],
            "help.getTimezonesList":[words(&[0x49b30240, 0])],
        }),
    );
}

#[test]
fn business_entry_points_send_cleared_values_and_surface_link_errors() {
    let link = |parts: &[Bytes]| join(parts);
    run(
        json!({
            "account.updateBusinessGreetingMessage":["REFUSED"],
            "account.updateBusinessAwayMessage":["REFUSED"],
            "account.updateConnectedBot":["REFUSED"],
            "account.updateBusinessIntro":["REFUSED"],
            "account.createBusinessChatLink":["CHATLINKS_TOO_MUCH"],
            "account.editBusinessChatLink":["REFUSED"],
            "account.deleteBusinessChatLink":["REFUSED"],
            "account.getBusinessChatLinks":["REFUSED"],
            "account.updatePersonalChannel":["REFUSED"],
        }),
        json!([["self"], ["business"]]),
        json!([
            true,
            [
                done(),
                done(),
                done(),
                done(),
                failed("tooManyLinks"),
                failed("generic"),
                done(),
                done(),
                done(),
            ]
        ]),
        json!({
            "account.updateBusinessGreetingMessage":[words(&[0x66cdafc4, 0])],
            "account.updateBusinessAwayMessage":[words(&[0xa26a7fa5, 0])],
            "account.updateBusinessIntro":[words(&[0xa614d034, 0])],
            "account.createBusinessChatLink":[link(&[words(&[0x8851e68e, 0x11679fa7, 0]), text("m")])],
            "account.editBusinessChatLink":[link(&[words(&[0x8c3410af]), text("u"), words(&[0x11679fa7, 2]), text("m"), text("t")])],
            "account.deleteBusinessChatLink":[link(&[words(&[0x60073674]), text("u")])],
            "account.getBusinessChatLinks":[words(&[0x6f70dde1])],
            "account.updatePersonalChannel":[words(&[0xd94305e0, 0xee8c1e86])],
        }),
    );
}

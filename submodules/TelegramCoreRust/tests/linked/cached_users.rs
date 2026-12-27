use crate::common::batch;
use serde_json::{json, Value};

type Case = (&'static str, Value, Value);

fn check(cases: Vec<Case>) {
    super::require_linked_backend();
    let inputs: Vec<_> = cases.iter().map(|(_, input, _)| input.clone()).collect();
    for ((name, _, expected), observed) in
        cases.into_iter().zip(batch("linked-cached_users", &inputs))
    {
        assert_eq!(observed, expected, "{name}");
    }
}

fn sequence(record: Value, setup: Vec<Value>, actions: Vec<Value>) -> Value {
    json!({"kind": "cachedUser", "record": record, "setup": setup, "actions": actions})
}

fn op(name: &str) -> Value {
    json!({"op": name})
}

fn set(field: &str, value: Value) -> Value {
    json!({"op": "set", "field": field, "value": value})
}

fn field(kind: &str, value: Value) -> Value {
    json!({"type": kind, "value": value})
}

fn storage(fields: Value) -> Value {
    json!({"op": "storage", "fields": fields})
}

fn defaults(calls: bool) -> Value {
    json!({
        "about": null, "bot": null, "editableBot": null,
        "isBlocked": false, "commonGroupCount": 0,
        "calls": [calls, calls, calls, false], "canPin": false, "scheduled": false,
        "flags": 0, "theme": null, "wallpaper": null, "timeout": ["unknown"],
        "photo": ["unknown"], "personalPhoto": ["unknown"], "fallbackPhoto": ["unknown"],
        "businessIntro": ["unknown"], "personalChannel": {"d": 0}, "status": null,
        "botManager": null, "peerIds": [], "pin": null, "messageIds": [], "history": null,
        "savedMusic": null, "preview": null
    })
}

fn overlay(mut base: Value, changes: Value) -> Value {
    base.as_object_mut()
        .unwrap()
        .extend(changes.as_object().unwrap().clone());
    base
}

fn theme(emoticon: &str) -> Value {
    json!({"type": 0, "emoticon": emoticon})
}

fn file(id: i64) -> Value {
    json!({"media": {"namespace": 5, "id": id}, "mimeType": "audio/mp4", "size": 80})
}

#[test]
fn fresh_and_sparse_records_have_distinct_call_defaults() {
    let schema = json!({
        "a": "text", "b": "int", "cg": "int", "ca": "int", "vca": "int", "vma": "int",
        "cp": "int", "cpm": "int", "hsm": "bool", "fl": "int", "pm.p": "long",
        "starGiftsCount": "int", "pchan": "json", "pcs": "int", "te": "text"
    });
    let fresh = json!({
        "a": null, "b": 0, "cg": 0, "ca": 1, "vca": 1, "vma": 1, "cp": 0, "cpm": 0,
        "hsm": false, "fl": 0, "pm.p": null, "starGiftsCount": null, "pchan": {"d": 0}
    });
    let sparse = overlay(fresh.clone(), json!({"ca": 0, "vca": 0, "vma": 0}));
    let observations = vec![
        op("core"),
        storage(schema),
        op("equalGroup"),
        op("equalReload"),
    ];
    check(vec![
        (
            "new instance enables calls",
            sequence(Value::Null, vec![], observations.clone()),
            json!([defaults(true), fresh, false, true]),
        ),
        (
            "missing legacy call flags remain false",
            sequence(json!({}), vec![], observations),
            json!([defaults(false), sparse, false, true]),
        ),
    ]);
}

#[test]
fn legacy_status_theme_and_pin_records_migrate_to_modern_storage() {
    let fields = json!({
        "pcs": "int", "te": "text", "ct": "theme", "ca": "int", "b": "int", "cg": "int",
        "pm.p": "long", "pm.i": "int", "pm.n": "int",
        "pss": {"flags": "int", "requestChatTitle": "text", "botInviterId": "long", "botOwnerId": "long"}
    });
    let observations = vec![op("core"), storage(fields), op("equalReload")];
    let legacy = json!({
        "pcs": field("int", json!(520)), "pss": field("status", json!({"flags": 4, "botInviterId": 808})),
        "te": field("text", json!("🌙")), "pm.p": field("long", json!(700)), "pm.n": field("int", json!(2)),
        "b": field("int", json!(-1)), "cg": field("int", json!(7))
    });
    let modern = json!({
        "pcs": field("int", json!(131)), "pss": field("status", json!({"flags": 0, "botInviterId": 808})),
        "te": field("text", json!("⛅")), "ct": field("theme", theme("🎈")),
        "pm.p": field("long", json!(54)), "pm.n": field("int", json!(0)), "pm.i": field("int", json!(-17)),
        "ca": field("int", json!(-1))
    });
    let incomplete = json!({
        "te": field("text", json!("⛅")), "ct": field("bytes", json!([])),
        "pm.p": field("long", json!(54)), "pm.i": field("int", json!(-17))
    });
    check(vec![
        (
            "legacy status wins and a partial pin has no dependency",
            sequence(legacy, vec![], observations.clone()),
            json!([
                overlay(defaults(false), json!({
                    "isBlocked": true, "commonGroupCount": 7, "theme": theme("🌙"),
                    "status": {"flags": 520, "title": null, "inviter": null, "owner": null}
                })),
                {"ct": theme("🌙"), "ca": 0, "b": 1, "cg": 7, "pm.p": null, "pm.n": null, "pm.i": null,
                 "pss": {"flags": 520, "requestChatTitle": null}},
                true
            ]),
        ),
        (
            "modern theme wins and a complete pin keeps its negative id",
            sequence(modern, vec![], observations.clone()),
            json!([
                overlay(defaults(false), json!({
                    "calls": [true, false, false, false], "theme": theme("🎈"),
                    "status": {"flags": 131, "title": null, "inviter": null, "owner": null},
                    "pin": ["54", 0, -17], "messageIds": [["54", 0, -17]]
                })),
                {"ct": theme("🎈"), "ca": 1, "b": 0, "cg": 0, "pm.p": "54", "pm.n": 0, "pm.i": -17,
                 "pss": {"flags": 131, "requestChatTitle": null}},
                true
            ]),
        ),
        (
            "undecodable modern theme falls back to the legacy emoticon",
            sequence(incomplete, vec![], observations),
            json!([
                overlay(defaults(false), json!({"theme": theme("⛅")})),
                {"ct": theme("⛅"), "ca": 0, "b": 0, "cg": 0, "pm.p": null, "pm.n": null, "pm.i": null, "pss": null},
                true
            ]),
        ),
    ]);
}

#[test]
fn core_copies_preserve_unrelated_fields_and_rebuild_dependencies() {
    let editable = json!({"n": field("text", json!("New")), "a": field("text", json!("")), "d": field("text", json!("New description"))});
    let pin = json!({"peer": 51, "namespace": 2, "id": 194});
    let actions = vec![
        set("pin", pin),
        set("canPin", json!(true)),
        set(
            "status",
            json!({"flags": 2, "requestChatTitle": "Pending", "botInviterId": 41, "botOwnerId": 42}),
        ),
        set("botManagerId", json!(42)),
        set("voiceCalls", json!(false)),
        set("videoCalls", json!(false)),
        set("callsPrivate", json!(true)),
        set("voiceMessages", json!(false)),
        set(
            "photo",
            json!({"state": "known", "image": {"namespace": 0, "id": 61}}),
        ),
        set("personalPhoto", json!({"state": "known", "image": null})),
        set(
            "fallbackPhoto",
            json!({"state": "known", "image": {"namespace": 0, "id": 62}}),
        ),
        set("about", json!("Cached")),
        set("botInfo", json!({"d": field("text", json!("Help"))})),
        set("editableBotInfo", editable),
        set("blocked", json!(true)),
        set("groupCount", json!(13)),
        set("scheduled", json!(true)),
        set("knownAutoremove", json!(86_400)),
        set("theme", theme("🐱")),
        set("wallpaper", json!(0xfe_dc_ba)),
        set("flags", json!(0x4000_0104)),
        set("myCopyProtectionEnableDate", json!(1234)),
        op("core"),
        op("equalOriginal"),
        op("equalReload"),
        storage(json!({
            "a": "text", "ebi": {"n": "text", "a": "text", "d": "text"},
            "bi": {"d": "text"}, "pm.p": "long", "pm.n": "int", "pm.i": "int", "b": "int", "cg": "int",
            "ca": "int", "vca": "int", "vma": "int", "cp": "int", "cpm": "int", "hsm": "bool", "fl": "int",
            "pcs": "int", "myCopyProtectionEnableDate": "int", "botManagerId": "long"
        })),
        op("reload"),
        op("core"),
        op("equalReload"),
        set("pin", Value::Null),
        set("botManagerId", Value::Null),
        set("about", Value::Null),
        op("core"),
        op("originalCore"),
    ];
    let changed = overlay(
        defaults(true),
        json!({
            "about": "Cached", "bot": "Help", "editableBot": ["New", "", "New description"],
            "isBlocked": true, "commonGroupCount": 13, "calls": [false, false, false, true],
            "canPin": true, "scheduled": true, "flags": 0x4000_0104, "theme": theme("🐱"),
            "wallpaper": 0xfe_dc_ba, "timeout": ["known", 86_400], "photo": ["known", "61"],
            "personalPhoto": ["known", null], "fallbackPhoto": ["known", "62"],
            "status": {"flags": 2, "title": "Pending", "inviter": "41", "owner": "42"},
            "botManager": "42", "peerIds": ["41", "42"], "pin": ["51", 2, 194], "messageIds": [["51", 2, 194]]
        }),
    );
    let restorable = overlay(changed.clone(), json!({"editableBot": null}));
    let cleared = overlay(
        restorable.clone(),
        json!({"about": null, "pin": null, "botManager": null, "messageIds": []}),
    );
    check(vec![(
        "core copies, exact keys, editable bot reload, and reference removal",
        sequence(Value::Null, vec![], actions),
        json!([
            changed, [false, false, false], false,
            {"a": "Cached", "ebi": {"n": "New", "a": "", "d": "New description"}, "bi": {"d": "Help"},
             "pm.p": "51", "pm.n": 2, "pm.i": 194, "b": 1, "cg": 13, "ca": 0, "vca": 0, "vma": 0,
             "cp": 1, "cpm": 1, "hsm": true, "fl": 0x4000_0104, "myCopyProtectionEnableDate": 1234, "botManagerId": "42"},
            restorable, true, cleared, defaults(true)
        ]),
    )]);
}

#[test]
fn known_empty_cache_fields_and_personal_channel_discriminators_are_distinct() {
    let known = overlay(
        defaults(true),
        json!({
            "timeout": ["known", null], "photo": ["known", null], "personalPhoto": ["known", null],
            "businessIntro": ["known", null], "personalChannel": {"d": 1}
        }),
    );
    let channel = json!({"peerId": {"iv": 96}, "subscriberCount": 0, "topMessageId": -4});
    let mut cases = vec![(
        "known empty values are encoded without losing their discriminator",
        sequence(
            Value::Null,
            vec![],
            vec![
                set("knownAutoremove", Value::Null),
                set("photo", json!({"state": "known", "image": null})),
                set("personalPhoto", json!({"state": "known", "image": null})),
                set("businessIntro", Value::Null),
                set("personalChannel", Value::Null),
                storage(
                    json!({"artv": {"_v": "int", "v": "int"}, "phv": {"_v": "int", "v": "int"},
                           "pphv": {"_v": "int", "v": "int"}, "fphv": {"_v": "int", "v": "int"},
                           "businessIntro": {"_v": "int", "v": "json"}, "pchan": "json"}),
                ),
                op("equalReload"),
                op("reload"),
                op("core"),
                set("autoremove", json!({"_v": field("int", json!(9))})),
                op("core"),
            ],
        ),
        json!([
            {"artv": {"_v": 1, "v": null}, "phv": {"_v": 1, "v": null}, "pphv": {"_v": 1, "v": null},
             "fphv": {"_v": 0}, "businessIntro": {"_v": 1, "v": null}, "pchan": {"d": 1}},
            true, known, overlay(known.clone(), json!({"timeout": ["unknown"]}))
        ]),
    )];
    let full = json!({"d": 1, "v": channel});
    for (name, input, other, stored, equal) in [
        (
            "unknown discriminator",
            json!({"d": 44}),
            json!({"d": 0}),
            json!({"d": 0}),
            true,
        ),
        (
            "explicit null normalizes to omitted channel payload",
            json!({"d": 1, "v": null}),
            json!({"d": 1}),
            json!({"d": 1}),
            true,
        ),
        (
            "known empty is not unknown",
            json!({"d": 1}),
            json!({"d": 0}),
            json!({"d": 1}),
            false,
        ),
        (
            "zero subscribers and negative top message persist",
            full.clone(),
            full.clone(),
            full.clone(),
            true,
        ),
        (
            "channel peer participates in equality",
            full.clone(),
            json!({"d": 1, "v": overlay(channel.clone(), json!({"peerId": {"iv": 97}}))}),
            full.clone(),
            false,
        ),
        (
            "absent count is different from zero",
            full.clone(),
            json!({"d": 1, "v": overlay(channel.clone(), json!({"subscriberCount": null}))}),
            full.clone(),
            false,
        ),
        (
            "top message participates in equality",
            full.clone(),
            json!({"d": 1, "v": overlay(channel.clone(), json!({"topMessageId": null}))}),
            full,
            false,
        ),
    ] {
        cases.push((
            name,
            json!({"kind": "personalChannel", "value": input, "other": other}),
            json!({"stored": stored, "equal": equal}),
        ));
    }
    check(cases);
}

struct StoredCopy {
    field: &'static str,
    key: &'static str,
    value: Value,
    format: Value,
    stored: Value,
    clear: Value,
    cleared: Value,
}

impl StoredCopy {
    fn codable(field: &'static str, key: &'static str, value: Value) -> Self {
        Self::direct(field, key, value, "json")
    }

    fn direct(field: &'static str, key: &'static str, value: Value, format: &str) -> Self {
        Self {
            field,
            key,
            stored: value.clone(),
            value,
            format: json!(format),
            clear: Value::Null,
            cleared: Value::Null,
        }
    }
}

#[test]
fn business_and_profile_fields_round_trip_and_clear_independently() {
    let hours = json!({"timezoneId": "Asia/Dubai", "weeklyTimeIntervals": [{"startMinute": 10, "endMinute": 90}]});
    let location = json!({"address": "Offline office", "coordinates": {"latitude": 25.25, "longitude": 55.75}});
    let recipients = json!({"categories": 4, "additionalPeers": [{"iv": 25}], "excludePeers": [{"iv": 26}], "exclude": false});
    let intro = json!({"title": "Hello", "text": "A test profile"});
    let personal = json!({"peerId": {"iv": 85}, "subscriberCount": 320, "topMessageId": 940});
    let stars = json!({"value": 9_007_199_254_740_993_i64, "nanos": 27});
    let rating = json!({"level": 4, "currentLevelStars": 100, "stars": 221, "nextLevelStars": 300});
    let wallet = json!({"address": "wallet-fixture", "balance": 9_007_199_254_740_993_i64, "stickers": [], "stakedBalance": 14, "monthlyProfit": -2});
    let widget = json!({"canQuery": true, "backgroundQuery": false, "payload": "AwD/", "publicData": "BA==", "publicDataHash": -9});
    let fields = vec![
        StoredCopy::codable("businessHours", "bhrs", hours),
        StoredCopy::codable("businessLocation", "bloc", location),
        StoredCopy::codable(
            "greetingMessage",
            "bgreet",
            json!({"shortcutId": 71, "recipients": recipients, "inactivityDays": 14}),
        ),
        StoredCopy::codable(
            "awayMessage",
            "baway",
            json!({"shortcutId": 72, "recipients": recipients, "schedule": {"discriminator": 1}, "sendWhenOffline": true}),
        ),
        StoredCopy::codable(
            "connectedBot",
            "bbot",
            json!({"id": {"iv": 87}, "recipients": recipients, "rights": {"v": 5}, "device": "Fixture", "date": 72, "location": "Offline"}),
        ),
        StoredCopy {
            field: "businessIntro",
            key: "businessIntro",
            value: intro.clone(),
            format: json!({"_v": "int", "v": "json"}),
            stored: json!({"_v": 1, "v": intro}),
            clear: Value::Null,
            cleared: json!({"_v": 1, "v": null}),
        },
        StoredCopy::codable(
            "birthday",
            "bday",
            json!({"day": 29, "month": 2, "year": 2000}),
        ),
        StoredCopy {
            field: "personalChannel",
            key: "pchan",
            value: personal.clone(),
            format: json!("json"),
            stored: json!({"d": 1, "v": personal}),
            clear: Value::Null,
            cleared: json!({"d": 1}),
        },
        StoredCopy::direct("starGiftsCount", "starGiftsCount", json!(0), "int"),
        StoredCopy::codable(
            "starRefProgram",
            "starRefProgram",
            json!({"botId": {"iv": 86}, "commissionPermille": 23, "durationMonths": 6, "endDate": 9700, "dailyRevenuePerUser": stars}),
        ),
        StoredCopy::codable(
            "verification",
            "verification",
            json!({"botId": {"iv": 88}, "iconFileId": 901, "description": "Verified", "descriptionEntities": []}),
        ),
        StoredCopy::codable("sendPaidMessageStars", "sendPaidMessageStars", stars),
        StoredCopy {
            clear: json!(0),
            cleared: json!(0),
            ..StoredCopy::direct("disallowedGifts", "disallowedGifts", json!(18), "int")
        },
        StoredCopy::codable(
            "botGroupAdminRights",
            "botGroupAdminRights",
            json!({"f": 17}),
        ),
        StoredCopy::codable(
            "botChannelAdminRights",
            "botChannelAdminRights",
            json!({"f": 67}),
        ),
        StoredCopy::codable("starRating", "starRating", rating.clone()),
        StoredCopy::codable(
            "pendingStarRating",
            "pendingStarRating",
            json!({"rating": rating, "timestamp": 178}),
        ),
        StoredCopy::codable("mainProfileTab", "mainProfileTab", json!(5)),
        StoredCopy::codable(
            "note",
            "note",
            json!({"text": "Contact", "entities": [{"start": 0, "end": 4, "_rawValue": 6}]}),
        ),
        StoredCopy::direct(
            "myCopyProtectionEnableDate",
            "myCopyProtectionEnableDate",
            json!(17),
            "int",
        ),
        StoredCopy {
            stored: json!("703"),
            ..StoredCopy::direct("botManagerId", "botManagerId", json!(703), "long")
        },
        StoredCopy::direct("gramAddress", "gramAddress", json!("gram-fixture"), "text"),
        StoredCopy::codable("walletCard", "walletCard", wallet.clone()),
        StoredCopy::codable(
            "shareTheme",
            "shareTheme",
            json!({"emojis": [{"v": "💡"}], "backdropId": 24}),
        ),
        StoredCopy::codable("botProfileWidget", "botProfileWidget", widget.clone()),
    ];

    let mut setup = vec![set("about", json!("Original")), set("savedMusic", file(97))];
    let mut schema = json!({"a": "text"});
    let mut stored = json!({"a": "Original"});
    for entry in &fields {
        setup.push(set(entry.field, entry.value.clone()));
        schema[entry.key] = entry.format.clone();
        stored[entry.key] = entry.stored.clone();
    }
    let mut actions = vec![
        storage(schema.clone()),
        op("equalReload"),
        op("reload"),
        op("equalOriginal"),
        storage(schema.clone()),
        op("core"),
    ];
    let core = overlay(
        defaults(true),
        json!({
            "about": "Original", "businessIntro": ["known", intro], "personalChannel": {"d": 1, "v": personal},
            "botManager": "703", "peerIds": ["703"], "savedMusic": "97"
        }),
    );
    let mut observations = vec![
        stored.clone(),
        json!(true),
        json!([false, true, true]),
        stored.clone(),
        core.clone(),
    ];
    for entry in fields {
        actions.extend([
            op("reset"),
            set(entry.field, entry.clear),
            op("equalOriginal"),
            op("equalReload"),
            storage(schema.clone()),
        ]);
        let mut cleared = stored.clone();
        cleared[entry.key] = entry.cleared;
        observations.extend([json!([false, false, false]), json!(true), cleared]);
    }
    actions.extend([
        op("reset"),
        set("savedMusic", Value::Null),
        op("equalOriginal"),
        op("core"),
        op("originalCore"),
    ]);
    observations.extend([
        json!([false, false, false]),
        overlay(core.clone(), json!({"savedMusic": null})),
        core,
    ]);
    check(vec![(
        "independent business and profile copies preserve all other stored fields",
        sequence(Value::Null, setup, actions),
        json!(observations),
    )]);
}

#[test]
fn preview_media_equality_is_distinct_from_persisted_timestamp_and_language_order() {
    let item = json!({"file": file(81), "timestamp": 48});
    let changed = json!({"file": file(81), "timestamp": 49});
    let different = json!({"file": file(82), "timestamp": 48});
    let original = json!({"items": [item], "alternativeLanguageCodes": ["en", "ar"]});
    let different_order = json!({"items": [item], "alternativeLanguageCodes": ["ar", "en"]});
    let refreshed = json!({"items": [changed], "alternativeLanguageCodes": ["en", "ar"]});
    let core = overlay(
        defaults(true),
        json!({"preview": {"items": [["81", 48]], "languages": ["en", "ar"]}}),
    );
    let actions = vec![
        op("equalReload"),
        op("reload"),
        op("core"),
        set("botPreview", refreshed),
        op("equalOriginal"),
        op("reload"),
        op("core"),
        set("botPreview", different_order),
        op("equalOriginal"),
        op("equalReload"),
        set(
            "botPreview",
            json!({"items": [], "alternativeLanguageCodes": ["en", "ar"]}),
        ),
        op("equalOriginal"),
        set("botPreview", Value::Null),
        op("equalOriginal"),
        op("core"),
        op("originalCore"),
    ];
    check(vec![
        (
            "preview item equality ignores time but Codable keeps it",
            json!({"kind": "previewItem", "value": item, "other": changed}),
            json!({"equal": true, "storedTimestamp": 48, "storedChanged": true, "restored": ["81", 48]}),
        ),
        (
            "a different media id changes item equality and wire content",
            json!({"kind": "previewItem", "value": item, "other": different}),
            json!({"equal": false, "storedTimestamp": 48, "storedChanged": true, "restored": ["81", 48]}),
        ),
        (
            "saved preview copies distinguish language order and removal",
            sequence(Value::Null, vec![set("botPreview", original)], actions),
            json!([
                true,
                core,
                [false, true, true],
                overlay(
                    core.clone(),
                    json!({"preview": {"items": [["81", 49]], "languages": ["en", "ar"]}})
                ),
                [false, false, false],
                true,
                [false, false, false],
                [false, false, false],
                defaults(true),
                core
            ]),
        ),
    ]);
}

#[test]
fn premium_gift_and_editable_bot_codecs_preserve_compact_fields() {
    let gift = json!({"months": "int", "currency": "text", "amount": "long", "botUrl": "text", "storeProductId": "text"});
    let editable = json!({"n": "text", "a": "text", "d": "text"});
    check(vec![
        (
            "premium gift keeps full-width amounts and links",
            json!({"kind": "premiumGift", "fields": gift, "record": {
                "months": field("int", json!(3)), "currency": field("text", json!("AED")),
                "amount": field("long", json!(9_007_199_254_740_993_i64)),
                "botUrl": field("text", json!("https://offline.invalid/gift")), "storeProductId": field("text", json!("fixture.sku"))
            }}),
            json!({"stored": {"months": 3, "currency": "AED", "amount": "9007199254740993", "botUrl": "https://offline.invalid/gift", "storeProductId": "fixture.sku"}, "equalReload": true}),
        ),
        (
            "missing gift links are explicitly nil in storage",
            json!({"kind": "premiumGift", "fields": gift, "record": {
                "months": field("int", json!(6)), "currency": field("text", json!("EUR")), "amount": field("long", json!(54))
            }}),
            json!({"stored": {"months": 6, "currency": "EUR", "amount": "54", "botUrl": null, "storeProductId": null}, "equalReload": true}),
        ),
        (
            "editable bot copies use separate name, about and description fields",
            json!({"kind": "editableBot", "fields": editable, "record": {
                "n": field("text", json!("Initial")), "a": field("text", json!("About")), "d": field("text", json!("Description"))
            }, "changes": [
                {"field": "name", "value": "New"}, {"field": "about", "value": ""}, {"field": "description", "value": "New description"}
            ]}),
            json!({"original": {"n": "Initial", "a": "About", "d": "Description"},
                   "stored": {"n": "New", "a": "", "d": "New description"}, "equalReload": true}),
        ),
    ]);
}

fn hours(timezone: &str, intervals: &[(i32, i32)]) -> Value {
    let intervals: Vec<_> = intervals
        .iter()
        .map(|(start, end)| json!({"startMinute": start, "endMinute": end}))
        .collect();
    json!({"timezoneId": timezone, "weeklyTimeIntervals": intervals})
}

#[test]
fn business_hours_merge_overlaps_and_keep_overnight_and_nearly_full_days() {
    let first = hours(
        "UTC",
        &[
            (0, 1000),
            (900, 1440),
            (2820, 2940),
            (3120, 3180),
            (5760, 7199),
            (9000, 8900),
        ],
    );
    let second = hours(
        "Asia/Dubai",
        &[
            (480, 540),
            (510, 570),
            (1380, 1560),
            (2880, 4319),
            (5000, 4999),
        ],
    );
    let closed = json!({"kind": "closed"});
    let open = json!({"kind": "open"});
    check(vec![
        (
            "full day, overnight remainder, separated block and nearly full day",
            json!({"kind": "businessHours", "value": first, "minutes": [2939, 2940, 7198, 7199]}),
            json!({"count": 3059, "samples": [true, false, true, false], "stored": first,
                   "days": [open, {"kind": "intervals", "minutes": [[1380, 1500]]},
                            {"kind": "intervals", "minutes": [[240, 300]]}, closed, open, closed, closed]}),
        ),
        (
            "overnight interval joins its starting day",
            json!({"kind": "businessHours", "value": second, "minutes": [1440, 1560, 4319]}),
            json!({"count": 1709, "samples": [true, false, false], "stored": second,
                   "days": [{"kind": "intervals", "minutes": [[480, 570], [1380, 1560]]}, closed, open, closed, closed, closed, closed]}),
        ),
        (
            "interval encoder clamps to the persisted signed 32-bit bounds",
            json!({"kind": "workingInterval", "start": -2_147_483_649_i64, "end": 2_147_483_648_i64}),
            json!({"startMinute": i32::MIN, "endMinute": i32::MAX}),
        ),
    ]);
}

use serde_json::{json, Value};

const GROUP: i64 = (1 << 32) | 73;
const CHANNEL: i64 = (1 << 56) | (2 << 32) | 1;
const HASH: i64 = -9_007_199_254_740_995;
const TEXT: i32 = 1 << 25;
const PHOTOS: i32 = 1 << 19;
const VOICE: i32 = 1 << 23;
const PIN: i32 = 1 << 17;
const WELCOME: i32 = 1 << 20;
const SEND_TYPES: [i32; 10] = [
    TEXT,
    1 << 21,
    VOICE,
    PHOTOS,
    1 << 20,
    1 << 3,
    1 << 8,
    1 << 24,
    1 << 6,
    1 << 22,
];

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let results = crate::common::batch("linked-groups", &inputs);
    for ((input, expected), actual) in inputs.iter().zip(expected).zip(results) {
        assert_eq!(actual, expected, "input {input}");
    }
}

fn group(role: Value, membership: i32, flags: i32, ban: Value) -> Value {
    json!({
        "id":GROUP,"title":"Community 🌱","photo":[],"count":31,"role":role,
        "membership":membership,"flags":flags,"ban":ban,"migration":null,
        "date":1_700_000_000,"version":4
    })
}

fn with_photo_and_migration(mut value: Value) -> Value {
    value["photo"] = json!([[48, 64, [128, 512], true, true]]);
    value["migration"] = json!([CHANNEL, HASH]);
    value
}

#[test]
fn group_flag_masks_and_copy_protection_are_independent() {
    let mut cases = vec![(
        json!({"op":"masks"}),
        json!({"deactivated":2,"voice":4,"activeVoice":8,"copyProtection":16,
        "customRanks":32,"member":0,"left":1,"removed":2}),
    )];
    for (flags, protected) in [
        (0, false),
        (2, false),
        (4, false),
        (8, false),
        (16, true),
        (32, false),
        (36, false),
        (24, true),
        (0x432, true),
    ] {
        let g = group(json!(["member"]), 0, flags, json!(null));
        cases.push((
            json!({"op":"permissions","group":g,"masks":[TEXT]}),
            json!([true, false, protected, [false]]),
        ));
    }
    check(cases);
}

#[test]
fn any_one_available_content_type_allows_sending() {
    let all: i32 = SEND_TYPES.iter().sum();
    let restricted = group(json!(["member"]), 0, 0, json!([all, i32::MAX]));
    let mut cases = vec![(
        json!({"op":"permissions","group":restricted,"masks":[TEXT | VOICE,TEXT | PIN,all]}),
        json!([false, false, false, [true, false, true]]),
    )];
    for allowed in SEND_TYPES {
        let remaining = all ^ allowed;
        let g = group(json!(["member"]), 0, 0, json!([remaining, i32::MAX]));
        cases.push((
            json!({"op":"permissions","group":g,"masks":[allowed,remaining,all]}),
            json!([true, false, false, [false, true, false]]),
        ));
    }
    check(cases);
}

#[test]
fn welcome_management_and_ban_exemptions_follow_role_across_memberships() {
    let mut cases = Vec::new();
    for membership in [0, 1, 2] {
        for (role, expected) in [
            (
                json!(["creator", "Founder"]),
                json!([true, true, false, [false, false]]),
            ),
            (
                json!(["admin", "Moderator", 16]),
                json!([true, false, false, [false, false]]),
            ),
            (
                json!(["admin", null, WELCOME]),
                json!([true, true, false, [false, false]]),
            ),
            (
                json!(["admin", "", 0]),
                json!([true, false, false, [false, false]]),
            ),
            (
                json!(["member"]),
                json!([false, false, false, [true, true]]),
            ),
        ] {
            let g = group(role, membership, 0, json!([i32::MAX, i32::MAX]));
            cases.push((
                json!({"op":"permissions","group":g,"masks":[TEXT | PHOTOS,PIN]}),
                expected,
            ));
        }
    }
    check(cases);
}

#[test]
fn copy_updates_preserve_nested_fields_and_use_only_requested_versions() {
    let original = with_photo_and_migration(group(
        json!(["creator", "Founder"]),
        1,
        4,
        json!([(1 << 24) | PIN, 30]),
    ));
    let mut flagged = original.clone();
    flagged["flags"] = json!(18);
    flagged["version"] = json!(10);
    let mut unrestricted = flagged.clone();
    unrestricted["ban"] = json!(null);
    unrestricted["version"] = json!(11);
    let mut recounted = unrestricted.clone();
    recounted["count"] = json!(0);
    let index = json!(["Community 🌱", []]);
    let privileged = json!([true, true, true, [false]]);
    let member = group(json!(["member"]), 0, 0, json!(null));
    let all: i32 = SEND_TYPES.iter().sum();
    let mut restricted = member.clone();
    restricted["ban"] = json!([all, 77]);
    restricted["version"] = json!(5);
    let mut partial = restricted.clone();
    partial["ban"] = json!([PHOTOS, 78]);
    let normal = json!([true, false, false, [false]]);
    check([
        (
            json!({"op":"updates","group":original,"masks":[PIN],"actions":[["flags",18,10],["ban",null,11],["count",0]]}),
            json!([
                [original, index, true, [true, true, false, [false]]],
                [flagged, index, false, privileged],
                [unrestricted, index, false, privileged],
                [recounted, index, false, privileged]
            ]),
        ),
        (
            json!({"op":"updates","group":member,"masks":[TEXT],"actions":[["count",31],["ban",[all,77],5],["ban",[PHOTOS,78],5],["ban",null,4]]}),
            json!([
                [member, index, true, normal],
                [member, index, true, normal],
                [restricted, index, false, [false, false, false, [true]]],
                [partial, index, false, normal],
                [member, index, true, normal]
            ]),
        ),
    ]);
}

#[test]
fn role_postbox_tags_preserve_optional_ranks_and_admin_rights() {
    check(
        [
            (json!(["creator", "Founder"]), json!([0, "Founder", null])),
            (json!(["creator", null]), json!([0, null, null])),
            (
                json!(["admin", "Host", WELCOME | 128]),
                json!([1, "Host", 1_048_704]),
            ),
            (
                json!(["admin", null, WELCOME | 128]),
                json!([1, null, 1_048_704]),
            ),
            (json!(["admin", "", 0]), json!([1, "", 0])),
            (json!(["member"]), json!([2, null, null])),
        ]
        .map(|(role, mut fields)| {
            fields.as_array_mut().unwrap().push(role.clone());
            (json!({"op":"role","role":role}), fields)
        }),
    );
}

#[test]
fn postbox_preserves_wire_fields_photos_large_migrations_and_decoded_permissions() {
    let host = with_photo_and_migration(group(
        json!(["admin", "Host", WELCOME | 128]),
        2,
        0x432,
        json!([TEXT | PHOTOS, 77]),
    ));
    let member = group(json!(["member"]), 0, 0, json!(null));
    let creator = group(json!(["creator", null]), 1, 4, json!([PIN, 0]));
    check([
        (host,2,0x432,json!(CHANNEL),json!(HASH),json!([true,true,true,[false]])),
        (member,0,0,json!(null),json!(null),json!([true,false,false,[false]])),
        (creator,1,4,json!(null),json!(null),json!([true,true,false,[false]])),
    ].map(|(g,m,f,id,hash,permissions)| {
        let wire = json!({"i":GROUP,"t":"Community 🌱","pc":31,"m":m,"f":f,"mr.i":id,"mr.a":hash,"d":1_700_000_000,"v":4});
        (json!({"op":"postbox","group":g,"masks":[TEXT]}),json!([wire,g,true,permissions]))
    }));
}

#[test]
fn modern_roles_override_legacy_roles_and_migration_requires_both_fields() {
    let defaults = json!({"id":0,"title":"","photo":[],"count":0,"role":["member"],"membership":0,
                          "flags":0,"ban":null,"migration":null,"date":0,"version":0});
    let mut creator = defaults.clone();
    creator["role"] = json!(["creator", null]);
    let mut admin = defaults.clone();
    admin["role"] = json!(["admin", "Host", 128]);
    admin["membership"] = json!(2);
    admin["migration"] = json!([CHANNEL, HASH]);
    check([
        (json!({"op":"legacy","i32":{},"i64":{}}), defaults.clone()),
        (
            json!({"op":"legacy","i32":{"r":0},"i64":{"mr.i":CHANNEL}}),
            creator,
        ),
        (
            json!({"op":"legacy","i32":{"r":1},"i64":{"mr.a":HASH}}),
            defaults.clone(),
        ),
        (
            json!({"op":"legacy","i32":{"r":-1},"i64":{}}),
            defaults.clone(),
        ),
        (
            json!({"op":"legacy","i32":{"r":0},"i64":{},"rv":["member"]}),
            defaults,
        ),
        (
            json!({"op":"legacy","i32":{"r":0,"m":2},"i64":{"mr.i":CHANNEL,"mr.a":HASH},"rv":["admin","Host",128]}),
            admin,
        ),
    ]);
}

#[test]
fn flatbuffers_preserve_roles_membership_and_optional_references() {
    let mut admin = group(
        json!(["admin", "Host", WELCOME | 128]),
        2,
        0x432,
        json!([TEXT, 77]),
    );
    admin["migration"] = json!([CHANNEL, HASH]);
    check(
        [
            group(json!(["member"]), 0, 0, json!(null)),
            group(json!(["creator", null]), 1, 4, json!([PIN, i32::MAX])),
            group(json!(["creator", "Founder"]), 0, 32, json!(null)),
            group(json!(["admin", null, 0]), 1, 16, json!(null)),
            admin,
        ]
        .map(|g| (json!({"op":"flatbuffers","group":g}), json!([g, true]))),
    );
}

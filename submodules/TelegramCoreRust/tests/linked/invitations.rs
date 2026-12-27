use serde_json::{json, Value};

const GROUP: i64 = (1_i64 << 32) + 81;
const CHANNEL: i64 = (2_i64 << 32) + 82;
const MEMBER: i64 = (1_i64 << 32) + 83;
const CREATE: &str = "messages.exportChatInvite";
const EDIT: &str = "messages.editExportedChatInvite";
const LIST: &str = "messages.getExportedChatInvites";
const IMPORTERS: &str = "messages.getChatInviteImporters";
const HIDE: &str = "messages.hideChatJoinRequest";
const HIDE_ALL: &str = "messages.hideAllChatJoinRequests";
const STUDY: &str = "https://t.me/+study";

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|n| n.to_le_bytes()).collect()
}
fn long(n: i64) -> Vec<u8> {
    n.to_le_bytes().to_vec()
}
fn text(s: &str) -> Vec<u8> {
    let mut data = if s.len() < 254 {
        vec![s.len() as u8]
    } else {
        words(&[254 | ((s.len() as u32) << 8)])
    };
    data.extend_from_slice(s.as_bytes());
    while data.len() % 4 != 0 {
        data.push(0);
    }
    data
}
fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn group() -> Vec<u8> {
    words(&[0x35a95cb9, 81, 0])
}
fn channel() -> Vec<u8> {
    words(&[0x27bcbbfc, 82, 0, 1082, 0])
}
fn user(id: i64) -> Vec<u8> {
    [words(&[0xf21158c6]), long(id), long(id + 1000)].concat()
}
fn empty_user(id: i64) -> Vec<u8> {
    [words(&[0xd3bc4b7a]), long(id)].concat()
}
fn invite(link: &str, date: u32, flags: u32) -> Vec<u8> {
    [
        words(&[0xa22cbd96, flags]),
        text(link),
        long(1000),
        words(&[date]),
    ]
    .concat()
}
fn page(items: &[Vec<u8>], total: u32, users: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0xbdc62dcc, total]), vector(items), vector(users)].concat()
}
fn group_peer(id: i64, creator: bool) -> Value {
    json!({"peer":id,"kind":"group","creator":creator,"title":"Fixture group","members":6})
}
fn channel_peer(creator: bool) -> Value {
    json!({"peer":CHANNEL,"kind":"channel","creator":creator,"title":"Fixture channel","hash":1082})
}
fn groups() -> Value {
    json!([group_peer(GROUP, false)])
}
fn both() -> Value {
    json!([group_peer(GROUP, false), channel_peer(false)])
}
fn record(link: &str, date: u32, permanent: bool, revoked: bool) -> Value {
    json!({"t":0,"l":link,"permanent":permanent,"requestApproval":false,"revoked":revoked,"adminId":1000,"date":date})
}
fn paid() -> Value {
    json!({"t":0,"l":STUDY,"title":"Weekly","permanent":false,"requestApproval":true,"revoked":false,
        "adminId":72_057_594_037_927_937_i64,"date":80,"startDate":81,"expireDate":99,"usageLimit":100,"count":2,"requestedCount":5,
        "pricing":{"period":300,"starsAmount":{"value":22,"nanos":125000000}}})
}
fn scenario(
    peers: Value,
    users: &[i64],
    replies: Value,
    actions: Value,
    trace: Value,
    requests: Value,
) -> (Value, Value) {
    (
        json!({"users":users,"peers":peers,"replies":replies,"routes":{},"actions":actions}),
        json!({"trace":trace,"requests":requests}),
    )
}
fn check(cases: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    assert_eq!(
        crate::common::batch("linked-invitations", &inputs),
        expected
    );
}

#[test]
fn create_and_edit_preserve_subscription_fields_and_distinguish_replacement_errors_and_missing_peers(
) {
    let link = "https://example.test/invite";
    let price = [words(&[0x05416d58, 300]), long(25)].concat();
    let created = [
        invite(link, 80, 0x368),
        words(&[9]),
        text("Paid"),
        price.clone(),
    ]
    .concat();
    let edited = [invite(link, 91, 0x108), words(&[8]), text("Edited")].concat();
    let changed = [
        words(&[0x1871be50]),
        edited.clone(),
        vector(&[empty_user(77)]),
    ]
    .concat();
    let replaced = [words(&[0x222600ef]), edited, created.clone(), vector(&[])].concat();
    let create = [
        words(&[0xa455de90, 0x3b]),
        group(),
        words(&[120, 20]),
        text("Paid"),
        price,
    ]
    .concat();
    let basic_create = [words(&[0xa455de90, 0]), group()].concat();
    let edit = [
        words(&[0xbdca2f75, 0x1b]),
        group(),
        text(link),
        words(&[130, 17, 0xbc799737]),
        text("Edited"),
    ]
    .concat();
    let basic_edit = [words(&[0xbdca2f75, 0]), group(), text(link)].concat();
    let minimal = json!({"op":"edit","peer":GROUP,"link":link});
    let pricing = json!({"period":300,"starsAmount":{"value":25,"nanos":0}});
    let initial = json!({"t":0,"l":link,"title":"Paid","permanent":true,"requestApproval":true,"revoked":false,"adminId":1000,"date":80,"count":9,"pricing":pricing});
    let updated = json!({"t":0,"l":link,"title":"Edited","permanent":false,"requestApproval":false,"revoked":false,"adminId":1000,"date":91,"count":8});
    check(vec![scenario(
        groups(),
        &[],
        json!({(CREATE):[created,"CHAT_ADMIN_REQUIRED"],(EDIT):[changed,replaced,"INVITE_HASH_EXPIRED"]}),
        json!([{"op":"create","peer":GROUP,"title":"Paid","expires":120,"limit":20,"approval":true,"pricing":pricing},
        {"op":"edit","peer":GROUP,"link":link,"title":"Edited","expires":130,"limit":17,"approval":false},
        {"op":"peer","peer":77},minimal,minimal,{"op":"create","peer":GROUP,"approval":false},
        {"op":"create","peer":404},{"op":"edit","peer":404,"link":link}]),
        json!([
            initial,
            updated,
            77,
            null,
            "generic",
            "generic",
            "completed",
            "completed"
        ]),
        json!({(CREATE):[create,basic_create],(EDIT):[edit,basic_edit,basic_edit]}),
    )]);
}

#[test]
fn edit_encodes_explicit_true_empty_titles_and_utf8_length_boundaries() {
    let cases = [String::new(), "é".repeat(126) + "a", "é".repeat(127)]
        .into_iter()
        .map(|title| {
            let reply = [words(&[0x1871be50, 0xed107ab7]), vector(&[])].concat();
            let request = [
                words(&[0xbdca2f75, 0x18]),
                channel(),
                text("link"),
                words(&[0x997275b5]),
                text(&title),
            ]
            .concat();
            scenario(
                json!([channel_peer(false)]),
                &[],
                json!({(EDIT):[reply]}),
                json!([{"op":"edit","peer":CHANNEL,"link":"link","approval":true,"title":title}]),
                json!([{"t":1}]),
                json!({(EDIT):[request]}),
            )
        })
        .collect();
    check(cases);
}

#[test]
fn only_permanent_pairs_replace_the_cached_invite_and_keep_the_peer_description() {
    let old = "https://example.test/old";
    let new = "https://example.test/new";
    let replacement = |first, second| [words(&[0x222600ef]), first, second, vector(&[])].concat();
    let permanent = replacement(invite(old, 80, 0x21), invite(new, 80, 0x20));
    let ordinary = replacement(invite(old, 80, 1), invite("other", 80, 0));
    let single = [words(&[0x1871be50]), invite(old, 80, 1), vector(&[])].concat();
    let request = |target| [words(&[0xbdca2f75, 4]), target, text(old)].concat();
    let c = request(channel());
    let revoke = |peer| json!({"op":"revoke","peer":peer,"link":old});
    let cache = |peer| json!({"op":"cache","peer":peer});
    let saved = record(new, 80, true, false);
    let replaced = json!(["replace", record(old, 80, true, true), saved]);
    let previous = record(old, 80, false, true);
    let unchanged = json!(["Channel details", saved]);
    check(vec![scenario(
        both(),
        &[],
        json!({(EDIT):[permanent,permanent,ordinary,single,"INVITE_HASH_EXPIRED"]}),
        json!([{"op":"seedGroup","peer":GROUP,"about":"Group details"},{"op":"seedChannel","peer":CHANNEL,"about":"Channel details"},
            revoke(GROUP),revoke(CHANNEL),cache(GROUP),cache(CHANNEL),revoke(CHANNEL),cache(CHANNEL),revoke(CHANNEL),revoke(CHANNEL),cache(CHANNEL)]),
        json!([
            replaced,
            replaced,
            ["Group details", saved],
            unchanged,
            ["replace", previous, record("other", 80, false, false)],
            unchanged,
            ["update", previous],
            "generic",
            unchanged
        ]),
        json!({(EDIT):[request(group()),c,c,c,c]}),
    )]);
}

#[test]
fn persistent_revocation_creates_channel_cache_but_updates_only_existing_group_cache() {
    let call = |peer| json!({"op":"persistent","peer":peer});
    let read = |peer| json!({"op":"cache","peer":peer});
    let first = record("permanent-group", 80, true, false);
    let second = record("permanent-channel", 80, true, false);
    let third = record("replacement-group", 80, true, false);
    let requests =
        [group(), channel(), group()].map(|target| [words(&[0xa455de90, 4]), target].concat());
    check(vec![scenario(
        both(),
        &[13],
        json!({(CREATE):[invite("permanent-group",80,32),invite("permanent-channel",80,32),invite("replacement-group",80,32)]}),
        json!([call(GROUP),call(CHANNEL),call(13),call(404),read(GROUP),read(CHANNEL),{"op":"seedGroup","peer":GROUP},call(GROUP),read(GROUP)]),
        json!([
            first,
            second,
            "completed",
            "completed",
            null,
            [null, second],
            third,
            [null, third]
        ]),
        json!({(CREATE):requests}),
    )]);
}

#[test]
fn listing_persists_users_and_delete_all_absorbs_errors_while_single_delete_fails() {
    let delete = "messages.deleteExportedChatInvite";
    let all = "messages.deleteRevokedExportedChatInvites";
    let rows = page(
        &[invite("old", 70, 1), words(&[0xed107ab7])],
        20,
        &[empty_user(78)],
    );
    let ok = words(&[0x997275b5]);
    let list = [
        words(&[0xa2b5a3f6, 12]),
        group(),
        user(11),
        words(&[80]),
        text(STUDY),
        words(&[50]),
    ]
    .concat();
    let own = [words(&[0xa2b5a3f6, 0]), group(), user(1000), words(&[50])].concat();
    let single = [words(&[0xd464a42b]), group(), text("old")].concat();
    let bulk = [words(&[0x56987bd5]), group(), user(11)].concat();
    let remove = |peer| json!({"op":"delete","peer":peer,"link":"old"});
    let clear = |admin| json!({"op":"deleteAll","peer":GROUP,"admin":admin});
    check(vec![scenario(
        groups(),
        &[11, 1000],
        json!({(LIST):[rows,"CHAT_ADMIN_REQUIRED"],(delete):[ok,"INVITE_HASH_EXPIRED"],(all):[ok,"CHAT_ADMIN_REQUIRED"]}),
        json!([{"op":"list","peer":GROUP,"revoked":true,"admin":11,"offset":paid()},{"op":"peer","peer":78},
        {"op":"list","peer":GROUP,"revoked":false},{"op":"list","peer":404,"revoked":false},{"op":"list","peer":GROUP,"revoked":false,"admin":404},
        remove(GROUP),remove(GROUP),remove(404),clear(11),clear(11),clear(404)]),
        json!([[[record("old",70,false,true),{"t":1}],20],78,null,null,null,"completed","generic","completed",true,true,true]),
        json!({(LIST):[list,own],(delete):[single,single],(all):[bulk,bulk]}),
    )]);
}

#[test]
fn creators_require_ownership_exclude_self_and_missing_users_and_persist_resolved_admins() {
    let method = "messages.getAdminsWithInvites";
    let admin =
        |id, active, revoked| [words(&[0xf2ecef23]), long(id), words(&[active, revoked])].concat();
    let reply = [
        words(&[0xb69b72d7]),
        vector(&[admin(1000, 13, 11), admin(77, 8, 3), admin(404, 10, 4)]),
        vector(&[empty_user(1000), empty_user(77)]),
    ]
    .concat();
    let requests =
        [group(), channel(), group()].map(|target| [words(&[0x3920e6ef]), target].concat());
    let creators = |peer| json!({"op":"creators","peer":peer});
    check(vec![scenario(
        json!([
            group_peer(GROUP, true),
            channel_peer(true),
            group_peer(MEMBER, false)
        ]),
        &[],
        json!({(method):[reply,reply,"CHAT_ADMIN_REQUIRED"]}),
        json!([creators(GROUP),creators(CHANNEL),{"op":"peer","peer":77},creators(GROUP),creators(MEMBER),creators(505)]),
        json!([[[77, 8, 3]], [[77, 8, 3]], 77, [], [], []]),
        json!({(method):requests}),
    )]);
}

fn state(items: Value, more: bool, count: i32) -> Value {
    json!([items, false, true, more, count])
}

#[test]
fn exported_context_deduplicates_pages_mutates_in_order_clears_cache_and_reloads() {
    let stale = json!({"invitations":[paid()],"canLoadMore":true,"count":81});
    let first = page(
        &[invite("a", 90, 0), invite("b", 80, 0), invite("a", 70, 0)],
        55,
        &[],
    );
    let second = page(&[invite("b", 60, 0), invite("c", 50, 0)], 30, &[]);
    let fresh = page(&[invite("fresh", 99, 0)], 1, &[]);
    let start = [words(&[0xa2b5a3f6, 8]), group(), user(1000), words(&[50])].concat();
    let next = |date, link: &str| {
        [
            words(&[0xa2b5a3f6, 12]),
            group(),
            user(1000),
            words(&[date]),
            text(link),
            words(&[100]),
        ]
        .concat()
    };
    let read = json!({"op":"exportedState"});
    let more = json!({"op":"moreExported"});
    let a = record("a", 90, false, false);
    let b = record("b", 80, false, false);
    let c = record("c", 50, false, false);
    let revoked = record("c", 50, false, true);
    let reloaded = record("fresh", 99, false, false);
    check(vec![scenario(
        groups(),
        &[1000],
        json!({(LIST):[first,second,page(&[],15,&[]),fresh]}),
        json!([{"op":"seedExported","peer":GROUP,"revoked":true,"entry":stale},
        {"op":"openExported","peer":GROUP,"revoked":true,"force":true},read,more,read,more,read,{"op":"add","index":2},read,
        {"op":"update","index":0,"revoked":true},read,{"op":"remove","index":2},read,{"op":"clear"},read,
        {"op":"readExported","peer":GROUP,"revoked":true,"waitCount":0},{"op":"reload"},read,
        {"op":"readExported","peer":GROUP,"revoked":true,"waitCount":1}]),
        json!([state(json!([a,b]),true,55),state(json!([a,b,c]),true,30),state(json!([a,b,c]),false,3),
        state(json!([c,a,b]),false,3),state(json!([revoked,a,b]),false,3),state(json!([revoked,a]),false,3),
        state(json!([]),false,0),{"invitations":[],"canLoadMore":false,"count":0},state(json!([reloaded]),true,1),
        {"invitations":[reloaded],"canLoadMore":false,"count":1}]),
        json!({(LIST):[start,next(80,"b"),next(50,"c"),start]}),
    )]);
}

fn importer(id: i64, date: u32) -> Vec<u8> {
    [words(&[0x8c5adfd9, 0]), long(id), words(&[date])].concat()
}
fn importers(rows: &[Vec<u8>], total: u32) -> Vec<u8> {
    [words(&[0x81b6b00a, total]), vector(rows), vector(&[])].concat()
}
fn row(id: i64, date: u32) -> Value {
    json!([id, date, null, null, false])
}
fn importer_start(flags: u32, target: Vec<u8>, query: &str, limit: u32) -> Vec<u8> {
    [
        words(&[0xdf04dd4e, flags]),
        target,
        text(query),
        words(&[0, 0xb98886cf, limit]),
    ]
    .concat()
}

#[test]
fn importer_pages_use_last_resolved_user_filter_missing_peers_and_keep_first_duplicate() {
    let details = [
        words(&[0x8c5adfd9, 14]),
        long(11),
        words(&[90]),
        text("Hello"),
        long(99),
    ]
    .concat();
    let first = importers(
        &[
            details,
            importer(404, 89),
            importer(12, 85),
            importer(11, 80),
        ],
        15,
    );
    let second = importers(&[importer(12, 70), importer(13, 65)], 1);
    let next = |date, id| {
        [
            words(&[0xdf04dd4e, 2]),
            group(),
            text(STUDY),
            words(&[date]),
            user(id),
            words(&[50]),
        ]
        .concat()
    };
    let read = json!({"op":"importerState"});
    let more = json!({"op":"moreImporters"});
    let initial = json!([[11, 90, "Hello", 99, true], row(12, 85)]);
    let full = json!([[11, 90, "Hello", 99, true], row(12, 85), row(13, 65)]);
    check(vec![scenario(
        groups(),
        &[11, 12, 13],
        json!({(IMPORTERS):[first,second,importers(&[],100)]}),
        json!([{"op":"openImporters","peer":GROUP,"invite":paid(),"requested":false},read,more,read,more,read]),
        json!([
            state(initial, true, 15),
            state(full.clone(), true, 3),
            state(full, false, 3)
        ]),
        json!({(IMPORTERS):[importer_start(2,group(),STUDY,10),next(85,12),next(65,13)]}),
    )]);
}

fn moderation(mut case: (Value, Value)) -> (Value, Value) {
    let ok = words(&[0xe317af7e]);
    case.0["routes"] = json!({(HIDE):ok,(HIDE_ALL):ok});
    case
}

#[test]
fn search_moderation_increments_group_membership_only_for_individual_approval_and_bypasses_cache() {
    let results = importers(&[importer(11, 90), importer(12, 85), importer(13, 80)], 5);
    let read = json!({"op":"importerState"});
    let approve = [words(&[0x7fe7e815, 1]), group(), user(11)].concat();
    let deny = [words(&[0x7fe7e815, 0]), group(), user(12)].concat();
    let all = [words(&[0xe085f4ea, 1]), group()].concat();
    check(vec![moderation(scenario(
        groups(),
        &[11, 12, 13],
        json!({(IMPORTERS):[results]}),
        json!([{"op":"openImporters","peer":GROUP,"query":"invitee"},read,{"op":"moderate","user":11,"approve":true},read,
        {"op":"members","peer":GROUP,"waitCount":7},{"op":"wait","method":HIDE,"count":1},{"op":"moderate","user":12,"approve":false},read,
        {"op":"moderate","approve":true},read,{"op":"wait","method":HIDE,"count":2},{"op":"wait","method":HIDE_ALL,"count":1},
        {"op":"readImporters","peer":GROUP,"link":"requests","requested":false},{"op":"members","peer":GROUP}]),
        json!([
            state(json!([row(11, 90), row(12, 85), row(13, 80)]), true, 5),
            state(json!([row(12, 85), row(13, 80)]), true, 4),
            7,
            state(json!([row(13, 80)]), true, 3),
            state(json!([]), true, 0),
            null,
            7
        ]),
        json!({(IMPORTERS):[importer_start(5,group(),"invitee",10)],(HIDE):[approve,deny],(HIDE_ALL):[all]}),
    ))]);
}

#[test]
fn requested_invite_approval_preserves_channel_summary_and_bulk_denial_empties_requested_cache() {
    let results = importers(&[importer(11, 90), importer(12, 85)], 2);
    let read = json!({"op":"importerState"});
    let approve = [words(&[0x7fe7e815, 1]), channel(), user(11)].concat();
    let all = [words(&[0xe085f4ea, 0]), channel()].concat();
    check(vec![moderation(scenario(
        json!([channel_peer(false)]),
        &[11, 12],
        json!({(IMPORTERS):[results]}),
        json!([{"op":"seedChannel","peer":CHANNEL,"summary":[20,3,2,1]},
        {"op":"openImporters","peer":CHANNEL,"invite":paid(),"requested":true},read,{"op":"moderate","user":11,"approve":true},read,
        {"op":"members","peer":CHANNEL,"waitCount":21},{"op":"moderate","approve":false},read,
        {"op":"wait","method":HIDE,"count":1},{"op":"wait","method":HIDE_ALL,"count":1},
        {"op":"readImporters","peer":CHANNEL,"link":STUDY,"requested":true,"waitCount":0},
        {"op":"readImporters","peer":CHANNEL,"link":STUDY,"requested":false}]),
        json!([
            state(json!([row(11, 90), row(12, 85)]), true, 2),
            state(json!([row(12, 85)]), true, 1),
            [21, 3, 2, 1],
            state(json!([]), true, 0),
            [[], 0],
            null
        ]),
        json!({(IMPORTERS):[importer_start(3,channel(),STUDY,50)],(HIDE):[approve],(HIDE_ALL):[all]}),
    ))]);
}

#[test]
fn paid_and_legacy_links_round_trip_through_the_postbox_cache_with_distinct_revoked_keys() {
    let mut revoked = paid();
    revoked["revoked"] = json!(true);
    let current = json!({"invitations":[paid(),{"t":1},revoked],"canLoadMore":true,"count":40});
    let legacy = json!({"invitations":[{"l":"https://t.me/+legacy","permanent":true,"revoked":false,"adminId":19,
          "date":130,"requestedCount":"old","pricing":{"period":300,"amount":5}},{"t":1}],"canLoadMore":false,"count":2});
    let restored = json!({"invitations":[{"t":0,"l":"https://t.me/+legacy","permanent":true,"requestApproval":false,"revoked":false,
        "adminId":19,"date":130,"pricing":{"period":300,"starsAmount":{"value":5,"nanos":0}}},{"t":1}],"canLoadMore":false,"count":2});
    let id = 72_057_602_627_862_529_i64;
    check(vec![scenario(
        json!([]),
        &[],
        json!({}),
        json!([{"op":"exportedKey","peer":id,"revoked":false},{"op":"exportedKey","peer":id,"revoked":true},
            {"op":"seedExported","peer":id,"revoked":true,"entry":current},{"op":"seedExported","peer":id,"revoked":false,"entry":legacy},
            {"op":"readExported","peer":id,"revoked":false},{"op":"readExported","peer":id,"revoked":true}]),
        json!([[12, id, 0], [12, id, 1], restored, current]),
        json!({}),
    )]);
}

#[test]
fn importer_keys_separate_named_and_general_requests_with_both_requested_flags() {
    let key = |link: &str, requested| json!({"op":"importerKey","peer":31,"link":link,"requested":requested});
    check(vec![scenario(
        json!([]),
        &[],
        json!({}),
        json!([
            key("requests", false),
            key("requests", true),
            key(STUDY, false),
            key(STUDY, true)
        ]),
        json!([
            [12, 31, 1495704139],
            [12, 31, 690843084],
            [12, 31, 283104515],
            [12, 31, -494489434]
        ]),
        json!({}),
    )]);
}

#[test]
fn importer_decoder_clamps_dates_uses_date_values_for_folder_flags_and_retains_order() {
    let edge = json!({"peerIds":[22,11,33,22],"dates":[11,2147483648_i64,22,-2147483649_i64,33,0],
        "joinedViaFolderLink":[22,0,33,1,11,0],"abouts":[{"k":11,"v":"Greek"},{"k":22,"v":"First"},{"k":22,"v":"Revised"}],"count":50});
    let legacy = json!({"peerIds":[3,2],"dates":[2,10,3,20],"joinedViaFolderLink":[],"count":8});
    let repeated = json!([22, i32::MIN, "Revised", true]);
    check(vec![scenario(
        json!([]),
        &[],
        json!({}),
        json!([{"op":"decodeImporters","entry":edge},{"op":"decodeImporters","entry":legacy}]),
        json!([
            [
                [
                    repeated,
                    [11, i32::MAX, "Greek", true],
                    [33, 0, null, false],
                    repeated
                ],
                50
            ],
            [[[3, 20, null, null], [2, 10, null, null]], 8]
        ]),
        json!({}),
    )]);
}

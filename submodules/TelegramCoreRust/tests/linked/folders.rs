use crate::common::batch;
use serde_json::{json, Value};

const UPDATE: &str = "messages.updateDialogFilter";
const ORDER: &str = "messages.updateDialogFiltersOrder";
const GET: &str = "messages.getDialogFilters";
const TAGS: &str = "messages.toggleDialogFilterTags";
const SUGGESTED: &str = "messages.getSuggestedDialogFilters";
const EXPORT: &str = "chatlists.exportChatlistInvite";
const EXPORTED: &str = "chatlists.getExportedInvites";
const EDIT: &str = "chatlists.editExportedInvite";
const DELETE: &str = "chatlists.deleteExportedInvite";
const POLL: &str = "chatlists.getChatlistUpdates";
const HIDE: &str = "chatlists.hideChatlistUpdates";
const TRUE: u32 = 0x997275b5;
const FALSE: u32 = 0xbc799737;
const DIALOG: u32 = 0xaa472651;
const SHARED: u32 = 0x96537bd7;
const INPUT_CHATLIST: u32 = 0xf3e0da33;
const DEFAULT: u32 = 0x363293ae;

type Case = (&'static str, Value, Value);

fn check(cases: Vec<Case>) {
    super::require_linked_backend();
    let inputs: Vec<_> = cases.iter().map(|(_, input, _)| input.clone()).collect();
    for ((name, _, expected), observed) in cases.into_iter().zip(batch("linked-folders", &inputs)) {
        assert_eq!(observed, expected, "{name}");
    }
}

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|word| word.to_le_bytes()).collect()
}

fn wire_text(text: &str) -> Vec<u8> {
    assert!(text.len() < 254);
    let mut bytes = vec![u8::try_from(text.len()).unwrap()];
    bytes.extend_from_slice(text.as_bytes());
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}

fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    let mut bytes = words(&[0x1cb5c415, u32::try_from(items.len()).unwrap()]);
    bytes.extend(items.iter().flatten().copied());
    bytes
}

fn wire_title(text: &str, bold: Option<u32>) -> Vec<u8> {
    let entities: Vec<_> = bold
        .into_iter()
        .map(|end| words(&[0xbd610bc9, 0, end]))
        .collect();
    [words(&[0x751f3146]), wire_text(text), vector(&entities)].concat()
}

fn peer(tag: u32, id: i64) -> Vec<u8> {
    let mut bytes = words(&[tag]);
    bytes.extend(id.to_le_bytes());
    bytes
}

fn input_user(id: i64) -> Vec<u8> {
    let mut bytes = peer(0xdde8a54c, id);
    bytes.extend((id + 1000).to_le_bytes());
    bytes
}

fn invite(title: &str, slug: &str, peers: &[Vec<u8>], revoked: bool) -> Vec<u8> {
    [
        words(&[0x0c5181ac, revoked as u32]),
        wire_text(title),
        wire_text(&format!("https://t.me/addlist/{slug}")),
        vector(peers),
    ]
    .concat()
}

fn simple_dialog(id: u32, title: &str) -> Vec<u8> {
    [
        words(&[DIALOG, 0x08000000, id]),
        wire_title(title, None),
        words(&[0]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn account(users: &[i64], replies: Value, methods: &[&str], actions: Vec<Value>) -> Value {
    json!({"kind": "account", "users": users, "replies": replies, "methods": methods, "actions": actions})
}

fn op(name: &str) -> Value {
    json!({"op": name})
}

fn with_id(name: &str, id: u32) -> Value {
    json!({"op": name, "id": id})
}

fn replace(filters: Value) -> Value {
    json!({"op": "replaceFilters", "filters": filters})
}

fn all_chats() -> Value {
    json!({"t": 0})
}

fn title(text: &str, bold: Option<u32>, animations: bool) -> Value {
    let entities: Vec<_> = bold
        .into_iter()
        .map(|end| json!({"start": 0, "end": end, "_rawValue": 6}))
        .collect();
    json!({"text": text, "entities": entities, "enableAnimations": animations})
}

fn overlay(mut base: Value, fields: Value) -> Value {
    base.as_object_mut()
        .unwrap()
        .extend(fields.as_object().unwrap().clone());
    base
}

fn filter(id: u32, name: Value) -> Value {
    json!({"t": 1, "id": id, "titleWithEntities": name,
           "isShared": false, "hasSharedLinks": false, "categories": 0,
           "excludeMuted": 0, "excludeRead": 0, "excludeArchived": 0,
           "includePeers": [], "pinnedPeers": [], "excludePeers": []})
}

fn state(filters: Value, remote: Option<&Value>, tags: bool, remote_tags: Option<bool>) -> Value {
    let mut stored = json!({"filters": filters, "updates": [], "displayTags": tags});
    if let Some(remote) = remote {
        stored["remoteFilters"] = remote.clone();
    }
    if let Some(remote_tags) = remote_tags {
        stored["remoteDisplayTags"] = json!(remote_tags);
    }
    stored
}

fn link(title: &str, slug: &str, peers: &[i64], revoked: bool) -> Value {
    json!({"title": title, "link": format!("https://t.me/addlist/{slug}"), "slug": slug, "peers": peers, "revoked": revoked})
}

#[test]
fn regular_shared_default_and_deleted_filters_have_distinct_remote_shapes() {
    let regular = overlay(
        filter(24, title("Work", Some(4), false)),
        json!({
            "emoticon": "📗", "categories": 21, "excludeMuted": 1, "excludeRead": 1, "excludeArchived": 1,
            "includePeers": [112, 111, 999], "pinnedPeers": [111], "excludePeers": [113, 999], "color": 4
        }),
    );
    let shared = overlay(
        filter(25, title("Shared", None, true)),
        json!({
            "isShared": true, "hasSharedLinks": true, "categories": 16, "excludePeers": [112], "color": 5
        }),
    );
    let input = account(
        &[111, 112, 113],
        json!({(UPDATE): [words(&[TRUE]), words(&[FALSE]), words(&[TRUE]), "INVALID"], (ORDER): [words(&[FALSE]), "INVALID"]}),
        &[UPDATE, ORDER, GET],
        vec![
            json!({"op": "remoteUpdate", "id": 24, "filter": regular}),
            json!({"op": "remoteUpdate", "id": 25, "filter": shared}),
            json!({"op": "remoteUpdate", "id": 0, "filter": all_chats()}),
            json!({"op": "remoteUpdate", "id": 24, "filter": null}),
            json!({"op": "remoteOrder", "ids": [25, 0, 24]}),
            json!({"op": "remoteOrder", "ids": []}),
            op("filters"),
            op("state"),
        ],
    );
    let regular_payload = [
        words(&[0x1ad4a04a, 1, 24, DIALOG, 0x1a003815, 24]),
        wire_title("Work", Some(4)),
        wire_text("📗"),
        words(&[4]),
        vector(&[input_user(111)]),
        vector(&[input_user(112)]),
        vector(&[input_user(113)]),
    ]
    .concat();
    let shared_payload = [
        words(&[0x1ad4a04a, 1, 25, SHARED, 0x08000000, 25]),
        wire_title("Shared", None),
        words(&[5]),
        vector(&[]),
        vector(&[]),
    ]
    .concat();
    let order = [
        [
            words(&[0xc563c1e4]),
            vector(&[words(&[25]), words(&[0]), words(&[24])]),
        ]
        .concat(),
        [words(&[0xc563c1e4]), vector(&[])].concat(),
    ];
    check(vec![(
        "remote filter RPCs exclude unresolved peers and leave local preferences intact",
        input,
        json!({"trace": [true, true, true, false, true, false, [], state(json!([]), None, false, None)], "requests": {
            (UPDATE): [regular_payload, shared_payload, words(&[0x1ad4a04a, 0, 0]), words(&[0x1ad4a04a, 0, 24])],
            (ORDER): order,
            (GET): []
        }}),
    )]);
}

#[test]
fn exports_persist_remote_titles_and_keep_secret_peers_local_to_the_wire() {
    let secret = (3_i64 << 32) + 52;
    let local = overlay(
        filter(17, title("Local", None, true)),
        json!({
            "includePeers": [secret, 51], "pinnedPeers": [secret], "excludePeers": [secret]
        }),
    );
    let retained = overlay(
        local.clone(),
        json!({"titleWithEntities": title("Server", Some(6), false), "isShared": true, "hasSharedLinks": true}),
    );
    let new = overlay(
        filter(18, title("New", None, true)),
        json!({"isShared": true}),
    );
    let before = json!([all_chats(), local]);
    let saved = json!([all_chats(), retained]);
    let final_filters = json!([all_chats(), retained, new]);
    let export_existing = [
        words(&[0x10e6e3a6, SHARED, 0x14000000, 17]),
        wire_title("Server", Some(6)),
        vector(&[]),
        vector(&[input_user(51), words(&[0x7f3b18ea])]),
        invite("Published", "key-17", &[peer(0x59511722, 51)], true),
    ]
    .concat();
    let export_new = [
        words(&[0x10e6e3a6, SHARED, 0, 18]),
        wire_title("New", None),
        vector(&[]),
        vector(&[]),
        invite("", "key-18", &[], false),
    ]
    .concat();
    let requests = [
        [
            words(&[0x8472478e, INPUT_CHATLIST, 17]),
            wire_text("Requested"),
            vector(&[input_user(51)]),
        ]
        .concat(),
        [
            words(&[0x8472478e, INPUT_CHATLIST, 18]),
            wire_text(""),
            vector(&[]),
        ]
        .concat(),
    ];
    check(vec![(
        "server filters update both preference copies and append new exports",
        account(
            &[51],
            json!({(EXPORT): [export_existing, export_new]}),
            &[EXPORT, UPDATE],
            vec![
                replace(before.clone()),
                op("state"),
                json!({"op": "export", "id": 17, "title": "Requested", "peers": [999, 51, secret]}),
                op("state"),
                json!({"op": "export", "id": 18, "title": "", "peers": []}),
                op("filters"),
                op("state"),
            ],
        ),
        json!({"trace": [
            before, state(before.clone(), None, false, None),
            {"value": link("Published", "key-17", &[51], true)}, state(saved.clone(), Some(&saved), false, None),
            {"value": link("", "key-18", &[], false)}, final_filters, state(final_filters.clone(), Some(&final_filters), false, None)
        ], "requests": {
            (EXPORT): requests,
            (UPDATE): []
        }}),
    )]);
}

#[test]
fn listing_imports_groups_and_link_edits_distinguish_omitted_and_empty_fields() {
    let group = (1_i64 << 32) + 62;
    let main = link("Main", "main", &[61, group], false);
    let retired = link("", "retired", &[], true);
    let main_wire = invite(
        "Main",
        "main",
        &[peer(0x59511722, 61), peer(0x36c6019a, 62)],
        false,
    );
    let retired_wire = invite("", "retired", &[], true);
    let chat = [
        words(&[0x41cbf256, 0, 62, 0]),
        wire_text("Members"),
        words(&[0x37c1011c, 12, 100, 1]),
    ]
    .concat();
    let listed = [
        words(&[0x10ab6dc7]),
        vector(&[main_wire.clone(), retired_wire.clone()]),
        vector(&[chat]),
        vector(&[]),
    ]
    .concat();
    let actions = vec![
        with_id("exported", 19),
        json!({"op": "peerTitle", "peer": group}),
        with_id("exported", 19),
        json!({"op": "editLink", "id": 19, "link": main, "title": "", "peers": [999, group, 61], "revoke": true}),
        json!({"op": "editLink", "id": 19, "link": retired, "title": null, "peers": null, "revoke": false}),
        json!({"op": "editLink", "id": 19, "link": main, "title": null, "peers": [], "revoke": false}),
        json!({"op": "deleteLink", "id": 19, "link": retired}),
        json!({"op": "deleteLink", "id": 19, "link": main}),
        op("state"),
    ];
    let edit = [
        [
            words(&[0x653db63d, 7, INPUT_CHATLIST, 19]),
            wire_text("main"),
            wire_text(""),
            vector(&[peer(0x35a95cb9, 62), input_user(61)]),
        ]
        .concat(),
        [
            words(&[0x653db63d, 0, INPUT_CHATLIST, 19]),
            wire_text("retired"),
        ]
        .concat(),
        [
            words(&[0x653db63d, 4, INPUT_CHATLIST, 19]),
            wire_text("main"),
            vector(&[]),
        ]
        .concat(),
    ];
    let deletes = ["retired", "main"]
        .map(|slug| [words(&[0x719c5c5e, INPUT_CHATLIST, 19]), wire_text(slug)].concat());
    check(vec![(
        "list resolves groups in Postbox and optional wire fields preserve caller intent",
        account(
            &[61],
            json!({(EXPORTED): [listed, "BAD_LIST"], (EDIT): [retired_wire, main_wire, "BAD_SLUG"], (DELETE): [words(&[FALSE]), "BAD_SLUG"]}),
            &[EXPORTED, EDIT, DELETE],
            actions,
        ),
        json!({"trace": [[main, retired], "Members", null, {"value": retired}, {"value": main}, {"error": "generic"}, true, false, state(json!([]), None, false, None)],
            "requests": {
                (EXPORTED): vec![words(&[0xce03da83, INPUT_CHATLIST, 19]); 2], (EDIT): edit,
                (DELETE): deletes
            }
        }),
    )]);
}

#[test]
fn synchronization_tracks_acknowledged_edits_and_retries_only_the_failed_change() {
    let original = overlay(filter(26, title("Server", None, true)), json!({"color": 0}));
    let deleted = overlay(filter(27, title("Delete", None, true)), json!({"color": 0}));
    let changed = overlay(filter(26, title("Edited", None, true)), json!({"color": 0}));
    let added = overlay(filter(28, title("Added", None, true)), json!({"color": 0}));
    let server_filters = json!([all_chats(), original, deleted]);
    let local = json!([all_chats(), changed, added]);
    let partially_synced = json!([all_chats(), original, added]);
    let server = [
        words(&[0x2ad93719, 0]),
        vector(&[
            words(&[DEFAULT]),
            simple_dialog(26, "Server"),
            simple_dialog(27, "Delete"),
        ]),
    ]
    .concat();
    let retry_server = [
        words(&[0x2ad93719, 1]),
        vector(&[
            words(&[DEFAULT]),
            simple_dialog(26, "Server"),
            simple_dialog(28, "Added"),
        ]),
    ]
    .concat();
    let update = [words(&[0x1ad4a04a, 1, 26]), simple_dialog(26, "Edited")].concat();
    let writes = [
        words(&[0x1ad4a04a, 0, 27]),
        update.clone(),
        [words(&[0x1ad4a04a, 1, 28]), simple_dialog(28, "Added")].concat(),
        update,
    ];
    let order = [
        words(&[0xc563c1e4]),
        vector(&[words(&[0]), words(&[26]), words(&[28])]),
    ]
    .concat();
    let pull = json!({"op": "requestSync", "pull": true});
    let sync = json!({"op": "sync", "index": 0});
    check(vec![(
        "pull, failed edit, and retry maintain separate local and acknowledged copies",
        account(
            &[],
            json!({
                (GET): [server, server, retry_server], (UPDATE): [words(&[TRUE]), "INVALID", words(&[TRUE]), words(&[TRUE])],
                (ORDER): [words(&[TRUE])], (TAGS): [words(&[TRUE])]
            }),
            &[GET, UPDATE, ORDER, TAGS],
            vec![
                op("synced"),
                op("info"),
                pull.clone(),
                op("synced"),
                op("operations"),
                sync.clone(),
                op("info"),
                op("state"),
                replace(local.clone()),
                json!({"op": "displayTags", "enabled": true}),
                pull,
                op("operations"),
                json!({"op": "visibleFilters", "hidden": [26]}),
                sync.clone(),
                op("state"),
                sync,
                op("state"),
            ],
        ),
        json!({"trace": [
            true, {"filters": [], "synchronized": false}, true, false, [true], true,
            {"filters": server_filters, "synchronized": true}, state(server_filters.clone(), Some(&server_filters), false, Some(false)),
            local, true, true, [false], [all_chats(), added], true,
            state(local.clone(), Some(&partially_synced), true, Some(true)), true, state(local.clone(), Some(&local), true, Some(true))
        ], "requests": {(GET): vec![words(&[0xefd48c89]); 3], (UPDATE): writes, (ORDER): [order], (TAGS): [words(&[0xfd2dda49, TRUE])]}}),
    )]);
}

#[test]
fn updated_filters_restore_the_latest_title_only_after_both_hide_owners_dispose() {
    let original = filter(31, title("Original", None, true));
    let renamed = filter(31, title("Latest title", Some(6), false));
    let retained = filter(32, title("Retained", None, true));
    let before = json!([all_chats(), original, retained]);
    let after = json!([all_chats(), renamed, retained]);
    let hidden = json!([all_chats(), retained]);
    let before_state = state(before.clone(), Some(&before), true, Some(false));
    let after_state = state(after.clone(), Some(&before), true, Some(false));
    let silent = json!({"visible": [], "syncLog": []});

    let cases = [
        ("dispose the first owner first", ["first", "second"]),
        ("dispose the second owner first", ["second", "first"]),
    ]
    .into_iter()
    .map(|(name, [first_disposal, last_disposal])| {
        (
            name,
            account(
                &[],
                json!({}),
                &[GET, UPDATE, ORDER, TAGS],
                vec![
                    json!({"op": "seedState", "state": before_state}),
                    json!({"op": "requestSync", "pull": true}),
                    op("watchFilterVisibility"),
                    op("filterVisibilityEvents"),
                    json!({"op": "hideFilter", "owner": "first", "id": 31}),
                    op("filterVisibilityEvents"),
                    op("state"),
                    op("operations"),
                    json!({"op": "hideFilter", "owner": "second", "id": 31}),
                    op("filterVisibilityEvents"),
                    op("filters"),
                    op("state"),
                    op("operations"),
                    replace(after.clone()),
                    op("filterVisibilityEvents"),
                    op("state"),
                    json!({"op": "disposeFilterHide", "owner": first_disposal}),
                    op("filterVisibilityEvents"),
                    op("info"),
                    op("state"),
                    op("operations"),
                    json!({"op": "disposeFilterHide", "owner": last_disposal}),
                    op("filterVisibilityEvents"),
                    op("state"),
                    op("operations"),
                ],
            ),
            json!({"trace": [
                true, true, null, {"visible": [before], "syncLog": [[true]]},
                null, {"visible": [hidden], "syncLog": []}, before_state, [true],
                null, silent, before, before_state, [true],
                after, {"visible": [], "syncLog": [[false]]}, after_state,
                null, silent, {"filters": after, "synchronized": true}, after_state, [false],
                null, {"visible": [after], "syncLog": []}, after_state, [false]
            ], "requests": {(GET): [], (UPDATE): [], (ORDER): [], (TAGS): []}}),
        )
    })
    .collect();
    check(cases);
}

fn featured_filter(name: Value, description: &str, categories: u32, read: u32) -> Value {
    json!({"titleWithEntities": name, "description": description, "categories": categories,
           "excludeMuted": 0, "excludeRead": read, "excludeArchived": 0, "includePeers": [], "pinnedPeers": [], "excludePeers": []})
}

#[test]
fn featured_refresh_preserves_seen_state_and_only_the_legacy_fetch_clears_on_error() {
    let normal = [
        words(&[0x77744d4a, DIALOG, 0x10001009, 22]),
        wire_title("Review", Some(6)),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        wire_text("Unread contacts and channels"),
    ]
    .concat();
    let shared = [
        words(&[0x77744d4a, SHARED, 0x04000000, 23]),
        wire_title("Shared", None),
        vector(&[]),
        vector(&[]),
        wire_text("Shared suggestion"),
    ]
    .concat();
    let ignored = [words(&[0x77744d4a, DEFAULT]), wire_text("System")].concat();
    let filters = [
        featured_filter(
            title("Review", Some(6), false),
            "Unread contacts and channels",
            9,
            1,
        ),
        featured_filter(title("Shared", None, true), "Shared suggestion", 0, 0),
    ];
    let seen = json!({"isSeen": 1, "filters": filters});
    check(vec![(
        "server suggestions persist with typed titles and independent seen state",
        account(
            &[],
            json!({(SUGGESTED): [vector(&[ignored, normal, shared]), "INVALID", "INVALID"]}),
            &[SUGGESTED],
            vec![
                op("markFeatured"),
                op("unmarkFeatured"),
                op("featured"),
                op("fetchFeatured"),
                op("featured"),
                op("markFeatured"),
                op("featured"),
                op("refreshFeatured"),
                op("featured"),
                op("fetchFeatured"),
                op("featured"),
                op("unmarkFeatured"),
                op("featured"),
            ],
        ),
        json!({"trace": [
            true, true, null, true, {"isSeen": 0, "filters": filters}, true, seen, ["refused"], seen,
            true, {"isSeen": 1, "filters": []}, true, {"isSeen": 0, "filters": []}
        ], "requests": {(SUGGESTED): vec![words(&[0xa29cd42c]); 3]}}),
    )]);
}

#[test]
fn polling_stores_raw_membership_and_hiding_clears_only_the_targeted_folder() {
    let channel = (2_i64 << 32) + 83;
    let shared = overlay(
        filter(71, title("Shared", None, true)),
        json!({"isShared": true, "includePeers": [81]}),
    );
    let local = json!([shared, filter(72, title("Private", None, true))]);
    let channel_payload = [
        words(&[0x7ad15240, 0x00022024, 0, 83, 0, 2083, 0]),
        wire_text("News"),
        words(&[0x37c1011c, 100, 47]),
    ]
    .concat();
    let missing = [
        peer(0x59511722, 81),
        peer(0xa2a5371e, 83),
        peer(0x59511722, 82),
        peer(0x59511722, 999),
    ];
    let update = [
        words(&[0x93bd878d]),
        vector(&missing),
        vector(&[channel_payload]),
        vector(&[]),
    ]
    .concat();
    let shared_update =
        json!({"id": 71, "peers": [81, channel, 82, 999], "counts": [[channel, 47]]});
    let private_update = json!({"id": 72, "peers": [], "counts": []});
    let counts = json!({(channel.to_string()): 47});
    check(vec![(
        "stored update candidates differ from locally available additions",
        account(
            &[81, 82],
            json!({(POLL): [update, "UNAVAILABLE"], (HIDE): ["BAD", words(&[TRUE])]}),
            &[POLL, HIDE],
            vec![
                replace(local.clone()),
                with_id("subscribed", 71),
                with_id("poll", 71),
                op("updates"),
                with_id("subscribed", 71),
                with_id("poll", 72),
                with_id("subscribed", 72),
                op("updates"),
                with_id("hide", 71),
                with_id("subscribed", 71),
                op("updates"),
                with_id("hide", 72),
                op("updates"),
                op("state"),
            ],
        ),
        json!({"trace": [
            local, null, true, [shared_update], {"available": 2, "contents": {
                "id": 71, "title": title("Shared", None, true), "peers": [channel, 82], "members": [], "counts": counts
            }}, true, null, [shared_update, private_update], true, null, [private_update], true, [], state(local.clone(), None, false, None)
        ], "requests": {
            (POLL): [words(&[0x89419521, INPUT_CHATLIST, 71]), words(&[0x89419521, INPUT_CHATLIST, 72])],
            (HIDE): [words(&[0x66e486fb, INPUT_CHATLIST, 71]), words(&[0x66e486fb, INPUT_CHATLIST, 72])]
        }}),
    )]);
}

fn codec(model: &str, value: Value) -> Value {
    json!({"kind": "codec", "model": model, "value": value})
}

#[test]
fn typed_titles_migrate_legacy_text_and_keep_required_peer_lists() {
    let rich = overlay(
        filter(17, title("News 🗞", Some(4), false)),
        json!({
            "emoticon": "📚", "isShared": true, "hasSharedLinks": true, "categories": 12,
            "excludeMuted": 1, "excludeArchived": 1, "color": 4,
            "includePeers": [(2_i64 << 32) + 73, (1_i64 << 32) + 73], "pinnedPeers": [(1_i64 << 32) + 73], "excludePeers": [19]
        }),
    );
    let old = json!({"id": 9, "title": "Old", "categories": 16, "excludeMuted": 0, "excludeRead": -1, "excludeArchived": 0,
                     "includePeers": [42, 43], "pinnedPeers": [43], "excludePeers": [44]});
    let migrated = overlay(
        filter(9, title("Old", None, true)),
        json!({"categories": 16, "excludeRead": 1, "includePeers": [42, 43], "pinnedPeers": [43], "excludePeers": [44]}),
    );
    check(vec![
        (
            "typed title wins over legacy text",
            codec(
                "filter",
                overlay(rich.clone(), json!({"title": "Obsolete"})),
            ),
            rich,
        ),
        (
            "legacy filters fill defaults and normalize integer booleans",
            codec("filter", old.clone()),
            migrated,
        ),
        (
            "null exclusion list is rejected",
            codec("filter", overlay(old, json!({"excludePeers": null}))),
            json!({"error": "valueNotFound", "key": "excludePeers"}),
        ),
        (
            "default filter ignores custom fields",
            codec("filter", json!({"t": 0, "title": "ignore"})),
            all_chats(),
        ),
        (
            "missing animations flag defaults true",
            codec("title", json!({"text": "Local", "entities": []})),
            title("Local", None, true),
        ),
        (
            "null animations flag defaults true",
            codec(
                "title",
                json!({"text": "Local", "entities": [], "enableAnimations": null}),
            ),
            title("Local", None, true),
        ),
        (
            "numeric animations flag is rejected",
            codec(
                "title",
                json!({"text": "Local", "entities": [], "enableAnimations": 1}),
            ),
            json!({"error": "typeMismatch", "key": "enableAnimations"}),
        ),
        (
            "entities are required",
            codec("title", json!({"text": "Local"})),
            json!({"error": "keyNotFound", "key": "entities"}),
        ),
        (
            "text is required",
            codec("title", json!({"entities": []})),
            json!({"error": "keyNotFound", "key": "text"}),
        ),
    ]);
}

#[test]
fn featured_codec_migrates_legacy_titles_and_normalizes_seen_flags() {
    let legacy = json!({"title": "Old", "description": "Unread", "categories": 3, "excludeMuted": 0,
                        "excludeRead": 1, "excludeArchived": 1, "includePeers": [8], "pinnedPeers": [8],
                        "excludePeers": [9], "isShared": true, "hasSharedLinks": true, "color": 4});
    let migrated = overlay(
        featured_filter(title("Old", None, true), "Unread", 3, 1),
        json!({
            "excludeArchived": 1, "includePeers": [8], "pinnedPeers": [8], "excludePeers": [9]
        }),
    );
    check(vec![
        (
            "legacy suggestion cleans unsupported metadata",
            codec("featured", json!({"isSeen": 2, "filters": [legacy]})),
            json!({"isSeen": 1, "filters": [migrated]}),
        ),
        (
            "featured round trip keeps entity ranges and disabled animation",
            codec(
                "featured",
                json!({"isSeen": 0, "filters": [overlay(migrated.clone(), json!({"titleWithEntities": title("News 🗞", Some(4), false), "title": "Obsolete"}))]}),
            ),
            json!({"isSeen": 0, "filters": [overlay(migrated, json!({"titleWithEntities": title("News 🗞", Some(4), false)}))]}),
        ),
    ]);
}

#[test]
fn postbox_filter_edits_prune_obsolete_updates_without_changing_remote_filters() {
    let channel = (2_i64 << 32) + 73;
    let group = (1_i64 << 32) + 73;
    let local = json!([
        all_chats(),
        overlay(
            filter(17, title("News 🗞", Some(4), false)),
            json!({"isShared": true})
        )
    ]);
    let current = json!({"folderId": 17, "timestamp": 500, "peerIds": [{"iv": channel}, {"iv": group}], "memberCounts": [
        {"id": {"iv": group}, "count": 22}, {"id": {"iv": channel}, "count": 0}
    ]});
    let obsolete =
        json!({"folderId": 18, "timestamp": 501, "peerIds": [{"iv": group}], "memberCounts": []});
    let seed = overlay(
        state(local.clone(), Some(&local), true, Some(false)),
        json!({"updates": [obsolete, current]}),
    );
    let kept = overlay(seed.clone(), json!({"updates": [current]}));
    let only_all = json!([all_chats()]);
    check(vec![
        (
            "missing state settings get legacy defaults",
            codec("state", json!({"filters": []})),
            state(json!([]), None, false, None),
        ),
        (
            "normalization follows local filter membership and keeps zero member counts",
            account(
                &[],
                json!({}),
                &[UPDATE, GET],
                vec![
                    json!({"op": "seedState", "state": seed}),
                    op("state"),
                    replace(local.clone()),
                    op("state"),
                    op("operations"),
                    replace(only_all.clone()),
                    op("state"),
                    op("operations"),
                ],
            ),
            json!({"trace": [true, seed, local, kept, [], only_all, state(only_all.clone(), Some(&local), true, Some(false)), [false]],
                   "requests": {(UPDATE): [], (GET): []}}),
        ),
    ]);
}

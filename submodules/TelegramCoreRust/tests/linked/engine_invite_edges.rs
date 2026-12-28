use serde_json::{json, Value};

const LIST: &str = "messages.getExportedChatInvites";
const IMPORTERS: &str = "messages.getChatInviteImporters";
const EXPORT: &str = "messages.exportChatInvite";
const EDIT: &str = "messages.editExportedChatInvite";
const HIDE: &str = "messages.hideChatJoinRequest";
const HIDE_ALL: &str = "messages.hideAllChatJoinRequests";

fn words(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|v| v.to_le_bytes()).collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Vec<u8> {
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}

fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}

fn invite(link: &str, flags: u32) -> Vec<u8> {
    [
        words(&[0xa22cbd96, flags]),
        text(link),
        long(1000),
        words(&[80]),
    ]
    .concat()
}

fn page(links: &[&str], total: u32) -> Vec<u8> {
    let items: Vec<_> = links.iter().map(|link| invite(link, 0)).collect();
    [words(&[0xbdc62dcc, total]), vector(&items), vector(&[])].concat()
}

fn joined(rows: &[(i64, u32)], total: u32) -> Vec<u8> {
    let items: Vec<_> = rows
        .iter()
        .map(|(user, date)| [words(&[0x8c5adfd9, 0]), long(*user), words(&[*date])].concat())
        .collect();
    [words(&[0x81b6b00a, total]), vector(&items), vector(&[])].concat()
}

fn group() -> Vec<u8> {
    words(&[0x35a95cb9, 81, 0])
}

fn channel() -> Vec<u8> {
    words(&[0x27bcbbfc, 82, 0, 2082, 0])
}

fn input_user(id: i64) -> Vec<u8> {
    [words(&[0xf21158c6]), long(id), long(id + 1000)].concat()
}

fn list_request() -> Vec<u8> {
    [
        words(&[0xa2b5a3f6, 0]),
        group(),
        input_user(1000),
        words(&[50]),
    ]
    .concat()
}

fn importers_request(flags: u32, link: &str, date: u32, user: Vec<u8>, limit: u32) -> Vec<u8> {
    let link = if link.is_empty() { vec![] } else { text(link) };
    [
        words(&[0xdf04dd4e, flags]),
        group(),
        link,
        words(&[date]),
        user,
        words(&[limit]),
    ]
    .concat()
}

fn reply(bytes: Vec<u8>) -> Value {
    json!({"bytes": bytes})
}

fn gated(bytes: Vec<u8>) -> Value {
    json!({"bytes": bytes, "gated": true})
}

fn failure() -> Value {
    json!({"error": "CHAT_ADMIN_REQUIRED"})
}

fn run(replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    let methods = [LIST, IMPORTERS, EXPORT, EDIT, HIDE, HIDE_ALL];
    let input = json!({"replies": replies, "actions": actions, "methods": methods});
    crate::common::batch("linked-engine_invite_edges", &[input])[0].clone()
}

#[test]
fn a_failed_first_page_of_links_leaves_an_empty_loaded_list() {
    let result = run(
        json!({(LIST): [failure()]}),
        json!([
            ["emptyState"],
            ["peers", [[0, 1000], [1, 81]]],
            ["exported", [1, 81], null, false],
            ["exportedLoaded"]
        ]),
    );
    assert_eq!(
        result["trace"],
        json!([[[], 0, false, false, false], [[], 0, true, false, false]])
    );
    assert_eq!(result["requests"][LIST], json!([list_request()]));
}

#[test]
fn another_admins_first_page_is_cached_as_the_own_list_but_local_edits_are_not() {
    let result = run(
        json!({(LIST): [reply(page(&["theirs"], 1)), gated(page(&[], 0))]}),
        json!([
            ["peers", [[0, 1000], [0, 7], [1, 81]]],
            ["exported", [1, 81], [0, 7], false],
            ["exportedLoaded"],
            ["add", "local"],
            ["exportedNow"],
            ["exported", [1, 81], null, false],
            ["sent", LIST, 2],
            ["exportedNow"],
            ["open"]
        ]),
    );
    assert_eq!(
        result["trace"],
        json!([
            [["theirs"], 1, true, false, true],
            [["local", "theirs"], 1, true, false, true],
            [["theirs"], 1, true, true, false]
        ])
    );
}

#[test]
fn a_reload_during_a_pending_page_requests_the_first_page_again() {
    let result = run(
        json!({(LIST): [gated(page(&["old"], 1)), reply(page(&["new"], 1))]}),
        json!([
            ["peers", [[0, 1000], [1, 81]]],
            ["exported", [1, 81], null, false],
            ["sent", LIST, 1],
            ["reloadExported"],
            ["open"],
            ["sent", LIST, 2],
            ["exportedLoaded"]
        ]),
    );
    assert_eq!(result["trace"], json!([[["new"], 1, true, false, true]]));
    assert_eq!(
        result["requests"][LIST],
        json!([list_request(), list_request()])
    );
}

#[test]
fn cached_joiners_are_shown_first_then_replaced_and_reloaded() {
    let result = run(
        json!({(IMPORTERS): [
            gated(joined(&[(13, 50)], 5)),
            reply(joined(&[(14, 60)], 1)),
            failure()
        ]}),
        json!([
            [
                "peers",
                [[0, 1000], [0, 11], [0, 12], [0, 13], [0, 14], [1, 81]]
            ],
            [
                "seedImporters",
                [1, 81],
                "lnk",
                false,
                [[11, 40, "hi", true], [12, 30, null, false]],
                2
            ],
            ["importers", [1, 81], "lnk", 2, false],
            ["importersCached"],
            ["open"],
            ["sent", IMPORTERS, 1],
            ["importersLoaded"],
            ["reloadImporters"],
            ["importersLoaded"],
            ["moreImporters"],
            ["importersLoaded"]
        ]),
    );
    assert_eq!(
        result["trace"],
        json!([
            [
                [[11, 40, "hi", null, true], [12, 30, null, null, true]],
                2,
                true,
                true,
                false,
                2
            ],
            [[[13, 50, null, null, false]], 5, true, false, true, 5],
            [[[14, 60, null, null, false]], 1, true, false, true, 1],
            [[[14, 60, null, null, false]], 1, true, false, false, 1]
        ])
    );
    let start = importers_request(2, "lnk", 0, words(&[0xb98886cf]), 10);
    assert_eq!(
        result["requests"][IMPORTERS],
        json!([
            start,
            start,
            importers_request(2, "lnk", 60, input_user(14), 50)
        ])
    );
}

#[test]
fn a_cache_with_a_stale_count_or_an_unknown_joiner_is_ignored() {
    let result = run(
        json!({(IMPORTERS): [failure(), failure()]}),
        json!([
            ["peers", [[0, 1000], [0, 11], [1, 81]]],
            [
                "seedImporters",
                [1, 81],
                "lnk",
                false,
                [[11, 40, null, false]],
                1
            ],
            ["importers", [1, 81], "lnk", 3, false],
            ["importersCached"],
            [
                "seedImporters",
                [1, 81],
                "requests",
                false,
                [[99, 40, null, false]],
                1
            ],
            ["importers", [1, 81], null, null],
            ["importersCached"]
        ]),
    );
    assert_eq!(
        result["trace"],
        json!([
            [[], 0, true, false, false, 0],
            [[], 0, true, false, false, 0]
        ])
    );
    assert_eq!(
        result["requests"][IMPORTERS],
        json!([
            importers_request(2, "lnk", 0, words(&[0xb98886cf]), 10),
            importers_request(1, "", 0, words(&[0xb98886cf]), 10)
        ])
    );
}

#[test]
fn moderating_requests_without_stored_peers_sends_nothing() {
    let result = run(
        json!({(IMPORTERS): [failure()]}),
        json!([
            ["peers", [[0, 1000], [1, 81]]],
            ["importers", [1, 90], null, null],
            ["importersLoaded"],
            ["moderate", [0, 11], true],
            ["moderateAll", true],
            ["importers", [1, 81], null, null],
            ["importersLoaded"],
            ["moderate", [0, 55], false],
            ["cachedLink", [1, 81]]
        ]),
    );
    assert_eq!(
        result["trace"],
        json!([
            [[], 0, true, false, false, 0],
            [[], 0, true, false, false, 0],
            [[], 0, true, false, false, 0],
            [[], 0, true, false, false, 0],
            [[], 0, true, false, false, 0],
            null
        ])
    );
    assert_eq!(result["requests"][HIDE], json!([]));
    assert_eq!(result["requests"][HIDE_ALL], json!([]));
}

#[test]
fn revoking_covers_uncached_channels_users_and_unknown_peers() {
    let replaced = [
        words(&[0x222600ef]),
        invite("old", 0x21),
        invite("new", 0x20),
        vector(&[]),
    ]
    .concat();
    let result = run(
        json!({
            (EXPORT): [reply(invite("fresh", 0x20)), reply(invite("newer", 0x20))],
            (EDIT): [reply(replaced)]
        }),
        json!([
            ["peers", [[0, 1000], [0, 7], [2, 82]]],
            ["persistent", [2, 82]],
            ["cachedLink", [2, 82]],
            ["persistent", [2, 82]],
            ["cachedLink", [2, 82]],
            ["persistent", [0, 7]],
            ["persistent", [1, 90]],
            ["revoke", [0, 7], "old"],
            ["cachedLink", [0, 7]]
        ]),
    );
    assert_eq!(
        result["trace"],
        json!([
            ["fresh", "done"],
            ["channel", "fresh"],
            ["newer", "done"],
            ["channel", "newer"],
            ["done"],
            ["done"],
            [["replace", "old", "new"], "done"],
            null
        ])
    );
    let export = [words(&[0xa455de90, 4]), channel()].concat();
    assert_eq!(result["requests"][EXPORT], json!([export, export]));
    let edit = [
        words(&[0xbdca2f75, 4, 0xdde8a54c]),
        long(7),
        long(1007),
        text("old"),
    ]
    .concat();
    assert_eq!(result["requests"][EDIT], json!([edit]));
}

#[test]
fn an_absent_peer_or_admin_finishes_the_first_invitation_page_without_an_rpc() {
    for (peers, admin) in [
        (json!([[0, 1000]]), Value::Null),
        (json!([[0, 1000], [1, 81]]), json!([0, 7])),
    ] {
        let result = run(
            json!({}),
            json!([
                ["peers", peers],
                ["exported", [1, 81], admin, false],
                ["exportedLoaded"]
            ]),
        );
        assert_eq!(result["trace"], json!([[[], 0, true, false, false]]));
        assert_eq!(result["requests"][LIST], json!([]));
    }
}

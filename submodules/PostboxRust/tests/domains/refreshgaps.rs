use super::*;

#[test]
fn explicit_refresh_reports_interface_invalidation_and_only_changed_story_stats() {
    let mut rows = vec![];
    let keys = [
        "global",
        "top",
        "group",
        "info",
        "custom",
        "invalid",
        "local",
        "peerState",
        "basic",
        "settings",
        "sync",
        "associated",
        "chats",
        "thread",
        "drafts",
        "messages",
        "contacts",
        "interface",
        "read",
        "story",
    ];
    let flags = |story: bool| {
        keys.iter()
            .map(|key| (*key, *key == "interface" || (story && *key == "story")))
            .collect::<BTreeMap<_, _>>()
    };
    let items = json!([[1, "ff", 160, true, false], [2, "01", 170, false, true]]);
    push(
        &mut rows,
        "REFRESH-EMPTY",
        json!(["refreshgaps", keys, null, items, null, [], null]),
        json!([
            [flags(false), null],
            [flags(true), [2, 2, true, true]],
            [flags(false), [2, 2, true, true]],
            [flags(true), null],
            [flags(false), null]
        ]),
        json!([]),
    );
    check(rows)
}

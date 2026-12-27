use super::*;

fn request(rows: &mut Vec<Value>, case: &str, op: Value, reads: Value) {
    let mut operation = vec![json!("identity")];
    operation.extend(op.as_array().unwrap().iter().cloned());
    push(rows, case, json!(operation), reads, json!([]));
}

fn restart(rows: &mut Vec<Value>, case: &str) {
    push(rows, case, json!(["restart"]), json!([]), json!([]));
}

#[test]
fn cache_message_views_replay_across_associated_peers() {
    let mut rows = vec![];
    let case = "IDENT01";
    request(
        &mut rows,
        case,
        json!([
            "tx",
            ["peer", {"id": 1, "title": "Main", "additional": 2, "container": 3}],
            ["peer", {"id": 2, "title": "Linked"}], ["peer", {"id": 3, "title": "Container"}],
            ["peer", {"id": 4, "title": "Member"}],
            ["cached", 1, [4], [[1, 11], [4, 22]]],
            ["message", 1, 11, "local"], ["message", 4, 22, "external"]
        ]),
        json!([]),
    );
    let cache = json!([[4], [[1, 11], [4, 22]]]);
    let initial = json!({
        "peers": {"1": "Main", "2": "Linked", "3": "Container", "4": "Member"},
        "presence": {}, "cached": cache, "associated": {},
        "messages": {"1:11": "local", "4:22": "external"}, "contact": false,
        "group": null, "settings": null, "stories": null, "memberStories": {}
    });
    let mut assigned = initial.clone();
    assigned["peers"]["2"] = json!("Linked renamed");
    assigned["presence"] = json!({"2": 51});
    assigned["group"] = json!(5);
    assigned["contact"] = json!(true);
    let mut removed = assigned.clone();
    removed["messages"] = json!({"4:22": "external"});
    let mut reinserted = assigned.clone();
    reinserted["messages"]["1:11"] = json!("local again");

    request(
        &mut rows,
        case,
        json!([
            "watch", [["peer", 1]],
            [["message", 1, 15, "unrelated"]],
            [
                ["peer", {"id": 2, "title": "Linked renamed"}],
                ["presence", 2, 51], ["group", 1, 5, 10], ["contacts", 1]
            ],
            [["delete", 1, 11]],
            [["message", 1, 11, "local again"]]
        ]),
        json!([
            [[initial]],
            [[], []],
            [[], [[assigned]]],
            [[], [[removed]]],
            [[], [[reinserted]]]
        ]),
    );

    let initial_messages = json!({"1:11": "local again", "4:22": "external"});
    let next_cache = json!([[], [[4, 24]]]);
    request(
        &mut rows,
        case,
        json!([
            "watch",
            [["cacheMessages", 1], ["cache", 1]],
            [["message", 4, 23, "other external"]],
            [["delete", 4, 22]],
            [["message", 4, 22, "external again"]],
            [
                ["cached", 1, [], [[4, 24]]],
                ["message", 4, 24, "new cached reference"]
            ],
            [["delete", 1, 11]]
        ]),
        json!([
            [[[cache, initial_messages], [cache, initial_messages]]],
            [[], []],
            [[], [[[cache, {"1:11": "local again"}], [cache, initial_messages]]]],
            [[], [[[cache, {"1:11": "local again", "4:22": "external again"}], [cache, initial_messages]]]],
            [[], [[[next_cache, {"4:24": "new cached reference"}], [next_cache, initial_messages]]]],
            [[], []]
        ]),
    );
    restart(&mut rows, case);
    request(
        &mut rows,
        case,
        json!(["watch", [["cacheMessages", 1]]]),
        json!([[[[next_cache, {"4:24": "new cached reference"}]]]]),
    );
    check(rows);
}

#[test]
fn peer_story_view_replays_seen_state_with_member_removal_and_reentry() {
    let mut rows = vec![];
    let case = "IDENT02";
    request(
        &mut rows,
        case,
        json!([
            "tx", ["peer", {"id": 1, "title": "Watch"}], ["peer", {"id": 2, "title": "Member"}],
            ["cached", 1, [2], []], ["inexactStory", 1, 10, false], ["inexactStory", 2, 12, true]
        ]),
        json!([]),
    );
    let initial = json!({
        "peers": {"1": "Watch", "2": "Member"}, "presence": {}, "cached": [[2], []],
        "associated": {}, "messages": {}, "contact": false, "group": null,
        "settings": null, "stories": [1, 1, false, false], "memberStories": {"2": [1, 1, false, true]}
    });
    let mut seen = initial.clone();
    seen["stories"][1] = json!(0);
    seen["memberStories"]["2"][1] = json!(0);
    let mut cleared = seen.clone();
    cleared["memberStories"] = json!({});
    let mut fresh = cleared.clone();
    fresh["stories"] = json!([1, 1, false, true]);
    fresh["memberStories"] = json!({"2": [1, 1, false, false]});
    request(
        &mut rows,
        case,
        json!([
            "watch",
            [["peer", 1]],
            [["inexactStory", 99, 13, false], ["seenStory", 99, 13]],
            [["seenStory", 1, 10], ["seenStory", 2, 12]],
            [["clearStory", 2], ["seenStory", 2, null]],
            [
                ["inexactStory", 1, 11, true],
                ["inexactStory", 2, 13, false],
                ["seenStory", 1, 10],
                ["seenStory", 2, 12]
            ]
        ]),
        json!([
            [[initial]],
            [[], []],
            [[], [[seen]]],
            [[], [[cleared]]],
            [[], [[fresh]]]
        ]),
    );
    restart(&mut rows, case);
    request(
        &mut rows,
        case,
        json!(["watch", [["peer", 1]]]),
        json!([[[fresh]]]),
    );
    check(rows);
}

#[test]
fn associated_identity_inherits_effective_settings_while_basic_view_uses_own_settings() {
    let mut rows = vec![];
    let case = "IDENT03";
    request(
        &mut rows,
        case,
        json!([
            "tx", ["peer", {"id": 9, "title": "Person"}],
            ["peer", {"id": 10, "title": "Secret", "associated": 9, "overrides": true}],
            ["cached", 9, [], []], ["pending", 99, 99]
        ]),
        json!([]),
    );
    let seed = json!({
        "peers": {"9": "Person", "10": "Secret"}, "presence": {}, "cached": [[], []],
        "associated": {"9": [[], []]}, "messages": {}, "contact": false, "group": null,
        "settings": null, "stories": null, "memberStories": {}
    });
    let mut base = seed.clone();
    base["settings"] = json!(2);
    let mut pending = base.clone();
    pending["settings"] = json!(3);
    pending["contact"] = json!(true);
    let mut back = pending.clone();
    back["settings"] = json!(4);
    let mut reset = back.clone();
    reset["settings"] = json!(0);
    request(
        &mut rows,
        case,
        json!([
            "watch",
            [["peer", 10], ["basic", 10]],
            [["current", 9, 2]],
            [["current", 10, 5]],
            [["pending", 9, 3], ["contacts", 9], ["settings", 9]],
            [["pending", 9, 3], ["current", 10, 5]],
            [["current", 9, 4], ["settings", 9]],
            [["pending", 9, null], ["settings", 9]],
            [
                ["resetSettings", 0],
                ["settings", 9],
                ["settings", 10],
                ["settings", 99]
            ]
        ]),
        json!([
            [[seed, [false, null, null]]],
            [[], [[base, [false, null, null]]]],
            [[], [[base, [false, null, 5]]]],
            [[[3, 3]], [[pending, [false, null, 5]]]],
            [[], []],
            [[[3, 3]], [[pending, [false, null, 5]]]],
            [[[4, null]], [[back, [false, null, 5]]]],
            [
                [[0, null], [0, null], [99, 99]],
                [[reset, [false, null, 0]]]
            ]
        ]),
    );
    restart(&mut rows, case);
    request(
        &mut rows,
        case,
        json!(["tx", ["settings", 9], ["settings", 10], ["settings", 99]]),
        json!([[0, null], [0, null], [99, 99]]),
    );
    check(rows);
}

#[test]
fn search_indexes_chats_associations_person_fields_and_replacement() {
    let mut rows = vec![];
    let case = "IDENT04";
    request(
        &mut rows,
        case,
        json!([
            "tx",
            ["peer", {"id": 1, "title": "Ivan", "last": "Sable", "aliases": ["ivanstudio"], "phone": "5554001"}],
            ["peer", {"id": 2, "title": "Ivory Team"}],
            ["peer", {"id": 3, "title": "Encrypted", "associated": 1, "overrides": true, "notificationPeer": 1}],
            ["peer", {"id": 4, "title": "Ivana", "last": "Anders"}],
            ["peer", {"id": 5, "title": "Ivana Hidden"}],
            ["contacts", 1, 4],
            ["group", 1, 0, 50], ["group", 2, 6, 40], ["group", 3, 6, 45],
            ["unread", 1, 2], ["unread", 2, 3], ["unread", 3, 1],
            ["current", 1, 1]
        ]),
        json!([]),
    );
    request(
        &mut rows,
        case,
        json!([
            "tx",
            ["search", "iv", null], ["search", "иван", null],
            ["search", "sable ivan", null], ["search", "5554", null],
            ["search", "ivanst", null], ["search", "iv impossible", null],
            ["search", "iv", {"groups": [6], "unmuted": true, "unread": true}],
            ["search", "iv", {"groups": [6], "contact": true}],
            ["search", "iv", {"groups": [6], "exclude": [1], "pinned": [2]}]
        ]),
        json!([
            [[1, [1]], [2, [2]], [3, [1, 3]], [4, [4]]],
            [[1, [1]], [3, [1, 3]], [4, [4]]],
            [[1, [1]], [3, [1, 3]]],
            [[1, [1]], [3, [1, 3]]],
            [[1, [1]], [3, [1, 3]]],
            [],
            [[2, [2]]],
            [[1, [1]], [3, [1, 3]], [4, [4]]],
            [[4, [4]]]
        ]),
    );
    request(
        &mut rows,
        case,
        json!([
            "tx", ["group", 3, null, null],
            ["peer", {"id": 1, "title": "Marek", "last": "Sable", "aliases": ["marstudio"], "phone": "5554002"}],
            ["contacts", 1]
        ]),
        json!([]),
    );
    restart(&mut rows, case);
    request(
        &mut rows,
        case,
        json!([
            "tx",
            ["search", "ivan", null],
            ["search", "marek", null],
            ["search", "ivanst", null],
            ["search", "5554001", null],
            ["search", "5554002", null],
            ["search", "marstudio", null]
        ]),
        json!([[], [[1, [1]]], [], [], [[1, [1]]], [[1, [1]]]]),
    );
    check(rows);
}

#[test]
fn subpeer_search_applies_explicit_names_and_date_order() {
    let mut rows = vec![];
    let case = "IDENT05";
    request(
        &mut rows,
        case,
        json!([
            "tx",
            ["peer", {"id": 1, "title": "Owner"}],
            ["peer", {"id": 8, "title": "Photo Store"}], ["peer", {"id": 9, "title": "Photo Cabin"}],
            ["topic", 1, 8], ["topic", 1, 9], ["topic", 1, 10],
            ["message", 1, 10, "older", 8], ["message", 1, 50, "newer", 9],
            ["message", 1, 70, "no peer", 10]
        ]),
        json!([]),
    );
    request(
        &mut rows,
        case,
        json!([
            "tx", ["searchSub", 1, "pho", {}],
            ["searchSub", 1, "pho", {"9": ["Alternate title"]}],
            ["searchSub", 1, "archive phi", {"8": ["Wrong", "Archive Phi"], "9": ["Archive Alpha"]}],
            ["searchSub", 1, "photo missing", {}], ["searchSub", 99, "pho", {}]
        ]),
        json!([[9, 8], [8], [8], [], []]),
    );
    check(rows);
}

#[test]
fn related_peer_secondary_cache_does_not_override_identity_and_clears_on_detach() {
    let mut rows = vec![];
    let case = "IDENT06";
    request(
        &mut rows,
        case,
        json!([
            "tx",
            ["peer", {"id": 9, "title": "Related"}],
            ["peer", {"id": 10, "title": "Primary", "associated": 9}],
            ["peer", {"id": 20, "title": "Member"}],
            ["cached", 9, [], []], ["cached", 10, [20], []],
            ["contacts", 9], ["current", 9, 1], ["current", 10, 0]
        ]),
        json!([]),
    );
    let seed = json!({
        "peers": {"9": "Related", "10": "Primary", "20": "Member"}, "presence": {},
        "cached": [[20], []], "associated": {"9": [[], []]}, "messages": {},
        "contact": false, "group": null, "settings": 0, "stories": null, "memberStories": {}
    });
    let mut related_updated = seed.clone();
    related_updated["associated"]["9"] = json!([[7], []]);
    let mut own_updated = related_updated.clone();
    own_updated["settings"] = json!(3);
    own_updated["contact"] = json!(true);
    let mut detached = own_updated.clone();
    detached["peers"] = json!({"10": "Primary"});
    detached["cached"] = json!([[], []]);
    detached["associated"] = json!({});
    request(
        &mut rows,
        case,
        json!([
            "watch", [["peer", 10]],
            [["current", 9, 8]],
            [["cached", 9, [7], []]],
            [["cached", 9, [7], []]],
            [["current", 10, 3], ["contacts", 10]],
            [["peer", {"id": 10, "title": "Primary"}], ["cached", 10, [], []]]
        ]),
        json!([
            [[seed]],
            [[], []],
            [[], [[related_updated]]],
            [[], []],
            [[], [[own_updated]]],
            [[], [[detached]]]
        ]),
    );
    check(rows);
}

#[test]
fn empty_associated_chat_name_is_filled_when_its_identity_arrives() {
    let mut rows = vec![];
    let case = "IDENT07";
    request(
        &mut rows,
        case,
        json!([
            "tx",
            ["peer", {"id": 6, "title": "", "associated": 7, "overrides": true}],
            ["group", 6, 0, 10]
        ]),
        json!([]),
    );
    request(
        &mut rows,
        case,
        json!(["tx", ["search", "nova", null]]),
        json!([[]]),
    );
    request(
        &mut rows,
        case,
        json!(["tx", ["peer", {"id": 7, "title": "Nova"}]]),
        json!([]),
    );
    request(
        &mut rows,
        case,
        json!(["tx", ["search", "nova", null]]),
        json!([[[6, [6, 7]]]]),
    );
    restart(&mut rows, case);
    request(
        &mut rows,
        case,
        json!(["tx", ["search", "nova", null]]),
        json!([[[6, [6, 7]]]]),
    );
    request(
        &mut rows,
        case,
        json!(["tx", ["group", 6, null, null]]),
        json!([]),
    );
    request(
        &mut rows,
        case,
        json!(["tx", ["search", "nova", null]]),
        json!([[]]),
    );
    check(rows);
}

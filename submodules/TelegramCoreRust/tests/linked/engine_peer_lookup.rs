use serde_json::{json, Value};

type Bytes = Vec<u8>;
const VECTOR: u32 = 0x1cb5c415;
const YES: u32 = 0x997275b5;
const NO: u32 = 0xbc799737;
const BROADCAST: u32 = 1 << 5;
const MEGAGROUP: u32 = 1 << 8;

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
fn vector(items: &[Bytes]) -> Bytes {
    let mut data = words(&[VECTOR, items.len() as u32]);
    for item in items {
        data.extend(item);
    }
    data
}
fn channel(id: u32, bits: u32, title: &str, count: Option<u32>) -> Bytes {
    let flags = bits | (1 << 13) | if count.is_some() { 1 << 17 } else { 0 };
    let mut data = join(&[
        words(&[0x7ad15240, flags, 0, id, 0, id + 2000, 0]),
        text(title),
        words(&[0x37c1011c, 1]),
    ]);
    if let Some(count) = count {
        data.extend(words(&[count]));
    }
    data
}
fn chat(id: u32, title: &str, migrated: Option<u32>) -> Bytes {
    let flags = if migrated.is_some() { 1 << 6 } else { 0 };
    let mut data = join(&[
        words(&[0x41cbf256, flags, id, 0]),
        text(title),
        words(&[0x37c1011c, 2, 1, 1]),
    ]);
    if let Some(target) = migrated {
        data.extend(words(&[0xf35aec28, target, 0, target + 2000, 0]));
    }
    data
}
fn user(id: u32, name: &str) -> Bytes {
    join(&[
        words(&[0xb1b8cc83, 1 | 2, 0, id, 0, id + 1000, 0]),
        text(name),
    ])
}
fn bot(id: u32, name: &str, active: u32) -> Bytes {
    join(&[
        words(&[0xb1b8cc83, 1 | 2 | (1 << 14), 1 << 12, id, 0, id + 1000, 0]),
        text(name),
        words(&[1, active]),
    ])
}
fn peer_user(id: u32) -> Bytes {
    words(&[0x59511722, id, 0])
}
fn peer_chat(id: u32) -> Bytes {
    words(&[0x36c6019a, id, 0])
}
fn peer_channel(id: u32) -> Bytes {
    words(&[0xa2a5371e, id, 0])
}
fn resolved(peer: Bytes, chats: &[Bytes], users: &[Bytes]) -> Bytes {
    join(&[words(&[0x7f077ad9]), peer, vector(chats), vector(users)])
}
fn input_channel(id: u32, hash: u32) -> Bytes {
    words(&[0xf35aec28, id, 0, hash, 0])
}
fn input_user(id: u32) -> Bytes {
    words(&[0xf21158c6, id, 0, id + 1000, 0])
}
fn run(replies: Value, actions: Value, trace: Value, requests: Value) {
    super::require_linked_backend();
    let methods: Vec<_> = requests.as_object().unwrap().keys().collect();
    let input = json!({"replies":replies,"actions":actions,"methods":methods});
    assert_eq!(
        crate::common::batch("linked-engine_peer_lookup", &[input])[0],
        json!({"trace":trace,"requests":requests})
    );
}
fn one(value: Value) -> Value {
    json!([value, "done"])
}
fn failed(name: &str) -> Value {
    json!([["error", name]])
}
fn described_user(id: i64, name: &str) -> Value {
    json!([[0, id], name, null])
}

#[test]
fn server_search_filters_each_scope_and_skips_migrated_and_missing_peers() {
    let found = join(&[
        words(&[0xb3134d9d]),
        vector(&[peer_user(1), peer_channel(10), peer_chat(20)]),
        vector(&[peer_channel(11), peer_chat(21), peer_user(2), peer_user(99)]),
        vector(&[
            channel(10, BROADCAST, "News", Some(500)),
            chat(20, "Old", Some(11)),
            channel(11, MEGAGROUP, "Room", None),
            chat(21, "Basic", None),
        ]),
        vector(&[user(1, "Ann"), bot(2, "Helper", 300)]),
    ]);
    let ann = json!([described_user(1, "Ann"), null]);
    let news = json!([[[2, 10], "News", "broadcast"], 500]);
    let room = json!([[[2, 11], "Room", "group"], null]);
    let basic = json!([[[1, 21], "Basic"], null]);
    let helper = json!([described_user(2, "Helper"), 300]);
    let request = |flags: u32| join(&[words(&[0x05f58d0f, flags]), text("q"), words(&[20])]);
    let scopes = [
        "everywhere",
        "channels",
        "groups",
        "privateChats",
        "bots",
        "globalPosts",
        "everywhere",
    ];
    let mut actions: Vec<Value> = scopes.iter().map(|s| json!(["search", "q", s])).collect();
    actions.push(json!(["savedSearch", "q"]));
    let mut replies = vec![json!(found); 6];
    replies.push(json!("QUERY_TOO_SHORT"));
    run(
        json!({"contacts.search":replies}),
        json!(actions),
        json!([
            one(json!([[ann, news], [room, basic, helper]])),
            one(json!([[news], []])),
            one(json!([[], [room, basic]])),
            one(json!([[ann], [helper]])),
            one(json!([[], [helper]])),
            one(json!([[], []])),
            one(json!([[], []])),
            one(json!([])),
        ]),
        json!({"contacts.search":[
            request(0), request(1), request(0), request(0), request(2), request(0), request(0),
        ]}),
    );
}

#[test]
fn username_resolution_uses_fresh_cache_entries_and_refetches_stale_or_referred_names() {
    let alice = resolved(peer_user(5), &[], &[user(5, "Alice")]);
    let missing = resolved(peer_user(6), &[], &[]);
    let resolve = |name: &str, referrer: Option<&str>| {
        let mut data = join(&[
            words(&[0x725afbbc, u32::from(referrer.is_some())]),
            text(name),
        ]);
        if let Some(referrer) = referrer {
            data.extend(text(referrer));
        }
        data
    };
    let result = |peer: Value| json!(["result", peer]);
    let found = result(described_user(5, "Alice"));
    let none = result(json!(null));
    run(
        json!({"contacts.resolveUsername":[alice.clone(), "USERNAME_NOT_OCCUPIED", missing.clone(), alice.clone(), missing]}),
        json!([
            ["resolveName", "@Alice", null, 100],
            ["resolveName", "Alice", null, 100],
            ["resolveName", "Alice", "r1", 100],
            ["cachedName", "bob", null, 0],
            ["resolveName", "bob", null, 100],
            ["cachedName", "carol", [0, 5], -1000],
            ["resolveName", "carol", null, 100],
            ["cachedName", "dave", [0, 5], 1000],
            ["resolveName", "dave", null, 100],
            ["resolveName", "carol", null, 100],
            ["cachedName", "erin", [0, 404], 0],
            ["resolveName", "erin", null, 100],
            ["resolveName", "frank", null, 100],
        ]),
        json!([
            ["progress", found, "done"],
            one(found.clone()),
            ["progress", none, "done"],
            true,
            one(none.clone()),
            true,
            ["progress", none, "done"],
            true,
            ["progress", found, "done"],
            one(none.clone()),
            true,
            one(none.clone()),
            ["progress", none, "done"],
        ]),
        json!({"contacts.resolveUsername":[
            resolve("Alice", None),
            resolve("Alice", Some("r1")),
            resolve("carol", None),
            resolve("dave", None),
            resolve("frank", None),
        ]}),
    );
}

#[test]
fn phone_resolution_strips_the_plus_and_caches_answers_but_not_errors() {
    let paul = resolved(peer_user(7), &[], &[user(7, "Paul")]);
    let request = |phone: &str| join(&[words(&[0x8af94344]), text(phone)]);
    run(
        json!({"contacts.resolvePhone":[paul, "PHONE_NOT_OCCUPIED", "PHONE_NOT_OCCUPIED", resolved(peer_user(8), &[], &[])]}),
        json!([
            ["resolvePhone", "+391", 100],
            ["resolvePhone", "391", 100],
            ["resolvePhone", "392", 100],
            ["resolvePhone", "392", 100],
            ["resolvePhone", "393", 100],
            ["resolvePhone", "393", 100],
            ["cachedPhone", "394", [0, 7], -1],
            ["resolvePhone", "+394", 100],
        ]),
        json!([
            one(described_user(7, "Paul")),
            one(described_user(7, "Paul")),
            one(json!(null)),
            one(json!(null)),
            one(json!(null)),
            one(json!(null)),
            true,
            one(described_user(7, "Paul")),
        ]),
        json!({"contacts.resolvePhone":[request("391"), request("392"), request("392"), request("393")]}),
    );
}

#[test]
fn support_channel_lookup_inactive_list_and_remote_user_refresh_store_what_they_return() {
    let support = join(&[words(&[0x17c6b5f6]), text("42"), user(8, "Support")]);
    let inactive = join(&[
        words(&[0xa927fec5]),
        words(&[VECTOR, 3, 111, 222, 333]),
        vector(&[
            words(&[0x29562865, 9, 0]),
            channel(10, BROADCAST, "Quiet", Some(7)),
            chat(20, "Idle", None),
        ]),
        vector(&[]),
    ]);
    let lookup = |id: u32| join(&[words(&[0x0a7f6bbb]), vector(&[input_channel(id, 0)])]);
    let chats = |items: &[Bytes]| join(&[words(&[0x64ff9fd5]), vector(items)]);
    let slice = join(&[
        words(&[0x9cd81144, 1]),
        vector(&[channel(31, MEGAGROUP, "Slice", None)]),
    ]);
    let users = join(&[words(&[0x0d91a548]), vector(&[input_user(9)])]);
    run(
        json!({
            "help.getSupport":[support, "UNAVAILABLE"],
            "channels.getInactiveChannels":[inactive],
            "channels.getChannels":[chats(&[channel(30, BROADCAST, "Found", None)]), slice, chats(&[]), "CHANNEL_PRIVATE"],
            "users.getUsers":[vector(&[user(9, "Remote")]), vector(&[]), "BROKEN"],
        }),
        json!([
            ["support"],
            ["peer", [0, 8]],
            ["support"],
            ["inactive"],
            ["findChannel", 30],
            ["peer", [2, 30]],
            ["findChannel", 31],
            ["findChannel", 32],
            ["findChannel", 33],
            ["updatedRemote", 9, 1009],
            ["peer", [0, 9]],
            ["updatedRemote", 9, 1009],
            ["updatedRemote", 9, 1009],
        ]),
        json!([
            one(json!([0, 8])),
            described_user(8, "Support"),
            one(json!(null)),
            one(json!([
                [[[1, 9], ""], 111, null],
                [[[2, 10], "Quiet", "broadcast"], 222, 7],
                [[[1, 20], "Idle"], 333, null],
            ])),
            one(json!([[2, 30], "Found", "broadcast"])),
            [[2, 30], "Found", "broadcast"],
            one(json!([[2, 31], "Slice", "group"])),
            one(json!(null)),
            one(json!(null)),
            one(described_user(9, "Remote")),
            described_user(9, "Remote"),
            failed("generic"),
            failed("generic"),
        ]),
        json!({
            "help.getSupport":[words(&[0x9cdf08cd]), words(&[0x9cdf08cd])],
            "channels.getInactiveChannels":[words(&[0x11e831ee])],
            "channels.getChannels":[lookup(30), lookup(31), lookup(32), lookup(33)],
            "users.getUsers":[users.clone(), users.clone(), users],
        }),
    );
}

#[test]
fn message_author_is_requested_only_for_cloud_messages_in_known_channels() {
    let request = words(&[0xece2a0e6, 0xf35aec28, 30, 0, 1, 0, 77]);
    run(
        json!({"channels.getMessageAuthor":["MSG_ID_INVALID", user(12, "Author")]}),
        json!([
            ["seed", [{"id":[2,30],"name":"Signed"}, {"id":[0,11],"name":"Ann"}]],
            ["author", [0, 11, 0, 77]],
            ["author", [2, 30, 1, 77]],
            ["author", [2, 99, 0, 77]],
            ["author", [2, 30, 0, 77]],
            ["author", [2, 30, 0, 77]],
            ["peer", [0, 12]],
        ]),
        json!([
            true,
            one(json!(null)),
            one(json!(null)),
            one(json!(null)),
            one(json!(null)),
            one(described_user(12, "Author")),
            described_user(12, "Author"),
        ]),
        json!({"channels.getMessageAuthor":[request.clone(), request]}),
    );
}

#[test]
fn channel_member_categories_encode_their_filters_and_render_known_users_only() {
    let participant = |id: u32| words(&[0x1bd54456, 0, id, 0, 5]);
    let page = join(&[
        words(&[0x9ab0feaf, 2]),
        vector(&[participant(41), participant(42)]),
        vector(&[]),
        vector(&[user(41, "Mia")]),
    ]);
    let mut replies = vec![json!(page)];
    replies.push(json!(words(&[0xf0173fe9])));
    replies.push(json!("FROZEN_METHOD_INVALID"));
    let empty = join(&[
        words(&[0x9ab0feaf, 0]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]);
    replies.extend(vec![json!(empty); 12]);
    let categories = [
        json!(["recent"]),
        json!(["recent", "mi"]),
        json!(["admins"]),
        json!(["contacts"]),
        json!(["contacts", "c"]),
        json!(["bots"]),
        json!(["restricted"]),
        json!(["restricted", "r"]),
        json!(["banned"]),
        json!(["banned", "k"]),
        json!(["mentions"]),
        json!(["mentions", null, 5]),
        json!(["mentions", "m", 6]),
        json!(["mentions", ""]),
        json!(["mentions", "", 7]),
    ];
    let search = |code: u32, q: &str| join(&[words(&[code]), text(q)]);
    let filters = [
        words(&[0xde3f3c79]),
        search(0x0656ac4b, "mi"),
        words(&[0xb4608969]),
        search(0xbb6ae88d, ""),
        search(0xbb6ae88d, "c"),
        words(&[0xb0d1865b]),
        search(0x1427a5e1, ""),
        search(0x1427a5e1, "r"),
        search(0xa3b54985, ""),
        search(0xa3b54985, "k"),
        words(&[0xe04b5ceb, 0]),
        words(&[0xe04b5ceb, 2, 5]),
        join(&[words(&[0xe04b5ceb, 3]), text("m"), words(&[6])]),
        words(&[0xe04b5ceb, 0]),
        words(&[0xe04b5ceb, 2, 7]),
    ];
    let request = |channel: u32, filter: &Bytes, offset: u32, limit: u32, hash: u32| {
        join(&[
            words(&[0x77ced9d0]),
            input_channel(channel, 1),
            filter.clone(),
            words(&[offset, limit, hash, 0]),
        ])
    };
    let mut actions = vec![
        json!(["seed", [
            {"id":[2,30],"name":"Room"},
            {"id":[2,31],"name":"Muted","broadcast":true},
            {"id":[2,32],"name":"Owned","broadcast":true,"admin":true},
            {"id":[2,33],"name":"Direct","monoforum":true},
            {"id":[0,11],"name":"Ann"},
        ]]),
        json!(["presence", [0, 41]]),
    ];
    let mut trace = vec![json!(true), json!(true)];
    let mut requests = vec![];
    for (index, category) in categories.iter().enumerate() {
        actions.push(json!(["members", [2, 30], category, index, 10, 3]));
        requests.push(request(30, &filters[index], index as u32, 10, 3));
        trace.push(match index {
            0 => one(json!([[described_user(41, "Mia"), [41], 1]])),
            1 | 2 => one(json!(null)),
            _ => one(json!([])),
        });
    }
    actions.extend([
        json!(["members", [2, 31], ["recent"], 0, 64, 0]),
        json!(["members", [2, 32], ["recent"], 0, 64, 0]),
        json!(["members", [2, 33], ["recent"], 0, 64, 0]),
        json!(["members", [0, 11], ["recent"], 0, 64, 0]),
        json!(["members", [2, 404], ["recent"], 0, 64, 0]),
    ]);
    trace.extend([
        one(json!(null)),
        one(json!([])),
        one(json!(null)),
        one(json!([])),
        one(json!([])),
    ]);
    requests.push(request(32, &filters[0], 0, 64, 0));
    replies.push(json!(empty));
    run(
        json!({"channels.getParticipants":replies}),
        json!(actions),
        json!(trace),
        json!({"channels.getParticipants":requests}),
    );
}

#[test]
fn group_member_search_filters_cached_members_and_extends_channel_results_from_server() {
    let participant = |id: u32| words(&[0x1bd54456, 0, id, 0, 5]);
    let page = join(&[
        words(&[0x9ab0feaf, 3]),
        vector(&[
            participant(56),
            participant(54),
            participant(55),
            participant(51),
        ]),
        vector(&[]),
        vector(&[
            user(56, "Alan"),
            user(54, ""),
            user(55, "Alva"),
            user(51, "Alice Stone"),
        ]),
    ]);
    let request = |channel: u32, q: &str| {
        join(&[
            words(&[0x77ced9d0]),
            input_channel(channel, 1),
            words(&[0x0656ac4b]),
            text(q),
            words(&[0, 64, 0, 0]),
        ])
    };
    let alice = json!([[0, 51], "Alice Stone", null]);
    let bob = json!([[0, 52], "Bob", "alibi"]);
    let carl = json!([[0, 53], "Carl", null]);
    run(
        json!({"channels.getParticipants":[page.clone(), page, words(&[0xf0173fe9])]}),
        json!([
            ["seed", [
                {"id":[1,60],"name":"Club"},
                {"id":[2,61],"name":"Super"},
                {"id":[2,62],"name":"Plain"},
                {"id":[0,51],"name":"Alice Stone"},
                {"id":[0,52],"name":"Bob","username":"alibi"},
                {"id":[0,53],"name":"Carl"},
                {"id":[0,54],"name":""},
            ]],
            ["groupData", [1, 60], [[0, 51], [0, 52], [0, 53], [0, 54], [0, 404]]],
            ["searchMembers", [1, 60], "", 1],
            ["searchMembers", [1, 60], "ALI", 1],
            ["searchMembers", [1, 60], "sto", 1],
            ["searchMembers", [1, 61], "x", 1],
            ["searchMembers", [2, 61], "", 1],
            ["searchMembers", [2, 62], "al", 1],
            ["groupData", [2, 61], [[0, 51], [0, 52]]],
            ["searchMembers", [2, 61], "al", 1],
            ["searchMembers", [2, 62], "zz", 1],
        ]),
        json!([
            true,
            true,
            [[alice, bob, carl, [[0, 54], "", null]], "pending"],
            [[alice, bob], "pending"],
            [[alice], "pending"],
            [[], "pending"],
            [[], "pending"],
            [
                [
                    described_user(56, "Alan"),
                    described_user(55, "Alva"),
                    described_user(51, "Alice Stone")
                ],
                "pending"
            ],
            true,
            [
                [alice, bob],
                [
                    alice,
                    bob,
                    described_user(56, "Alan"),
                    described_user(55, "Alva")
                ],
                "pending"
            ],
            [[], "pending"],
        ]),
        json!({"channels.getParticipants":[request(62, "al"), request(61, "al"), request(62, "zz")]}),
    );
}

#[test]
fn sponsored_peer_search_keeps_resolvable_entries_with_their_labels() {
    let entry = |flags: u32, id: &[u8], peer: Bytes, labels: &[&str]| {
        let mut bytes = vec![id.len() as u8];
        bytes.extend_from_slice(id);
        bytes.resize((bytes.len() + 3) & !3, 0);
        let mut data = join(&[words(&[0xc69708d3, flags]), bytes, peer]);
        for label in labels {
            data.extend(text(label));
        }
        data
    };
    let answer = join(&[
        words(&[0xeb032884]),
        vector(&[
            entry(3, &[1, 2], peer_channel(10), &["Sponsor", "More"]),
            entry(0, &[3], peer_user(404), &[]),
            entry(2, &[4], peer_user(1), &["About"]),
        ]),
        vector(&[channel(10, BROADCAST, "Promoted", Some(42))]),
        vector(&[user(1, "Ann")]),
    ]);
    let request = join(&[words(&[0xb6c8c393]), text("ne")]);
    run(
        json!({"contacts.getSponsoredPeers":[answer, words(&[0xea32b4b1]), "BROKEN"]}),
        json!([
            ["adPeers", "ne"],
            ["adPeers", "ne"],
            ["adPeers", "ne"],
            ["adEquality"],
        ]),
        json!([
            one(json!([
                [
                    [1, 2],
                    [[2, 10], "Promoted", "broadcast"],
                    42,
                    "Sponsor",
                    "More"
                ],
                [[4], described_user(1, "Ann"), null, null, "About"],
            ])),
            one(json!([])),
            one(json!([])),
            [true, false, false, false, false, false, true, false],
        ]),
        json!({"contacts.getSponsoredPeers":[request.clone(), request.clone(), request]}),
    );
}

#[test]
fn contact_and_free_message_tokens_map_server_answers_and_clear_the_price() {
    let contact = join(&[words(&[0x41bf109b]), text("t.me/contact/x"), words(&[90])]);
    let free = |flags: u32, expires: Option<u32>| {
        let mut data = join(&[words(&[0x695dd042, flags]), text("tok"), text("url")]);
        if let Some(expires) = expires {
            data.extend(words(&[expires]));
        }
        data
    };
    let import = join(&[words(&[0x35a7c6ca]), input_user(13), text("tok")]);
    run(
        json!({
            "contacts.importContactToken":[user(12, "Token"), "IMPORT_TOKEN_INVALID"],
            "contacts.exportContactToken":[contact, "BROKEN"],
            "contacts.exportNoPaidMessagesToken":[free(1, Some(50)), free(0, None), "BROKEN"],
            "contacts.importNoPaidMessagesToken":["NO_PAID_MESSAGES_TOKEN_INVALID", "USER_ID_INVALID", "FLOOD", user(13, "Free"), user(13, "Free")],
        }),
        json!([
            ["importToken", "abc"],
            ["importToken", "bad"],
            ["peer", [0, 12]],
            ["exportToken"],
            ["exportToken"],
            ["exportFree", true, false],
            ["exportFree", false, true],
            ["exportFree", true, true],
            ["importFree", [0, 13], "tok"],
            ["seed", [{"id":[0,13],"name":"Free","hash":1013}]],
            ["importFree", [0, 13], "tok"],
            ["importFree", [0, 13], "tok"],
            ["importFree", [0, 13], "tok"],
            ["price", [0, 13], 25],
            ["importFree", [0, 13], "tok"],
            ["readPrice", [0, 13]],
            ["price", [0, 13], null],
            ["importFree", [0, 13], "tok"],
            ["readPrice", [0, 13]],
        ]),
        json!([
            one(described_user(12, "Token")),
            one(json!(null)),
            null,
            one(json!(["t.me/contact/x", 90])),
            one(json!(null)),
            one(json!(["tok", "url", 50])),
            one(json!(["tok", "url", null])),
            one(json!(null)),
            failed("invalidToken"),
            true,
            failed("invalidToken"),
            failed("invalidToken"),
            failed("generic"),
            true,
            one(described_user(13, "Free")),
            null,
            true,
            one(described_user(13, "Free")),
            null,
        ]),
        json!({
            "contacts.importContactToken":[join(&[words(&[0x13005788]), text("abc")]), join(&[words(&[0x13005788]), text("bad")])],
            "contacts.exportContactToken":[words(&[0xf8654027]), words(&[0xf8654027])],
            "contacts.exportNoPaidMessagesToken":[words(&[0x83c586ae, 1]), words(&[0x83c586ae, 2]), words(&[0x83c586ae, 3])],
            "contacts.importNoPaidMessagesToken":[import.clone(), import.clone(), import.clone(), import.clone(), import],
        }),
    );
}

#[test]
fn local_availability_stores_unknown_peers_and_follows_group_migration() {
    run(
        json!({}),
        json!([
            ["ensure", {"id":[0,1],"name":"New"}],
            ["peer", [0, 1]],
            ["ensure", {"id":[0,1],"name":"Renamed"}],
            ["peer", [0, 1]],
            ["ensure", {"id":[1,20],"name":"Moved","migrated":[2,21]}],
            ["seed", [{"id":[2,21],"name":"Target"}]],
            ["ensure", {"id":[1,20],"name":"Moved","migrated":[2,21]}],
            ["ensureAll", [{"id":[0,2],"name":"Two"}, {"id":[0,1],"name":"Again"}]],
            ["peer", [0, 2]],
            ["peer", [0, 1]],
        ]),
        json!([
            one(described_user(1, "New")),
            described_user(1, "New"),
            one(described_user(1, "Renamed")),
            described_user(1, "New"),
            one(json!([[1, 20], "Moved"])),
            true,
            one(json!([[2, 21], "Target", "group"])),
            ["done"],
            described_user(2, "Two"),
            described_user(1, "New"),
        ]),
        json!({}),
    );
}

#[test]
fn chat_list_queries_pick_live_secret_chats_and_apply_the_predicate() {
    run(
        json!({}),
        json!([
            ["seed", [
                {"id":[0,1],"name":"Ann"},
                {"id":[1,20],"name":"Club"},
                {"id":[3,5],"user":[0,1],"state":"active"},
                {"id":[3,6],"user":[0,1],"state":"handshake"},
                {"id":[3,7],"user":[0,1],"state":"terminated"},
            ]],
            ["recentSecret", [0, 1]],
            ["chatList", [[[3, 5], 0, 100], [[3, 6], 1, 200], [[3, 7], 0, 300], [[0, 1], 0, 50], [[1, 20], 0, 60]]],
            ["recentSecret", [0, 1]],
            ["chatList", [[[3, 5], 0, 400]]],
            ["recentSecret", [0, 1]],
            ["recentSecret", [1, 20]],
            ["chatListPeers", false],
            ["chatListPeers", true],
        ]),
        json!([
            true,
            one(json!([3, 6])),
            true,
            one(json!([3, 6])),
            true,
            one(json!([3, 5])),
            one(json!(null)),
            one(json!([[0, 1]])),
            one(json!([[0, 1], [1, 20], [3, 5], [3, 7]])),
        ]),
        json!({}),
    );
}

#[test]
fn search_tokens_match_prefixes_across_transliteration() {
    let key = |word: &str| {
        word.chars()
            .flat_map(|c| (c as u16).to_le_bytes())
            .collect::<Vec<u8>>()
    };
    run(
        json!({}),
        json!([
            ["tokens", "Anna Smith", "ann", false],
            ["tokens", "Anna", "annab", true],
        ]),
        json!([
            [[key("anna"), key("smith")], [key("ann")], true],
            [[key("anna")], [key("annab")], false],
        ]),
        json!({}),
    );
}

#[test]
fn channel_view_toggles_update_the_cache_first_and_swallow_server_errors() {
    let updates = join(&[
        words(&[0x74ae4240]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        words(&[1, 0]),
    ]);
    let hidden = |value: u32| join(&[words(&[0x6a6e7854]), input_channel(70, 1), words(&[value])]);
    let view = |value: u32| join(&[words(&[0x9738bb15]), input_channel(70, 1), words(&[value])]);
    run(
        json!({
            "channels.toggleParticipantsHidden":["CHAT_NOT_MODIFIED", updates.clone()],
            "channels.toggleViewForumAsMessages":["CHAT_NOT_MODIFIED", updates],
        }),
        json!([
            ["membersHidden", [2, 70], true],
            ["viewAsMessages", [2, 70], true],
            ["seed", [{"id":[2,70],"name":"Forum"}]],
            ["membersHidden", [2, 70], true],
            ["readChannelCache", [2, 70]],
            ["channelCache", [2, 70]],
            ["membersHidden", [2, 70], false],
            ["viewAsMessages", [2, 70], true],
            ["readChannelCache", [2, 70]],
            ["viewAsMessages", [2, 70], false],
            ["readChannelCache", [2, 70]],
        ]),
        json!([
            ["done"],
            ["done"],
            true,
            ["done"],
            null,
            true,
            ["done"],
            ["done"],
            [false, true],
            ["done"],
            [false, false],
        ]),
        json!({
            "channels.toggleParticipantsHidden":[hidden(YES), hidden(NO)],
            "channels.toggleViewForumAsMessages":[view(YES), view(NO)],
        }),
    );
}

#[test]
fn business_message_links_resolve_their_peer_and_entities() {
    let link = |users: &[Bytes]| {
        join(&[
            words(&[0x9a23af21, 1]),
            peer_user(14),
            text("Hello"),
            vector(&[words(&[0xbd610bc9, 0, 4])]),
            vector(&[]),
            vector(users),
        ])
    };
    let request = join(&[words(&[0x5492e5ee]), text("slug")]);
    run(
        json!({"account.resolveBusinessChatLink":[link(&[]), link(&[user(14, "Shop")]), "CHATLINK_SLUG_EXPIRED"]}),
        json!([
            ["messageLink", "slug"],
            ["messageLink", "slug"],
            ["messageLink", "slug"],
        ]),
        json!([
            one(json!(null)),
            one(json!([described_user(14, "Shop"), "Hello", [[0, 4]]])),
            one(json!(null)),
        ]),
        json!({"account.resolveBusinessChatLink":[request.clone(), request.clone(), request]}),
    );
}

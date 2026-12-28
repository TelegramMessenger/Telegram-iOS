use serde_json::{json, Value};

type Bytes = Vec<u8>;
const GET: &str = "account.getPrivacy";
const SET: &str = "account.setPrivacy";
const GLOBAL: &str = "account.getGlobalPrivacySettings";
const SET_GLOBAL: &str = "account.setGlobalPrivacySettings";
const ACCOUNT_TTL: &str = "account.getAccountTTL";
const SET_ACCOUNT_TTL: &str = "account.setAccountTTL";
const HISTORY_TTL: &str = "messages.getDefaultHistoryTTL";
const SET_HISTORY_TTL: &str = "messages.setDefaultHistoryTTL";
const BLOCK: &str = "contacts.block";
const UNBLOCK: &str = "contacts.unblock";
const CLOSE: &str = "contacts.editCloseFriends";
const KEYS: [u32; 14] = [
    0x4f96cb18, 0xbdfb0426, 0xfabadc5f, 0xdb9e70d2, 0x5719bacc, 0xa4dd4c08, 0x0352dafa, 0xd1219bdd,
    0xaee69d68, 0x3823cc40, 0xd65a11cc, 0xe1732341, 0xbdc597b4, 0x4dbe9226,
];

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn text(s: &str) -> Bytes {
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn vector(items: Vec<Bytes>) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn longs(items: &[i64]) -> Bytes {
    vector(items.iter().map(|x| long(*x)).collect())
}
fn yes() -> Bytes {
    words(&[0x997275b5])
}
fn no() -> Bytes {
    words(&[0xbc799737])
}
fn user(id: i64, name: &str) -> Bytes {
    [
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text(name),
    ]
    .concat()
}
fn group(id: i64, members: u32) -> Bytes {
    [
        words(&[0x41cbf256, 0]),
        long(id),
        text("Wire group"),
        words(&[0x37c1011c, members, 10, 1]),
    ]
    .concat()
}
fn channel(id: i64, members: u32) -> Bytes {
    [
        words(&[0x7ad15240, (1 << 8) | (1 << 13) | (1 << 17), 0]),
        long(id),
        long(id + 2000),
        text("Wire channel"),
        words(&[0x37c1011c, 10, members]),
    ]
    .concat()
}
fn privacy(rules: Vec<Bytes>, chats: Vec<Bytes>, users: Vec<Bytes>) -> Bytes {
    [
        words(&[0x50a04e45]),
        vector(rules),
        vector(chats),
        vector(users),
    ]
    .concat()
}
fn rule(id: u32) -> Bytes {
    words(&[id])
}
fn listed(id: u32, peers: &[i64]) -> Bytes {
    [words(&[id]), longs(peers)].concat()
}
const ALLOW_ALL: u32 = 0x65427b82;
const ALLOW_CONTACTS: u32 = 0xfffe1bac;
const ALLOW_USERS: u32 = 0xb8905fb2;
const DISALLOW_ALL: u32 = 0x8b73e763;
const DISALLOW_CONTACTS: u32 = 0xf888fa1a;
const DISALLOW_USERS: u32 = 0xe4621141;
const ALLOW_CHATS: u32 = 0x6b134e8e;
const DISALLOW_CHATS: u32 = 0x41c87565;
const CLOSE_FRIENDS: u32 = 0xf7e8d89b;
const PREMIUM: u32 = 0xece9814b;
const BOTS: u32 = 0x21461b5d;
const NO_BOTS: u32 = 0xf6a5f82f;

fn global(flags: u32, stars: Option<i64>, gifts: Option<u32>) -> Bytes {
    let mut data = words(&[0xfe41b34f, flags]);
    if let Some(stars) = stars {
        data.extend(long(stars));
    }
    if let Some(gifts) = gifts {
        data.extend(words(&[0x71f276c4, gifts]));
    }
    data
}
fn set_global(flags: u32, stars: Option<i64>, gifts: u32) -> Bytes {
    [words(&[0x1edaaac2]), global(flags, stars, Some(gifts))].concat()
}
fn days(n: u32) -> Bytes {
    words(&[0xb8d0afdf, n])
}
fn period(n: u32) -> Bytes {
    words(&[0x43b46b20, n])
}
fn input_user(id: i64) -> Bytes {
    [words(&[0xf21158c6]), long(id), long(id + 1000)].concat()
}
fn input_peer_user(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}
fn input_users(id: u32, users: &[i64]) -> Bytes {
    [
        words(&[id]),
        vector(users.iter().map(|x| input_user(*x)).collect()),
    ]
    .concat()
}

fn case(replies: Value, actions: Value, trace: Value, requests: Value) -> (Value, Value) {
    (
        json!({"replies":replies,"actions":actions}),
        json!({"trace":trace,"requests":requests}),
    )
}
fn check(cases: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let actual = crate::common::batch("linked-auth_privacy", &inputs);
    for (index, (actual, expected)) in actual.into_iter().zip(expected).enumerate() {
        assert_eq!(actual, expected, "case {index}");
    }
}
fn fetch_requests() -> Value {
    json!({
        (GET): KEYS.map(|key| words(&[0xdadbc950, key])),
        (ACCOUNT_TTL): [words(&[0x08fc711d])],
        (GLOBAL): [words(&[0xeb2b4cf6])],
        (HISTORY_TTL): [words(&[0x658b7188])]
    })
}

#[test]
fn account_privacy_fetch_resolves_every_rule_kind_and_stores_global_settings() {
    let everyone = || vec![user(11, "Ann"), user(12, "Bob")];
    let chats = || vec![group(22, 7), channel(33, 55)];
    let rules: Vec<Vec<Bytes>> = vec![
        vec![
            rule(ALLOW_ALL),
            listed(DISALLOW_USERS, &[11]),
            listed(DISALLOW_CHATS, &[22, 33]),
        ],
        vec![
            rule(ALLOW_CONTACTS),
            listed(ALLOW_USERS, &[11, 99]),
            listed(ALLOW_CHATS, &[22, 33]),
            listed(DISALLOW_USERS, &[12, 98]),
            listed(DISALLOW_CHATS, &[22]),
            rule(PREMIUM),
            rule(BOTS),
        ],
        vec![
            rule(DISALLOW_ALL),
            rule(CLOSE_FRIENDS),
            rule(PREMIUM),
            rule(BOTS),
            listed(ALLOW_USERS, &[12]),
        ],
        vec![],
        vec![rule(ALLOW_ALL)],
        vec![rule(ALLOW_CONTACTS), rule(DISALLOW_CONTACTS), rule(NO_BOTS)],
        vec![rule(DISALLOW_ALL)],
        vec![rule(ALLOW_CONTACTS), rule(ALLOW_ALL)],
        vec![rule(PREMIUM), rule(ALLOW_ALL)],
        vec![rule(CLOSE_FRIENDS), rule(ALLOW_CONTACTS)],
        vec![listed(DISALLOW_CHATS, &[33])],
        vec![rule(ALLOW_ALL), rule(BOTS), listed(ALLOW_USERS, &[11])],
        vec![rule(ALLOW_CONTACTS), listed(ALLOW_USERS, &[12])],
        vec![rule(DISALLOW_ALL), listed(ALLOW_CHATS, &[33])],
    ];
    let replies: Vec<_> = rules
        .into_iter()
        .enumerate()
        .map(|(index, rules)| match index {
            0 => privacy(rules, chats(), everyone()),
            _ => privacy(rules, vec![], vec![]),
        })
        .collect();
    let ann = json!([0, 11, null, 1]);
    let bob = json!([0, 12, null, 1]);
    let club = json!([1, 22, null, 7]);
    let hall = json!([2, 33, 55, 55]);
    let presence = json!(["everyone", [ann, club, hall]]);
    let invites = json!(["contacts", [ann, club, hall], [bob, club], true, true]);
    let calls = json!(["nobody", [bob], true, true, true]);
    let closed = json!(["nobody", [], false, false, false]);
    let open = json!(["everyone", []]);
    let contacts = json!(["contacts", [], [], false, false]);
    let paid = json!([true, false, true, true, 25, 21, true]);
    let fetched = json!([
        [
            presence,
            invites,
            calls,
            closed,
            open,
            contacts,
            closed,
            open,
            contacts,
            closed,
            open,
            ["contacts", [bob], [], false, false],
            ["nobody", [hall], false, false, false]
        ],
        true,
        paid,
        2592000,
        null
    ]);
    let actions = json!([
        ["fetch"],
        ["stored"],
        ["titles", [[0, 11], [0, 12], [1, 22], [2, 33], [0, 99]]]
    ]);
    let trace = json!([
        [true, [fetched]],
        [paid, [null]],
        [
            ["Ann", false],
            ["Bob", false],
            "Wire group",
            "Wire channel",
            null
        ]
    ]);
    let full = case(
        json!({
            (GET): replies,
            (ACCOUNT_TTL): [days(30)],
            (GLOBAL): [global((1 << 0) | (1 << 2) | (1 << 3) | (1 << 5) | (1 << 6) | (1 << 7), Some(25), Some(21))],
            (HISTORY_TTL): [period(0)]
        }),
        actions,
        trace,
        fetch_requests(),
    );
    let empty = || vec![privacy(vec![], vec![], vec![]); 14];
    let simple = |flags: u32, stars: Option<i64>, expected: Value| {
        let row = json!([
            [
                closed, closed, closed, closed, closed, closed, closed, closed, closed, closed,
                closed, closed, closed
            ],
            false,
            expected,
            86400,
            86400
        ]);
        case(
            json!({
                (GET): empty(),
                (ACCOUNT_TTL): [days(1)],
                (GLOBAL): [global(flags, stars, None)],
                (HISTORY_TTL): [period(86400)]
            }),
            json!([["fetch"], ["stored"]]),
            json!([[true, [row]], [expected, [86400]]]),
            fetch_requests(),
        )
    };
    let premium = simple(
        (1 << 1) | (1 << 4),
        None,
        json!([false, true, false, false, "premium", 0, false]),
    );
    let free = simple(
        1 << 5,
        Some(0),
        json!([false, false, false, false, "everybody", 0, false]),
    );
    let mut failing = empty().into_iter().map(|x| json!(x)).collect::<Vec<_>>();
    failing[6] = json!("PRIVACY_KEY_INVALID");
    let failed = case(
        json!({
            (GET): failing,
            (ACCOUNT_TTL): [days(1)],
            (GLOBAL): [global(0, None, None)],
            (HISTORY_TTL): [period(1)]
        }),
        json!([["fetch"], ["stored"]]),
        json!([[true, []], [null, null]]),
        fetch_requests(),
    );
    check(vec![full, premium, free, failed]);
}

#[test]
fn global_settings_refresh_ignores_errors_and_stores_the_server_flags() {
    let actions = json!([
        ["global"],
        ["stored"],
        ["global"],
        ["stored"],
        ["global"],
        ["stored"],
        ["global"],
        ["stored"]
    ]);
    let stored = json!([[false, true, false, true, "premium", 10, false], null]);
    let paid = json!([[false, false, false, false, 9, 0, true], null]);
    let open = json!([[false, false, false, false, "everybody", 0, false], null]);
    let trace = json!([true, [null, null], true, stored, true, paid, true, open]);
    let request = words(&[0xeb2b4cf6]);
    check(vec![case(
        json!({(GLOBAL):["GLOBAL_PRIVACY_FIXTURE", global((1 << 1) | (1 << 3) | (1 << 4) | (1 << 6), None, Some(10)), global((1 << 4) | (1 << 5) | (1 << 7), Some(9), None), global(0, None, None)]}),
        actions,
        trace,
        json!({(GLOBAL):vec![request; 4]}),
    )]);
}

#[test]
fn global_settings_updates_persist_first_and_encode_exact_flags() {
    let everything = json!([true, true, true, true, 25, 31, true]);
    let nothing = json!([false, false, false, false, "everybody", 0, false]);
    let premium = json!([false, false, false, false, "premium", 0, false]);
    let ok = global(0, None, None);
    let full = case(
        json!({(SET_GLOBAL):["SETTINGS_FIXTURE", ok, ok, ok]}),
        json!([
            ["set", everything],
            ["stored"],
            ["set", nothing],
            ["set", premium],
            ["stored"]
        ]),
        json!([true, [everything, null], true, true, [premium, null]]),
        json!({(SET_GLOBAL):[
            set_global(239, Some(25), 31),
            set_global(239, Some(25), 31),
            set_global(96, Some(0), 0),
            set_global(80, None, 0)
        ]}),
    );
    let single = case(
        json!({(SET_GLOBAL):[ok, ok, ok, ok, ok]}),
        json!([
            ["folders", false],
            ["unmuted", false],
            ["archive", true],
            ["nonContacts", true],
            ["stored"],
            ["nonContacts", false],
            ["stored"]
        ]),
        json!([
            true,
            true,
            true,
            true,
            [[true, false, false, false, "premium", 0, false], null],
            true,
            [[true, false, false, false, "everybody", 0, false], null]
        ]),
        json!({(SET_GLOBAL):[
            set_global(98, Some(0), 0),
            set_global(96, Some(0), 0),
            set_global(97, Some(0), 0),
            set_global(81, None, 0),
            set_global(97, Some(0), 0)
        ]}),
    );
    check(vec![full, single]);
}

#[test]
fn removal_timeouts_and_phone_discovery_send_exact_values() {
    let ttl = |n: u32| [words(&[0x2442485e]), days(n)].concat();
    let history = |n: u32| words(&[0x9eb51445, n]);
    let discovery = |id: u32| [words(&[0xc9f81ce8, 0xd1219bdd]), vector(vec![rule(id)])].concat();
    let ok = privacy(vec![], vec![], vec![]);
    let actions = json!([
        ["accountTTL", 31536000],
        ["accountTTL", 90000],
        ["messageTTL", 86400],
        ["stored"],
        ["messageTTL", null],
        ["stored"],
        ["discovery", true],
        ["discovery", false]
    ]);
    let trace = json!([
        true,
        true,
        true,
        [null, [86400]],
        true,
        [null, [null]],
        true,
        true
    ]);
    check(vec![case(
        json!({
            (SET_ACCOUNT_TTL): ["TTL_FIXTURE", yes(), yes()],
            (SET_HISTORY_TTL): [yes(), "TTL_PERIOD_INVALID"],
            (SET): ["DISCOVERY_FIXTURE", ok, ok]
        }),
        actions,
        trace,
        json!({
            (SET_ACCOUNT_TTL): [ttl(365), ttl(365), ttl(1)],
            (SET_HISTORY_TTL): [history(86400), history(0)],
            (SET): [discovery(0x184b35ce), discovery(0x184b35ce), discovery(0x0d09e07b)]
        }),
    )]);
}

#[test]
fn selective_rules_split_users_from_chats_and_skip_unresolvable_peers() {
    let request = |key: u32, rules: Vec<Bytes>| [words(&[0xc9f81ce8, key]), vector(rules)].concat();
    let chats = |id: u32, ids: &[i64]| listed(id, ids);
    let ann = [0, 11];
    let bob = [0, 12];
    let club = [1, 22];
    let hall = [2, 33];
    let secret = [3, 44];
    let unknown = [0, 77];
    let types = [
        "forwards",
        "phoneNumber",
        "voiceMessages",
        "bio",
        "birthday",
        "giftsAutoSave",
        "noPaidMessages",
        "savedMusic",
        "voiceCalls",
        "voiceCallsP2P",
    ];
    let keys = [
        0xa4dd4c08u32,
        0x0352dafa,
        0xaee69d68,
        0x3823cc40,
        0xd65a11cc,
        0xe1732341,
        0xbdc597b4,
        0x4dbe9226,
        0xfabadc5f,
        0xdb9e70d2,
    ];
    let mut actions = vec![
        json!(["peers", [ann, bob, club, hall, secret]]),
        json!([
            "selective",
            "presence",
            ["contacts", [ann, hall, secret], [bob, club], true, true]
        ]),
        json!([
            "selective",
            "groupInvitations",
            ["nobody", [ann, club], true, true, true]
        ]),
        json!(["selective", "profilePhoto", ["everyone", [bob, hall]]]),
        json!(["selective", "presence", ["contacts", [], [], false, false]]),
        json!([
            "selective",
            "presence",
            ["nobody", [unknown], false, false, false]
        ]),
        json!(["selective", "presence", ["everyone", [secret]]]),
    ];
    actions.extend(types.map(|name| json!(["selective", name, ["everyone", []]])));
    let allow_all = 0x184b35ceu32;
    let mixed = request(
        0x4f96cb18,
        vec![
            input_users(0x131cc67f, &[11]),
            chats(0x840649cf, &[33]),
            input_users(0x90110467, &[12]),
            chats(0xe94f0f86, &[22]),
            rule(0x0d09e07b),
            rule(0x77cdc9f1),
            rule(0x5a4fcce5),
        ],
    );
    let mut requests = vec![
        mixed.clone(),
        mixed,
        request(
            0xbdfb0426,
            vec![
                input_users(0x131cc67f, &[11]),
                chats(0x840649cf, &[22]),
                rule(0xd66b66c9),
                rule(0x2f453e49),
                rule(0x77cdc9f1),
                rule(0x5a4fcce5),
            ],
        ),
        request(
            0x5719bacc,
            vec![
                input_users(0x90110467, &[12]),
                chats(0xe94f0f86, &[33]),
                rule(allow_all),
            ],
        ),
        request(0x4f96cb18, vec![rule(0x0d09e07b)]),
        request(
            0x4f96cb18,
            vec![input_users(0x131cc67f, &[]), rule(0xd66b66c9)],
        ),
        request(0x4f96cb18, vec![rule(allow_all)]),
    ];
    requests.extend(keys.map(|key| request(key, vec![rule(allow_all)])));
    let ok = privacy(vec![], vec![], vec![]);
    let mut replies = vec![json!("PRIVACY_FIXTURE")];
    replies.extend(vec![json!(ok); requests.len() - 1]);
    let trace = vec![json!(true); requests.len() - 1];
    check(vec![case(
        json!({ (SET): replies }),
        json!(actions),
        json!(trace),
        json!({ (SET): requests }),
    )]);
}

#[test]
fn blocking_updates_cached_user_flags_only_after_a_reply() {
    let block = |flags: u32, peer: Bytes| [words(&[0x74cf44fe, flags]), peer].concat();
    let unblock = |flags: u32, peer: Bytes| [words(&[0xb550d328, flags]), peer].concat();
    let actions = json!([
        ["peers", [[0, 11], [1, 22], [0, 33]]],
        ["cached", [0, 11]],
        ["block", [0, 11], true],
        ["cached", [0, 11]],
        ["blockStories", [0, 11], true],
        ["cached", [0, 11]],
        ["block", [0, 11], false],
        ["cached", [0, 11]],
        ["blockStories", [0, 11], false],
        ["cached", [0, 11]],
        ["block", [1, 22], true],
        ["cached", [1, 22]],
        ["blockStories", [1, 22], false],
        ["cached", [1, 22]],
        ["block", [0, 99], true],
        ["blockStories", [0, 99], true],
        ["cached", [0, 99]],
        ["block", [0, 11], true],
        ["blockStories", [0, 11], true],
        ["cached", [0, 11]],
        ["blockStories", [0, 33], true],
        ["cached", [0, 33]]
    ]);
    let trace = json!([
        null,
        true,
        [true, false],
        true,
        [true, true],
        true,
        [false, true],
        true,
        [false, false],
        true,
        [true, false],
        true,
        [true, false],
        true,
        true,
        null,
        true,
        true,
        [false, false],
        true,
        [false, true]
    ]);
    let ann = input_peer_user(11);
    let club = [words(&[0x35a95cb9]), long(22)].concat();
    check(vec![case(
        json!({
            (BLOCK): [yes(), yes(), no(), "BLOCK_FIXTURE", "BLOCK_STORIES_FIXTURE", yes()],
            (UNBLOCK): [yes(), yes(), yes()]
        }),
        actions,
        trace,
        json!({
            (BLOCK): [
                block(0, ann.clone()),
                block(1, ann.clone()),
                block(0, club.clone()),
                block(0, ann.clone()),
                block(1, ann.clone()),
                block(1, input_peer_user(33))
            ],
            (UNBLOCK): [unblock(0, ann.clone()), unblock(1, ann), unblock(1, club)]
        }),
    )]);
}

#[test]
fn close_friends_require_contacts_and_replace_previous_flags_on_success() {
    let edit = |ids: &[i64]| [words(&[0xba6705f0]), longs(ids)].concat();
    let titles = json!(["titles", [[0, 11], [0, 12], [0, 13]]]);
    let flags =
        |a: bool, b: bool| json!([["Fixture 11", a], ["Fixture 12", b], ["Fixture 13", false]]);
    let actions = json!([
        ["peers", [[0, 11], [0, 12], [0, 13], [1, 22]]],
        ["contacts", [[0, 11], [0, 12], [1, 22], [0, 88]]],
        ["close", [[0, 11], [0, 11]]],
        titles,
        ["close", [[0, 12]]],
        titles,
        ["close", [[0, 13]]],
        ["close", [[1, 22]]],
        ["close", [[0, 88]]],
        ["close", [[0, 11]]],
        ["close", [[0, 11]]],
        titles,
        ["close", []],
        titles
    ]);
    let trace = json!([
        true,
        flags(true, false),
        true,
        flags(false, true),
        false,
        false,
        false,
        false,
        false,
        flags(false, true),
        true,
        flags(false, false)
    ]);
    check(vec![case(
        json!({(CLOSE):[yes(), yes(), no(), "CLOSE_FIXTURE", yes()]}),
        actions,
        trace,
        json!({(CLOSE):[edit(&[11]), edit(&[12]), edit(&[11]), edit(&[11]), edit(&[])]}),
    )]);
}

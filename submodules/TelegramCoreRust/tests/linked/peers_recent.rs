use serde_json::{json, Map, Value};

type Bytes = Vec<u8>;
const TOP: &str = "contacts.getTopPeers";
const RESET: &str = "contacts.resetTopPeerRating";
const TOGGLE: &str = "contacts.toggleTopPeers";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn user(id: i64) -> Bytes {
    [
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text("User"),
    ]
    .concat()
}
fn top(category: u32, entries: &[(i64, f64)], users: &[i64]) -> Bytes {
    let entries: Vec<Bytes> = entries
        .iter()
        .map(|(id, rating)| {
            [
                words(&[0xedcdc05b, 0x59511722]),
                long(*id),
                rating.to_le_bytes().to_vec(),
            ]
            .concat()
        })
        .collect();
    let category = [
        words(&[0xfb834291, category, entries.len() as u32]),
        vector(&entries),
    ]
    .concat();
    let users: Vec<Bytes> = users.iter().map(|id| user(*id)).collect();
    [
        words(&[0x70b772a8]),
        vector(&[category]),
        vector(&[]),
        vector(&users),
    ]
    .concat()
}
fn not_modified() -> Bytes {
    words(&[0xde266ef5])
}
fn disabled() -> Bytes {
    words(&[0xb52c939d])
}
fn get(flags: u32, limit: u32) -> Bytes {
    [words(&[0x973478b6, flags, 0, limit]), long(0)].concat()
}
fn reset(category: u32, id: i64) -> Bytes {
    [
        words(&[0x1ae373ac, category, 0xdde8a54c]),
        long(id),
        long(id + 1000),
    ]
    .concat()
}
fn toggle(enabled: bool) -> Bytes {
    words(&[0x8514bdda, if enabled { 0x997275b5 } else { 0xbc799737 }])
}

struct Case {
    actions: Vec<Value>,
    trace: Vec<(usize, Value)>,
}
impl Case {
    fn act(&mut self, action: Value) {
        self.actions.push(action);
    }
    fn see(&mut self, action: Value, expected: Value) {
        self.trace.push((self.actions.len(), expected));
        self.actions.push(action);
    }
    fn managed(&mut self, kind: &str, state: Value, count: usize) {
        self.trace.push((self.actions.len(), state.clone()));
        self.trace.push((self.actions.len(), json!(count)));
        self.actions.push(json!(["managed", kind, state, count]));
    }
    fn run(self, replies: Value, methods: &[&str]) -> Map<String, Value> {
        super::require_linked_backend();
        let input = json!({"replies":replies,"actions":self.actions,"methods":methods});
        let output = crate::common::batch("linked-peers_recent", &[input]).remove(0);
        let observed = output["trace"].as_array().unwrap();
        for (index, (step, expected)) in self.trace.iter().enumerate() {
            assert_eq!(
                &observed[index], expected,
                "step {step} {}",
                self.actions[*step]
            );
        }
        assert_eq!(observed.len(), self.trace.len());
        output["requests"].as_object().unwrap().clone()
    }
}
fn case() -> Case {
    Case {
        actions: vec![],
        trace: vec![],
    }
}

#[test]
fn frequent_contacts_follow_the_server_list_and_skip_the_account_and_unknown_peers() {
    let mut case = case();
    case.see(json!(["recent"]), json!([]));
    case.see(json!(["recentIds"]), json!([]));
    case.see(json!(["removePeer", 7]), json!(0));
    case.managed("peers", json!([12, 11]), 1);
    case.see(json!(["recentIds"]), json!([12, 1000, 11]));
    case.managed("peers", json!([12, 11]), 2);
    case.managed("peers", json!([12, 11]), 3);
    case.act(json!(["peers", [13]]));
    case.see(json!(["removePeer", 13]), json!(0));
    case.see(json!(["removePeer", 12]), json!(0));
    case.see(json!(["removePeer", 99]), json!(0));
    case.see(json!(["recentIds"]), json!([1000, 11]));
    case.see(json!(["enabled", true]), json!(0));
    case.see(json!(["enabled", false]), json!(1));
    case.see(json!(["recent"]), json!("disabled"));
    case.see(json!(["recentIds"]), json!([]));
    case.see(json!(["enabled", false]), json!(0));
    case.see(json!(["enabled", true]), json!(1));
    case.see(json!(["recent"]), json!([]));
    let requests = case.run(
        json!({
            (TOP): [top(0x637b7ed, &[], &[12, 1000, 11]), "BAD", not_modified()],
            (RESET): [words(&[0x997275b5]), "BAD"],
            (TOGGLE): [words(&[0x997275b5]), words(&[0x997275b5])]
        }),
        &[TOP, RESET, TOGGLE],
    );
    assert_eq!(requests[TOP], json!(vec![get(1, 50); 3]));
    assert_eq!(
        requests[RESET],
        json!([reset(0x637b7ed, 13), reset(0x637b7ed, 12)])
    );
    assert_eq!(requests[TOGGLE], json!([toggle(false), toggle(true)]));
}

#[test]
fn inline_bots_are_ranked_by_rating_and_bumped_to_the_front_when_used() {
    let mut case = case();
    case.see(json!(["bots"]), json!([]));
    case.see(json!(["addBot", 21]), json!(1));
    case.see(json!(["bots"]), json!([]));
    case.act(json!(["peers", [21]]));
    case.see(json!(["bots"]), json!([[21, 1]]));
    case.see(json!(["syncBots"]), json!(["answered"]));
    case.see(json!(["bots"]), json!([[22, 7.5], [21, 2.5]]));
    case.see(json!(["addBot", 23]), json!(1));
    case.act(json!(["peers", [23]]));
    case.see(json!(["bots"]), json!([[23, 9.5], [22, 7.5], [21, 2.5]]));
    case.see(json!(["addBot", 21]), json!(1));
    case.see(json!(["bots"]), json!([[21, 9.5], [23, 9.5], [22, 7.5]]));
    case.see(json!(["syncBots"]), json!(["refused"]));
    case.see(json!(["removeBot", 23]), json!(0));
    case.see(json!(["removeBot", 99]), json!(0));
    case.see(json!(["bots"]), json!([[21, 9.5], [22, 7.5]]));
    case.see(json!(["syncBots"]), json!(["answered"]));
    case.see(json!(["bots"]), json!([]));
    case.see(json!(["managedBots"]), json!(1));
    case.see(json!(["bots"]), json!([[22, 3.5]]));
    case.see(json!(["syncBots"]), json!(["answered"]));
    case.see(json!(["bots"]), json!([]));
    case.see(json!(["addBot", 22]), json!(1));
    case.see(json!(["bots"]), json!([[22, 1]]));
    case.see(json!(["managedBots"]), json!(1));
    case.see(json!(["bots"]), json!([]));
    let requests = case.run(
        json!({
            (TOP): [
                top(0x148677e2, &[(21, 2.5), (22, 7.5), (21, 1.5), (24, 9.5)], &[21, 22]),
                "BAD",
                not_modified(),
                top(0x148677e2, &[(22, 3.5)], &[22]),
                disabled(),
                "FROZEN_METHOD_INVALID"
            ],
            (RESET): [words(&[0x997275b5])]
        }),
        &[TOP, RESET],
    );
    assert_eq!(requests[TOP], json!(vec![get(131076, 24); 6]));
    assert_eq!(requests[RESET], json!([reset(0x148677e2, 23)]));
}

#[test]
fn recent_apps_keep_the_server_order_until_disabled() {
    let mut case = case();
    case.see(json!(["apps"]), json!([]));
    case.see(json!(["removeApp", 31]), json!(0));
    case.managed("apps", json!([32, 31, 33]), 1);
    case.managed("apps", json!([32, 31, 33]), 2);
    case.see(json!(["removeApp", 31]), json!(0));
    case.see(json!(["apps"]), json!([32, 33]));
    case.see(json!(["removeApp", 99]), json!(0));
    case.managed("apps", json!([32, 33]), 3);
    case.managed("apps", json!([]), 5);
    let requests = case.run(
        json!({
            (TOP): [top(0xfd9e7bec, &[], &[32, 31, 33]), "BAD", not_modified(), disabled(), not_modified()],
            (RESET): ["BAD"]
        }),
        &[TOP, RESET],
    );
    assert_eq!(requests[TOP], json!(vec![get(65536, 50); 5]));
    assert_eq!(requests[RESET], json!([reset(0xfd9e7bec, 31)]));
}

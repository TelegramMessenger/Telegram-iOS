use super::*;

struct PeerCase {
    id: &'static str,
    rows: Vec<Value>,
}

impl PeerCase {
    fn new(id: &'static str) -> Self {
        Self { id, rows: vec![] }
    }

    fn request(&mut self, operation: Value, reads: Value) {
        let mut op = vec![json!("peers")];
        op.extend(operation.as_array().unwrap().iter().cloned());
        push(&mut self.rows, self.id, json!(op), reads, json!([]));
    }

    fn tx(&mut self, actions: Value, reads: Value) {
        let mut operation = vec![json!("tx")];
        operation.extend(actions.as_array().unwrap().iter().cloned());
        self.request(json!(operation), reads);
    }

    fn events(&mut self, events: Value) {
        self.request(json!(["events"]), events);
    }

    fn restart(&mut self) {
        push(
            &mut self.rows,
            self.id,
            json!(["restart"]),
            json!([]),
            json!([]),
        );
    }

    fn check(self) {
        check(self.rows);
    }
}

#[test]
fn peer_storage_and_reverse_association_views() {
    let mut case = PeerCase::new("PEERS01");
    let secret = 12_884_901_895_i64;
    let large = 42_949_673_165_i64;
    case.tx(
        json!([
            ["get", 1],
            ["put", 1, "Maya", null, null, false],
            ["put", 2, "Haru", null, null, false],
            ["put", large, "Channel ♦", null, 2, false],
            ["get", large],
            ["reject", large, "discarded", null, null, false],
            ["reject", 404, "never inserted", null, null, false],
            ["get", 404],
            ["get", large]
        ]),
        json!([
            null,
            [large, "Channel ♦", null, 2, false],
            null,
            [large, "Channel ♦", null, 2, false]
        ]),
    );
    case.request(json!(["watch", "associated", 1, 2, 1]), json!([{}]));
    case.tx(
        json!([["put", 3, "Unwatched association", 999, null, false]]),
        json!([]),
    );
    case.events(json!([]));
    case.tx(
        json!([
            ["put", secret, "Secret one", 1, null, true],
            ["put", 7, "Other namespace", 1, 2, false],
            ["get", secret],
            ["get", 7]
        ]),
        json!([
            [secret, "Secret one", 1, null, true],
            [7, "Other namespace", 1, 2, false]
        ]),
    );
    case.events(json!([{"1": [7, secret]}]));
    case.tx(
        json!([["associated", 1], ["associated", 2], ["associated", 999]]),
        json!([[7, secret], [], [3]]),
    );
    case.tx(
        json!([
            ["put", secret, "Secret renamed", 1, null, true],
            ["put", 7, "Other namespace", 1, 2, false]
        ]),
        json!([]),
    );
    case.events(json!([]));
    case.tx(
        json!([
            ["put", secret, "Secret moved", 2, null, true],
            ["put", 7, "Detached", null, 2, false]
        ]),
        json!([]),
    );
    case.events(json!([{"2": [secret]}]));
    case.restart();
    case.request(
        json!(["watch", "associated", 1, 2, 999]),
        json!([{"2": [secret], "999": [3]}]),
    );
    case.tx(
        json!([
            ["get", large],
            ["get", secret],
            ["get", 7],
            ["associated", 1],
            ["associated", 2],
            ["associated", 999]
        ]),
        json!([
            [large, "Channel ♦", null, 2, false],
            [secret, "Secret moved", 2, null, true],
            [7, "Detached", null, 2, false],
            [],
            [secret],
            [3]
        ]),
    );
    case.check();
}

#[test]
fn contacts_membership_search_and_projection() {
    let mut case = PeerCase::new("PEERS02");
    case.request(json!(["watch", "contactIds"]), json!([[0, []]]));
    case.tx(
        json!([
            ["put", 1, "Alicia Apple", null, null, false],
            ["put", 2, "Alice Zebra", null, null, false],
            ["put", 3, "Alison Cherry", null, null, false],
            ["presence", 2, 42, false],
            ["contacts", 2, 1, 1],
            ["contactCount", 5],
            ["contactIds"],
            ["isContact", 1],
            ["isContact", 3]
        ]),
        json!([[5, [1, 2]], true, false]),
    );
    case.events(json!([[5, [1, 2]]]));
    case.tx(json!([["contacts", 1, 2], ["contactCount", 5]]), json!([]));
    case.events(json!([]));
    case.tx(json!([["contacts", 1, 2], ["contactCount", 9]]), json!([]));
    case.events(json!([[9, [1, 2]]]));
    case.request(json!(["searchContacts", "ALI"]), json!([[2, 1], {"2": 42}]));
    case.request(json!(["searchContacts", "zeb"]), json!([[2], {"2": 42}]));
    case.request(json!(["searchContacts", "cherry"]), json!([[], {}]));

    let account = json!([1, "Alicia Apple", null, null, false]);
    case.request(
        json!(["watch", "contacts", 1, true]),
        json!([[[2], {"2": 42}, account]]),
    );
    case.tx(json!([["presence", 3, 17, false]]), json!([]));
    case.events(json!([]));
    case.tx(json!([["contacts", 1, 3]]), json!([]));
    case.events(json!([[[3], {"3": 17}, account]]));
    case.request(json!(["searchContacts", "zeb"]), json!([[], {}]));
    case.request(
        json!(["watch", "contacts", null, false]),
        json!([[[1, 3], {}, null]]),
    );
    case.tx(json!([["adjustPresence", 3, 1]]), json!([]));
    case.events(json!([]));

    case.request(json!(["watch", "isContact", 3]), json!([true]));
    case.tx(json!([["contacts", 3]]), json!([]));
    case.events(json!([]));
    case.tx(json!([["contacts", 1, 2]]), json!([]));
    case.events(json!([false]));
    case.tx(
        json!([["put", 2, "Daria Plum", null, null, false]]),
        json!([]),
    );
    case.request(json!(["searchContacts", "ali"]), json!([[1], {}]));
    case.request(json!(["searchContacts", "plu"]), json!([[2], {"2": 42}]));
    case.restart();
    case.request(json!(["watch", "contactIds"]), json!([[9, [1, 2]]]));
    case.request(json!(["searchContacts", "plu"]), json!([[2], {"2": 42}]));
    case.tx(json!([["contacts"], ["contactCount", 0]]), json!([]));
    case.events(json!([[0, []]]));
    case.check();
}

#[test]
fn peer_view_tracks_cached_peers_and_inherits_contact_status() {
    let mut case = PeerCase::new("PEERS03");
    case.tx(
        json!([
            ["put", 1, "Person", null, null, false],
            ["put", 2, "Secret", 1, 3, true],
            ["put", 3, "Container", null, null, false],
            ["put", 4, "Former member", null, null, false],
            ["put", 5, "New member", null, null, false],
            ["presence", 1, 10, false],
            ["presence", 4, 40, false],
            ["contacts", 1]
        ]),
        json!([]),
    );
    case.request(
        json!(["watch", "peer", 2]),
        json!([{
            "peers": {"1": "Person", "2": "Secret", "3": "Container"},
            "presences": {"1": 10}, "contact": true, "cached": null,
            "associatedCached": {}
        }]),
    );
    case.tx(
        json!([
            ["cached", 1],
            ["cache", 1, [4, 4, 999], [3, 0, 23]],
            ["cached", 1]
        ]),
        json!([null, [[4, 999], [3, 0, 23]]]),
    );
    case.events(json!([{
        "peers": {"1": "Person", "2": "Secret", "3": "Container", "4": "Former member"},
        "presences": {"1": 10, "4": 40}, "contact": true,
        "cached": [[4, 999], [3, 0, 23]],
        "associatedCached": {"1": [[4, 999], [3, 0, 23]]}
    }]));
    case.tx(
        json!([["cache", 1, [999, 4], [3, 0, 23]], ["presence", 1, 8, true]]),
        json!([]),
    );
    case.events(json!([]));
    let final_snapshot = json!({
        "peers": {"1": "Person renamed", "2": "Secret", "3": "Container", "5": "New member"},
        "presences": {"1": 10, "5": 51}, "contact": false,
        "cached": [[5], null], "associatedCached": {"1": [[5], null]}
    });
    case.tx(
        json!([
            ["put", 1, "Person renamed", null, null, false],
            ["cache", 1, [5], null],
            ["presence", 5, 51, false],
            ["contacts"]
        ]),
        json!([]),
    );
    case.events(json!([final_snapshot]));
    case.request(
        json!(["watch", "basic", 2]),
        json!([[[2, "Secret", 1, 3, true], false, null]]),
    );
    case.tx(json!([["contacts", 1]]), json!([]));
    case.events(json!([]));
    case.tx(json!([["contacts", 2]]), json!([]));
    case.events(json!([[[2, "Secret", 1, 3, true], true, null]]));
    case.request(json!(["watch", "cached", 1]), json!([[[5], null]]));
    case.tx(
        json!([["cache", 1, null, null], ["cached", 1]]),
        json!([[[5], null]]),
    );
    case.events(json!([]));
    case.tx(json!([["cache", 1, [], null]]), json!([]));
    case.events(json!([[[], null]]));
    case.restart();
    case.request(json!(["watch", "cached", 1]), json!([[[], null]]));
    case.request(json!(["watch", "cached", 99]), json!([null]));
    case.check();
}

#[test]
fn presence_merges_and_view_filtering() {
    let mut case = PeerCase::new("PEERS04");
    case.request(json!(["watch", "multiple", 1, 2, 2]), json!([[{}, {}]]));
    case.tx(
        json!([
            ["adjustPresence", 1, 9],
            ["readPresence", 1],
            ["put", 1, "One", null, null, false],
            ["put", 3, "Outside", null, null, false],
            ["presence", 1, 10, true],
            ["presence", 2, 20, true],
            ["presence", 3, 30, true],
            ["readPresence", 1]
        ]),
        json!([null, 10]),
    );
    case.events(json!([[{"1": "One"}, {"1": 10, "2": 20}]]));
    case.tx(
        json!([
            ["presence", 1, 8, true],
            ["presence", 2, 20, false],
            ["adjustPresence", 2, 0],
            ["adjustPresence", 3, 1]
        ]),
        json!([]),
    );
    case.events(json!([]));
    case.tx(
        json!([
            ["put", 2, "Two", null, null, false],
            ["presence", 1, 8, false],
            ["adjustPresence", 1, 5],
            ["readPresence", 1]
        ]),
        json!([13]),
    );
    case.events(json!([[{"1": "One", "2": "Two"}, {"1": 13, "2": 20}]]));
    case.request(
        json!(["watch", "presence", 1, 2]),
        json!([{"1": 13, "2": 20}]),
    );
    case.tx(
        json!([
            ["put", 2, "Two renamed", null, null, false],
            ["adjustPresence", 3, 1]
        ]),
        json!([]),
    );
    case.events(json!([]));
    case.tx(json!([["adjustPresence", 2, -7]]), json!([]));
    case.events(json!([{"1": 13, "2": 13}]));
    case.request(json!(["unwatch"]), json!([]));
    case.tx(json!([["adjustPresence", 2, -1]]), json!([]));
    case.events(json!([]));
    case.restart();
    case.request(
        json!(["watch", "multiple", 1, 2, 3, 99]),
        json!([[{"1": "One", "2": "Two renamed", "3": "Outside"}, {"1": 13, "2": 12, "3": 32}]]),
    );
    case.check();
}

#[test]
fn notification_settings_pending_precedence_and_behavior_index() {
    let mut case = PeerCase::new("PEERS05");
    case.tx(
        json!([
            ["put", 1, "Person", null, null, false],
            ["put", 2, "Secret", 1, null, true],
            ["put", 3, "Related", 1, null, false],
            ["readSettings", 1]
        ]),
        json!([[null, null]]),
    );
    case.request(json!(["watch", "settings", 1, 2, 3]), json!([{}]));
    case.tx(
        json!([
            ["currentSettings", 1, 5, 50],
            ["currentSettings", 2, 8, null],
            ["currentSettings", 3, 6, 90],
            ["readSettings", 1],
            ["readSettings", 2]
        ]),
        json!([[[5, 50], null], [[8, null], null]]),
    );
    case.events(json!([{"1": [5, 50], "2": [5, 50], "3": [6, 90]}]));
    case.tx(
        json!([
            ["pendingSettings", 1, 11],
            ["readSettings", 1],
            ["dueSettings", 49],
            ["dueSettings", 50],
            ["dueSettings", 90],
            ["allSettings"]
        ]),
        json!([
            [[11, null], [11, null]],
            {},
            {"1": [5, 50]},
            {"1": [5, 50], "3": [6, 90]},
            {"1": [11, null], "2": [8, null], "3": [6, 90]}
        ]),
    );
    case.events(json!([{"1": [11, null], "2": [11, null], "3": [6, 90]}]));
    case.tx(
        json!([["currentSettings", 1, 5, 50], ["pendingSettings", 1, 11]]),
        json!([]),
    );
    case.events(json!([]));
    case.request(json!(["watch", "pending"]), json!([{"1": [11, null]}]));
    case.tx(
        json!([
            ["currentSettings", 1, 7, 70],
            ["readSettings", 1],
            ["dueSettings", 50]
        ]),
        json!([[[11, null], [11, null]], {}]),
    );
    case.events(json!([]));
    case.tx(json!([["pendingSettings", 2, 12]]), json!([]));
    case.events(json!([{"1": [11, null], "2": [12, null]}]));
    case.tx(
        json!([["pendingSettings", 1, null], ["readSettings", 1]]),
        json!([[[7, 70], null]]),
    );
    case.events(json!([{"2": [12, null]}]));
    case.restart();
    case.request(json!(["watch", "pending"]), json!([{"2": [12, null]}]));
    case.tx(
        json!([["allSettings"], ["readSettings", 2], ["dueSettings", 70]]),
        json!([
            {"1": [7, 70], "2": [12, null], "3": [6, 90]},
            [[12, null], [12, null]],
            {"1": [7, 70]}
        ]),
    );
    case.request(json!(["watch", "behavior"]), json!([70]));
    case.tx(json!([["currentSettings", 3, 6, 95]]), json!([]));
    case.events(json!([]));
    case.tx(json!([["currentSettings", 1, 5, null]]), json!([]));
    case.events(json!([95]));
    case.tx(json!([["resetSettings", 0]]), json!([]));
    case.events(json!([null]));
    case.tx(
        json!([["allSettings"], ["readSettings", 2], ["dueSettings", 95]]),
        json!([{"1": [0, null], "2": [0, null], "3": [0, null]}, [[0, null], null], {}]),
    );
    case.request(json!(["watch", "pending"]), json!([{}]));
    case.check();
}

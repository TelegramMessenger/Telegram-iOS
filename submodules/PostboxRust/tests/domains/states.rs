use super::*;

struct StateCase {
    id: &'static str,
    rows: Vec<Value>,
}

impl StateCase {
    fn new(id: &'static str) -> Self {
        Self { id, rows: vec![] }
    }

    fn request(&mut self, operation: Value, reads: Value) {
        let mut op = vec![json!("states")];
        op.extend(operation.as_array().unwrap().iter().cloned());
        push(&mut self.rows, self.id, json!(op), reads, json!([]));
    }

    fn tx(&mut self, actions: Value, reads: Value) {
        let mut op = vec![json!("tx")];
        op.extend(actions.as_array().unwrap().iter().cloned());
        self.request(json!(op), reads);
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
fn interface_state_tracks_peer_and_thread_scopes_and_embedded_changes() {
    let mut case = StateCase::new("STATES01");
    let topic = 4_294_967_311_i64;
    let original = json!([31, [1, 0, 25, 20], [[2, 0, 8], [1, 1, 7]], "00cafe"]);
    let edited = json!([31, [1, 0, 28, 23], [[1, 1, 9]], "1234"]);
    let new_timestamp = json!([35, null, [[1, 1, 9]], null]);
    let thread = json!([null, [1, 0, 10, 8], [], ""]);
    let other = json!([5, null, [], "ff"]);
    case.request(
        json!([
            "watch",
            ["interface", 1],
            [
                ["interface", 1, null],
                ["interface", 1, topic],
                ["setInterface", 2, null, other]
            ],
            [["setInterface", 1, null, original], ["interface", 1, null]],
            [["setInterface", 1, topic, thread], ["interface", 1, topic]],
            [["setInterface", 1, null, original]],
            [["setInterface", 1, null, edited], ["interface", 1, null]],
            [
                ["setInterface", 1, null, new_timestamp],
                ["interface", 1, topic]
            ],
            [
                ["setInterface", 1, null, null],
                ["interface", 1, null],
                ["interface", 2, null]
            ]
        ]),
        json!([
            [null],
            [[null, null], []],
            [[original], [original]],
            [[thread], []],
            [[], []],
            [[edited], []],
            [[thread], [new_timestamp]],
            [[null, other], [null]]
        ]),
    );
    case.tx(
        json!([
            ["setInterface", 2, topic, original],
            ["setInterface", 1, 0, new_timestamp],
            ["interface", 1, 0],
            ["interface", 1, null],
            ["interface", 2, topic]
        ]),
        json!([new_timestamp, null, original]),
    );
    case.restart();
    case.tx(
        json!([
            ["interface", 1, null],
            ["interface", 1, topic],
            ["interface", 1, 0],
            ["interface", 2, null],
            ["interface", 2, topic],
            ["setInterface", 1, topic, null],
            ["interface", 1, topic],
            ["interface", 2, topic]
        ]),
        json!([null, thread, new_timestamp, other, original, null, original]),
    );
    case.restart();
    case.tx(
        json!([
            ["interface", 1, topic],
            ["interface", 1, 0],
            ["interface", 2, topic]
        ]),
        json!([null, new_timestamp, original]),
    );
    case.check();
}

#[test]
fn legacy_peer_chat_states_replay_and_decode_after_reopen() {
    let mut case = StateCase::new("STATES02");
    let other = 4_294_967_297_i64;
    case.request(
        json!([
            "watch",
            ["chat", 1],
            [["chat", 1], ["setChat", other, "neighbor", 12]],
            [
                ["setChat", 1, "zero", 0],
                ["chat", 1],
                ["setChat", 1, "last", -5],
                ["chat", 1]
            ],
            [["chat", 1], ["chat", other]]
        ]),
        json!([
            [null],
            [[null], []],
            [[["zero", 0], ["last", -5]], [["last", -5]]],
            [[["last", -5], ["neighbor", 12]], []]
        ]),
    );
    case.restart();
    case.request(
        json!([
            "watch",
            ["chat", 1],
            [
                ["chat", other],
                ["setChat", 1, "restored 🚀", 99],
                ["chat", 1]
            ]
        ]),
        json!([
            [["last", -5]],
            [
                [["neighbor", 12], ["restored 🚀", 99]],
                [["restored 🚀", 99]]
            ]
        ]),
    );
    case.check();
}

#[test]
fn notice_namespaces_observation_and_clear() {
    let mut case = StateCase::new("STATES03");
    case.request(
        json!([
            "watch",
            ["notice", "0001", "ff"],
            [["setNotice", "0002", "ff", "aa"], ["notice", "0001", "ff"]],
            [
                ["setNotice", "0001", "ff", "00ff"],
                ["notice", "0001", "ff"]
            ],
            [["setNotice", "0001", "ff", "00ff"]],
            [["setNotice", "0001", "fe", "01"], ["allNotices"]],
            [
                ["setNotice", "0001", "ff", null],
                ["notice", "0001", "ff"],
                ["notice", "0002", "ff"]
            ],
            [["setNotice", "0001", "ff", null]],
            [["setNotice", "0001", "ff", "beef"]]
        ]),
        json!([
            [null],
            [[null], []],
            [["00ff"], ["00ff"]],
            [[], []],
            [[{"0001ff": "00ff", "0002ff": "aa"}], []],
            [[null, "aa"], [null]],
            [[], []],
            [[], ["beef"]]
        ]),
    );
    case.restart();
    case.request(
        json!(["watch", ["notice", "0001", "ff"]]),
        json!([["beef"]]),
    );
    case.tx(
        json!([
            ["allNotices"],
            ["clearNotices"],
            ["notice", "0001", "ff"],
            ["notice", "0002", "ff"],
            ["allNotices"]
        ]),
        json!([{"0001fe": "01", "0001ff": "beef", "0002ff": "aa"}, null, null, {}]),
    );
    case.restart();
    case.tx(
        json!([["allNotices"], ["notice", "0001", "fe"]]),
        json!([{}, null]),
    );
    case.check();
}

#[test]
fn database_keychain_entries_are_isolated_and_durable() {
    let mut case = StateCase::new("STATES04");
    case.tx(
        json!([
            ["keychain", "sample"],
            ["setKeychain", "sample", "00ff20"],
            ["setKeychain", "sample-2", "000002"],
            ["setKeychain", "α-key", "77"],
            ["keychain", "sample"],
            ["keychain", "sample-2"],
            ["keychain", "α-key"]
        ]),
        json!([null, "00ff20", "000002", "77"]),
    );
    case.request(json!(["getKeychain", "sample-2"]), json!(["000002"]));
    case.request(json!(["setKeychain", "sample", "04030201"]), json!([]));
    case.request(json!(["removeKeychain", "missing"]), json!([]));
    case.restart();
    case.tx(
        json!([
            ["keychain", "sample"],
            ["keychain", "sample-2"],
            ["keychain", "α-key"]
        ]),
        json!(["04030201", "000002", "77"]),
    );
    case.request(json!(["removeKeychain", "sample"]), json!([]));
    case.request(json!(["getKeychain", "sample"]), json!([null]));
    case.request(json!(["getKeychain", "sample-2"]), json!(["000002"]));
    case.restart();
    case.tx(
        json!([
            ["keychain", "sample"],
            ["keychain", "sample-2"],
            ["keychain", "α-key"]
        ]),
        json!([null, "000002", "77"]),
    );
    case.check();
}

#[test]
fn draft_views_preserve_stream_identity_and_stop_gating() {
    let mut case = StateCase::new("STATES05");
    case.tx(
        json!([
            ["peer", 1, "Chat"],
            ["peer", 2, "Author"],
            ["peer", 3, "Other"]
        ]),
        json!([]),
    );
    case.request(
        json!([
            "watch",
            ["draft", 1, null],
            [
                ["setDraft", 1, null, 7, 2, 100, "a", false],
                ["draft", 1, null]
            ],
            [["setDraft", 1, null, 7, 2, 101, "ab", false]],
            [["setDraft", 1, null, 8, 2, 102, "new", false]],
            [["setDraft", 1, 50, 9, 3, 104, "topic", false]],
            [
                ["setDraft", 1, null, 8, 2, 105, "done", true],
                ["draft", 1, null]
            ],
            [
                ["finishDraft", 1, null, 8, 105],
                ["finishDraft", 1, null, 8, 103],
                ["draftFinished", 1, null, 8, 104],
                ["draftFinished", 1, null, 8, 105],
                ["draftFinished", 1, null, 8, 106],
                ["draftFinished", 1, null, 7, 104],
                ["draftFinished", 1, 50, 8, 105]
            ]
        ]),
        json!([
            [null],
            [
                [[7, 1, 2, 100, "a", false]],
                [[[1, 1, 2_147_433_640], 1, 100_000, null, 2, 100, "a", true]]
            ],
            [
                [],
                [[[1, 1, 2_147_433_640], 1, 200_001, null, 2, 101, "ab", true]]
            ],
            [
                [],
                [[[1, 1, 2_147_433_639], 2, 100_000, null, 2, 102, "new", true]]
            ],
            [[], []],
            [
                [[8, 2, 2, 105, "done", true]],
                [[
                    [1, 1, 2_147_433_639],
                    2,
                    200_001,
                    null,
                    2,
                    105,
                    "done",
                    true
                ]]
            ],
            [[true, true, false, false, false], []]
        ]),
    );
    case.request(
        json!(["watch", ["draft", 1, 50]]),
        json!([[[[1, 1, 2_147_433_638], 3, 100_000, 50, 3, 104, "topic", true]]]),
    );
    case.request(
        json!([
            "watch",
            ["allDrafts"],
            [["setDraft", 1, 50, 9, 3, 106, "topic update", false]],
            [["setDraft", 1, null, 10, 2, 107, "active again", false]],
            [["setDraft", 1, 50, 9, 3, 108, "topic finished", true]],
            [["setDraft", 1, 50, null], ["draft", 1, 50]],
            [["setDraft", 3, null, 11, 2, 109, "another peer", false]],
            [["setDraft", 1, null, null], ["draft", 1, null]]
        ]),
        json!([
            [[[1, 50]]],
            [[], []],
            [[], [[[1, null], [1, 50]]]],
            [[], [[[1, null]]]],
            [[null], []],
            [[], [[[1, null], [3, null]]]],
            [[null], [[[3, null]]]]
        ]),
    );
    case.restart();
    case.request(json!(["watch", ["allDrafts"]]), json!([[[]]]));
    case.tx(
        json!([
            ["draft", 3, null],
            ["draftFinished", 1, null, 8, 105],
            ["setDraft", 3, null, 12, 2, 110, "after reopen", false],
            ["draft", 3, null]
        ]),
        json!([null, false, [12, 6, 2, 110, "after reopen", false]]),
    );
    case.check();
}

#[test]
fn thread_pin_order_and_combined_state_are_independent_per_peer() {
    let mut case = StateCase::new("STATES06");
    let topic = 4_294_967_311_i64;
    let old_boundary = json!([12, topic, 7]);
    let new_boundary = json!([15, 20, 1]);
    case.tx(
        json!([
            ["threadPins", 1],
            ["threadState", 1],
            ["setThreadPins", 1, [topic, 20, 10]],
            ["setThreadPins", 2, [30, 10]],
            ["setThreadState", 1, "00ff01", old_boundary],
            ["setThreadState", 2, "a1", null],
            ["threadPins", 1],
            ["threadPins", 2],
            ["threadState", 1],
            ["threadState", 2]
        ]),
        json!([
            [],
            null,
            [topic, 20, 10],
            [30, 10],
            ["00ff01", old_boundary],
            ["a1", null]
        ]),
    );
    case.restart();
    case.tx(
        json!([
            ["threadState", 1],
            ["threadState", 2],
            ["threadPins", 1],
            ["setThreadPins", 1, [10, topic]],
            ["setThreadPins", 2, []],
            ["setThreadState", 1, "11", new_boundary],
            ["setThreadState", 2, null, null],
            ["threadPins", 1],
            ["threadPins", 2],
            ["threadState", 1],
            ["threadState", 2]
        ]),
        json!([
            ["00ff01", old_boundary],
            ["a1", null],
            [topic, 20, 10],
            [10, topic],
            [],
            ["11", new_boundary],
            null
        ]),
    );
    case.restart();
    case.tx(
        json!([
            ["threadPins", 1],
            ["threadPins", 2],
            ["threadState", 1],
            ["threadState", 2]
        ]),
        json!([[10, topic], [], ["11", new_boundary], null]),
    );
    case.check();
}

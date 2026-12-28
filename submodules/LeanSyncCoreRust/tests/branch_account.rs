mod common;

use serde_json::{json, Value};

fn probe(cases: &[Value]) -> Vec<Vec<Value>> {
    let inputs: Vec<_> = cases.iter().map(Value::to_string).collect();
    let args: Vec<_> = inputs.iter().map(String::as_str).collect();
    common::run("Branchaccount", &args)
        .iter()
        .map(|line| serde_json::from_str(line).expect("account trace"))
        .collect()
}

fn state(pts: u64, qts: u64, date: u64, seq: u64) -> Value {
    json!({"pts":pts,"qts":qts,"date":date,"seq":seq})
}

fn account(pts: u64, date: u64) -> Value {
    state(pts, 0, date, 1)
}

fn request(basis: &Value, limit: Option<u64>) -> Value {
    json!({"getDifference":{"state":basis,"ptsTotalLimit":limit}})
}

const PEER: [u64; 2] = [0, 201];

fn receive() -> Value {
    json!({"mutate":{"m":{"receive":{"chat":{"user":{"id":201}},"fromUser":null}}}})
}

fn message_rows(ids: impl IntoIterator<Item = u64>) -> Value {
    json!(ids
        .into_iter()
        .map(|id| json!([id, [0, 201], 1000 + id, null]))
        .collect::<Vec<_>>())
}

#[derive(Clone, Copy)]
struct Host {
    perform: &'static str,
    deliver: &'static str,
    answer: &'static str,
    launch: &'static str,
}

const APP: Host = Host {
    perform: "perform",
    deliver: "deliver",
    answer: "answer",
    launch: "launch",
};
const EXT: Host = Host {
    perform: "extPerform",
    deliver: "extDeliver",
    answer: "extAnswer",
    launch: "extLaunch",
};

#[derive(Default)]
struct History(Vec<Value>);

impl History {
    fn at(&mut self, name: &str, index: u64) -> usize {
        self.push(json!({(name):{"i":index}}))
    }

    fn zero(&mut self, name: &str) -> usize {
        self.at(name, 0)
    }

    fn action(&mut self, name: &str) -> usize {
        self.push(json!(name))
    }

    fn push(&mut self, value: Value) -> usize {
        self.0.push(value);
        self.0.len()
    }

    fn sent(&mut self, host: Host) -> usize {
        self.zero(host.perform);
        self.zero(host.deliver);
        self.zero(host.perform)
    }

    fn planned(&mut self, host: Host) -> usize {
        self.zero(host.answer);
        self.zero(host.deliver)
    }

    fn collect(&mut self, host: Host) -> usize {
        self.zero(host.perform);
        self.zero(host.deliver)
    }

    fn value(self, slice: u64, limit: Option<u64>) -> Value {
        json!({"history":{"input":{"slice":slice,"limit":limit,"moves":self.0}}})
    }
}

#[test]
fn extension_overtakes_the_apps_staged_batch_commit() {
    let (cases, positions): (Vec<_>, Vec<_>) = [true, false]
        .into_iter()
        .map(|extension_first| {
            let mut h = History::default();
            h.action(APP.launch);
            h.sent(APP);
            h.planned(APP);
            h.collect(APP);
            h.collect(APP);
            h.zero(APP.perform);
            h.push(receive());
            h.zero("deliverPush");
            h.zero(APP.perform);
            h.zero("fire");
            let staged_batch = h.zero(APP.deliver);
            h.push(receive());
            h.action(EXT.launch);
            h.sent(EXT);
            let staged_extension = h.planned(EXT);
            let (winner, loser) = if extension_first {
                (EXT, APP)
            } else {
                (APP, EXT)
            };
            let written = h.zero(winner.perform);
            let rejected = h.zero(loser.perform);
            let settled = h.zero(winner.deliver);
            let restarted = h.zero(loser.deliver);
            if extension_first {
                h.zero(APP.perform);
            }
            let reread = h.sent(loser);
            (
                h.value(5, None),
                [
                    staged_batch,
                    staged_extension,
                    written,
                    rejected,
                    settled,
                    restarted,
                    reread,
                ],
            )
        })
        .unzip();

    let baseline = account(1, 1000);
    let first = account(2, 1000);
    let second = account(3, 1000);
    for (index, (rows, positions)) in probe(&cases).iter().zip(positions).enumerate() {
        let [batch, extension, written, rejected, settled, restarted, reread] =
            positions.map(|i| &rows[i]);
        let extension_first = index == 0;
        assert_eq!(
            batch["effects"][0],
            json!(["commit",5,{"guard":{"state":{"s":baseline}},"merges":[{}],"messages":[],
                "origin":0,"source":[{}],"state":first,"updates":[[0,{}]],"updatesDate":null}])
        );
        assert_eq!(extension["app"]["queue"], batch["app"]["queue"]);
        assert_eq!(extension["extEffects"][0][0], "commit");
        assert_eq!(extension["extEffects"][0][1], 2);
        assert_eq!(
            extension["extEffects"][0][2]["guard"],
            json!({"state":{"s":baseline}})
        );
        assert_eq!(extension["extEffects"][0][2]["state"], second);
        assert_eq!(
            extension["extEffects"][0][2]["messages"],
            json!([[PEER, 1, 1001, null, {}], [PEER, 2, 1002, null, {}]])
        );
        assert_eq!(extension["state"], baseline);
        assert_eq!(extension["messages"], json!([]));

        let (basis, messages, winner, loser, token, next, expected_rejections) = if extension_first
        {
            (&second, message_rows([2, 1]), "ext", "app", 5, 6, 1)
        } else {
            (&first, message_rows([1]), "app", "ext", 2, 3, 0)
        };
        let loser_prefix = if extension_first { "" } else { "ext" };
        let winner_prefix = if extension_first { "ext" } else { "" };
        let key = |prefix: &str, suffix: &str| {
            if prefix.is_empty() {
                suffix.to_owned()
            } else {
                format!("{prefix}{}{}", suffix[..1].to_uppercase(), &suffix[1..])
            }
        };
        for row in [written, rejected, settled, restarted, reread] {
            assert_eq!(row["state"], *basis);
            assert_eq!(row["messages"], messages);
            assert_eq!(row["holes"], json!([]));
        }
        assert_eq!(written[winner]["state"], baseline);
        assert_eq!(
            written[key(winner_prefix, "inbox")][0][2],
            json!(["applied", {}, false])
        );
        assert_eq!(
            rejected[key(loser_prefix, "inbox")],
            json!([["committed", token, ["rejected", basis]]])
        );
        assert_eq!(rejected["rejections"], expected_rejections);
        assert_eq!(settled[winner]["state"], *basis);
        assert_eq!(
            settled[key(winner_prefix, "effects")],
            if extension_first {
                json!([["status", "idle"]])
            } else {
                json!([["dispatch", 6, [{}]]])
            }
        );
        let effects = if extension_first {
            json!([["status", "catchingUp"], ["read", next]])
        } else {
            json!([["read", next]])
        };
        assert_eq!(restarted[key(loser_prefix, "effects")], effects);
        assert_eq!(
            restarted[loser]["queue"],
            json!([[["poll", []], ["read", next]]])
        );
        assert_eq!(restarted[loser]["state"], *basis);
        assert_eq!(restarted[loser]["resets"], 0);
        assert_eq!(
            reread[key(loser_prefix, "requests")],
            json!([[next + 1, request(basis, None)]])
        );
    }
}

#[test]
fn stale_difference_slice_restarts_with_only_committed_events() {
    let width_and_order = (1..=3).flat_map(|width| [(width, true), (width, false)]);
    let (cases, positions): (Vec<_>, Vec<_>) = width_and_order
        .clone()
        .map(|(width, extension_first)| {
            let mut h = History::default();
            for _ in 0..2 * width + 1 {
                h.push(receive());
            }
            h.action(APP.launch);
            h.sent(APP);
            h.planned(APP);
            let first = h.collect(APP);
            h.sent(APP);
            let staged_app = h.planned(APP);
            h.action("addBarrier");
            h.action("addPrebuilt");
            h.action("addCustom");
            h.action(EXT.launch);
            h.sent(EXT);
            let staged_ext = h.planned(EXT);
            let (winner, loser) = if extension_first {
                (EXT, APP)
            } else {
                (APP, EXT)
            };
            h.zero(winner.perform);
            let rejected = h.zero(loser.perform);
            let restarted = h.zero(loser.deliver);
            h.zero(winner.deliver);
            let reread = h.sent(loser);
            h.planned(loser);
            let final_write = h.collect(loser);
            let (chain, tail) = if extension_first {
                let chain = h.collect(APP);
                h.zero(APP.perform);
                let tail = [
                    h.collect(APP),
                    h.collect(APP),
                    h.collect(APP),
                    h.collect(APP),
                    h.collect(APP),
                    h.zero(APP.perform),
                ];
                (chain, Some(tail))
            } else {
                (final_write, None)
            };
            (
                h.value(width, None),
                (
                    [
                        first,
                        staged_app,
                        staged_ext,
                        rejected,
                        restarted,
                        reread,
                        final_write,
                        chain,
                    ],
                    tail,
                ),
            )
        })
        .unzip();

    for ((rows, (positions, tail)), (width, extension_first)) in
        probe(&cases).iter().zip(positions).zip(width_and_order)
    {
        let [first, staged_app, staged_ext, rejected, restarted, reread, final_write, chain] =
            positions.map(|i| &rows[i]);
        let total = 2 * width + 1;
        let basis = account(1 + width, 1000 + total);
        let observed = account(1 + 2 * width, 1000 + total);
        let final_state = account(1 + total, 1000 + total);

        assert_eq!(first["state"], basis);
        assert_eq!(first["messages"], message_rows((1..=width).rev()));
        assert_eq!(
            first["app"]["queue"],
            json!([[["poll", [{}]], ["read", 3]]])
        );
        for (row, field, token) in [(staged_app, "effects", 5), (staged_ext, "extEffects", 2)] {
            let commit = &row[field][0];
            assert_eq!(commit[0], "commit");
            assert_eq!(commit[1], token);
            assert_eq!(commit[2]["guard"], json!({"state":{"s":basis}}));
            assert_eq!(commit[2]["state"], observed);
            let expected: Vec<_> = (width + 1..=2 * width)
                .map(|id| json!([PEER, id, 1000 + id, null, {}]))
                .collect();
            assert_eq!(commit[2]["messages"], json!(expected));
        }
        assert_eq!(rejected["messages"], message_rows((1..=2 * width).rev()));
        assert_eq!(rejected["state"], observed);
        assert_eq!(rejected["rejections"], u64::from(extension_first));
        assert_eq!(final_write["messages"], message_rows((1..=total).rev()));
        assert_eq!(final_write["state"], final_state);
        if extension_first {
            assert_eq!(
                rejected["inbox"],
                json!([["committed", 5, ["rejected", observed]]])
            );
            assert_eq!(restarted["effects"], json!([["read", 6]]));
            assert_eq!(
                restarted["app"]["queue"],
                json!([
                    [["poll", []], ["read", 6]],
                    [["barrier", [0], []], null],
                    [["prebuilt", {}], null],
                    [["dispatch", [{}]], null],
                    [["custom", 1], null]
                ])
            );
            assert_eq!(restarted["app"]["state"], observed);
            assert_eq!(restarted["app"]["resets"], 0);
            assert_eq!(reread["requests"], json!([[7, request(&observed, None)]]));
            assert_eq!(final_write["effects"], json!([["end", 9, [{}]]]));
            assert_eq!(
                chain["effects"],
                json!([["status", "idle"], ["dispatch", 10, [{}]]])
            );
            assert_eq!(
                chain["app"]["queue"],
                json!([
                    [["dispatch", [{}]], ["dispatch", 10]],
                    [["barrier", [0], []], null],
                    [["prebuilt", {}], null],
                    [["dispatch", [{}]], null],
                    [["custom", 1], null]
                ])
            );
            let tail = tail.unwrap().map(|i| &rows[i]);
            for (row, effects) in tail.iter().zip([
                json!([["prebuilt", 11, {}]]),
                json!([["dispatch", 12, [{}]]]),
                json!([["custom", 13, 1]]),
                json!([["probe", 14]]),
                json!([["passed", [0], []]]),
                json!([]),
            ]) {
                assert_eq!(row["effects"], effects);
                assert_eq!(row["state"], final_state);
                assert_eq!(row["messages"], message_rows((1..=total).rev()));
            }
            assert_eq!(tail[5]["app"]["queue"], json!([]));
            assert_eq!(tail[5]["inbox"], json!([]));
        } else {
            assert_eq!(
                rejected["extInbox"],
                json!([["committed", 2, ["rejected", observed]]])
            );
            assert_eq!(restarted["extEffects"], json!([["read", 3]]));
            assert_eq!(
                restarted["ext"]["queue"],
                json!([[["poll", []], ["read", 3]]])
            );
            assert_eq!(restarted["ext"]["state"], observed);
            assert_eq!(
                reread["extRequests"],
                json!([[4, request(&observed, None)]])
            );
            assert_eq!(final_write["extEffects"], json!([["status", "idle"]]));
            assert_eq!(final_write["ext"]["queue"], json!([]));
            assert_eq!(
                final_write["app"]["queue"][0],
                json!([["poll", [{}, {}]], ["read", 6]])
            );
        }
    }
}

#[test]
fn reset_reply_uses_the_store_at_write_time() {
    let (cases, positions): (Vec<_>, Vec<_>) = [true, false]
        .into_iter()
        .map(|extension_first| {
            let mut h = History::default();
            h.action(APP.launch);
            h.sent(APP);
            h.push(receive());
            h.push(receive());
            h.action(EXT.launch);
            h.sent(EXT);
            h.planned(EXT);
            h.collect(EXT);
            h.zero(EXT.perform);
            h.action("extKill");
            h.push(receive());
            let wait = h.planned(APP);
            h.zero(APP.perform);
            h.zero("fire");
            h.zero(APP.deliver);
            h.zero(APP.perform);
            let reset_answer = h.zero("answerAccountReset");
            h.action("addBarrier");
            h.action("addPrebuilt");
            h.push(receive());
            h.action(EXT.launch);
            h.sent(EXT);
            let staged = h.planned(EXT);
            let (reset, extension) = if extension_first {
                let extension = h.zero(EXT.perform);
                let reset = h.zero("commitAccountReset");
                (reset, extension)
            } else {
                let reset = h.zero("commitAccountReset");
                let extension = h.zero(EXT.perform);
                (reset, extension)
            };
            let resume = h.zero(APP.deliver);
            let ext_resume = h.zero(EXT.deliver);
            let sent = h.sent(APP);
            (
                h.value(8, Some(2)),
                [
                    wait,
                    reset_answer,
                    staged,
                    reset,
                    extension,
                    resume,
                    ext_resume,
                    sent,
                ],
            )
        })
        .unzip();

    for (index, (rows, positions)) in probe(&cases).iter().zip(positions).enumerate() {
        let [wait, answer, staged, reset, extension, resume, ext_resume, sent] =
            positions.map(|i| &rows[i]);
        let extension_first = index == 0;
        let prior = account(3, 1000);
        let extension_state = account(5, 1000);
        assert_eq!(wait["effects"], json!([["waitReset", 2, 1]]));
        assert_eq!(wait["state"], prior);
        assert_eq!(answer["resetAnswers"], json!([[3, 4, [[PEER, 3, true]]]]));
        assert_eq!(answer["messages"], message_rows([2, 1]));
        assert_eq!(staged["state"], prior);
        assert_eq!(
            staged["extEffects"][0][2]["guard"],
            json!({"state":{"s":prior}})
        );
        assert_eq!(staged["extEffects"][0][2]["state"], extension_state);
        let (current, holes, messages, ext_result, extension_effect) = if extension_first {
            (
                extension_state,
                json!([[PEER, 5]]),
                message_rows([3, 4, 2, 1]),
                json!(["applied", {}, false]),
                json!([["status", "idle"]]),
            )
        } else {
            let current = account(4, 1000);
            (
                current.clone(),
                json!([[PEER, 3]]),
                message_rows([3, 2, 1]),
                json!(["rejected", current]),
                json!([["read", 3]]),
            )
        };
        for row in [reset, resume, ext_resume, sent] {
            assert_eq!(row["state"], current);
            assert_eq!(row["holes"], holes);
            assert_eq!(row["messages"], messages);
            assert_eq!(row["rejections"], 0);
        }
        assert_eq!(reset["resetAnswers"], json!([]));
        assert_eq!(reset["inbox"], json!([["resetDone", 3, current]]));
        assert_eq!(reset["app"]["state"], account(1, 1000));
        assert_eq!(extension["extInbox"], json!([["committed", 2, ext_result]]));
        assert_eq!(resume["effects"], json!([["read", 4]]));
        assert_eq!(
            resume["app"]["queue"],
            json!([
                [["poll", []], ["read", 4]],
                [["barrier", [0], []], null],
                [["prebuilt", {}], null]
            ])
        );
        assert_eq!(resume["app"]["state"], current);
        assert_eq!(resume["app"]["resets"], 1);
        assert_eq!(ext_resume["extEffects"], extension_effect);
        assert_eq!(ext_resume["ext"]["state"], current);
        assert_eq!(sent["requests"], json!([[5, request(&current, Some(2))]]));
    }
}

fn input(kind: &str, fields: Value) -> Value {
    json!({(kind):fields})
}

fn callback(kind: &str, token: u64, fields: Value) -> Value {
    let mut arguments = fields.as_object().expect("callback arguments").clone();
    arguments.insert("token".into(), json!({"n":token}));
    input(kind, Value::Object(arguments))
}

fn read(token: u64, state: &Value, limit: Option<u64>) -> Value {
    callback("read", token, json!({"state":state,"limit":limit}))
}

fn answer(token: u64, slice: bool, state: &Value, handle: u64, ids: &[u64]) -> Value {
    callback(
        "difference",
        token,
        json!({"slice":slice,"state":state,"handle":handle,"ids":ids}),
    )
}

fn applied(token: u64, event: Option<u64>, forces_poll: bool) -> Value {
    callback(
        "applied",
        token,
        json!({"event":event,"forcesPoll":forces_poll}),
    )
}

fn direct(extension: bool, inputs: Vec<Value>) -> Value {
    json!({"direct":{"input":{"extension":extension,"inputs":inputs}}})
}

fn quiet(before: &Value, after: &Value) {
    assert_eq!(after["effects"], json!([]));
    assert_eq!(after["core"], before["core"]);
}

#[test]
fn mixed_restart_preserves_the_right_state_and_events() {
    let basis = state(10, 2, 1150, 9);
    let slice = state(11, 3, 1160, 10);
    let stale = state(12, 4, 1170, 11);
    let other = state(11, 14, 1180, 19);
    let replacements = [Some(other.clone()), Some(Value::Null), None];
    let cases: Vec<_> = replacements
        .iter()
        .map(|replacement| {
            let rejected = replacement.as_ref().map_or_else(
                || callback("discarded", 5, json!({})),
                |found| callback("rejected", 5, json!({"state":found})),
            );
            let observed = replacement.as_ref().unwrap_or(&slice);
            let observed_at_read = if observed.is_null() { &other } else { observed };
            direct(
                false,
                vec![
                    json!("launch"),
                    read(0, &basis, Some(80)),
                    answer(1, true, &slice, 101, &[51]),
                    applied(2, Some(501), false),
                    read(3, &slice, Some(80)),
                    answer(4, false, &stale, 102, &[52]),
                    input("custom", json!({"id":900})),
                    input("barrier", json!({"id":21})),
                    input("prebuilt", json!({"handle":71})),
                    input("barrier", json!({"id":22})),
                    input(
                        "push",
                        json!({"pts":12,"count":1,"id":82,"merge":83,"source":84}),
                    ),
                    callback("rejected", 4, json!({"state":other})),
                    callback("resetDone", 5, json!({"state":other})),
                    rejected,
                    applied(5, Some(502), true),
                    read(6, observed_at_read, Some(32)),
                    callback("empty", 7, json!({"date":1200,"seq":25,"handle":103})),
                    applied(8, None, false),
                    input("channelsEnded", json!({"events":503})),
                    callback("ended", 9, json!({"taken":true})),
                    callback("dispatched", 10, json!({"incoming":700})),
                    callback("discarded", 11, json!({})),
                    callback("dispatched", 12, json!({"incoming":701})),
                    callback("customDone", 13, json!({})),
                    input("cancelBarrier", json!({"id":21})),
                    callback("probed", 14, json!({})),
                ],
            )
        })
        .collect();
    for (rows, replacement) in probe(&cases).iter().zip(replacements) {
        assert_eq!(
            rows[3]["core"]["queue"],
            json!([[["poll", [501]], ["read", 3]]])
        );
        assert_eq!(
            rows[5]["core"]["queue"],
            json!([[["poll", [501]], ["difference", 5, false, [501], stale]]])
        );
        assert_eq!(
            rows[10]["core"]["queue"],
            json!([
                [["poll", [501]], ["difference", 5, false, [501], stale]],
                [["custom", 900], null],
                [["barrier", [21, 22], []], null],
                [["prebuilt", 71], null],
                [["batch", 1, [84]], null]
            ])
        );
        quiet(&rows[10], &rows[11]);
        quiet(&rows[11], &rows[12]);
        let projection = replacement.as_ref().unwrap_or(&slice);
        assert_eq!(rows[13]["core"]["state"], *projection);
        assert_eq!(rows[13]["effects"], json!([["read", 6]]));
        assert_eq!(
            rows[13]["core"]["queue"],
            json!([
                [["poll", []], ["read", 6]],
                [["barrier", [21, 22], []], null],
                [["prebuilt", 71], null],
                [["dispatch", [501]], null],
                [["custom", 900], null]
            ])
        );
        quiet(&rows[13], &rows[14]);
        let read_state = if projection.is_null() {
            &other
        } else {
            projection
        };
        assert_eq!(
            rows[15]["effects"],
            json!([["send", 7, request(read_state, Some(32))]])
        );
        assert_eq!(rows[17]["effects"], json!([["end", 9, []]]));
        assert_eq!(rows[18]["core"]["channels"], json!(["endedEarly", 503]));
        assert_eq!(rows[18]["effects"], json!([]));
        assert_eq!(
            rows[19]["effects"],
            json!([["status", "idle"], ["dispatch", 10, [503]]])
        );
        assert_eq!(rows[19]["core"]["channels"], json!(["none"]));
        assert_eq!(rows[20]["effects"], json!([["prebuilt", 11, 71]]));
        assert_eq!(rows[21]["effects"], json!([["dispatch", 12, [501]]]));
        assert_eq!(rows[22]["effects"], json!([["custom", 13, 900]]));
        assert_eq!(rows[23]["effects"], json!([["probe", 14]]));
        assert_eq!(
            rows[24]["core"]["queue"],
            json!([[["barrier", [22], [700, 701]], ["probe", 14]]])
        );
        assert_eq!(rows[25]["effects"], json!([["passed", [22], [700, 701]]]));
        assert_eq!(rows[25]["core"]["queue"], json!([]));
    }
}

#[test]
fn extension_matches_tokens_and_keeps_only_its_permitted_state() {
    let basis = state(30, 4, 1500, 8);
    let slice_answer = state(31, 7, 1510, 9);
    let slice_written = state(31, 7, 1500, 8);
    let final_answer = state(32, 8, 1513, 10);
    let final_written = state(32, 8, 1500, 8);
    let found = state(31, 18, 1600, 11);
    let cases: Vec<_> = ["discarded", "rejected", "applied"]
        .into_iter()
        .map(|outcome| {
            let finish = match outcome {
                "discarded" => callback(outcome, 5, json!({})),
                "rejected" => callback(outcome, 5, json!({"state":found})),
                _ => applied(5, Some(402), true),
            };
            direct(
                true,
                vec![
                    json!("launch"),
                    read(1, &found, Some(30)),
                    callback("long", 0, json!({"pts":120})),
                    applied(0, Some(444), false),
                    read(0, &basis, Some(41)),
                    read(1, &found, None),
                    callback("long", 0, json!({"pts":120})),
                    answer(1, true, &slice_answer, 51, &[201]),
                    applied(3, Some(777), true),
                    applied(2, Some(401), true),
                    read(3, &slice_written, None),
                    answer(4, false, &final_answer, 52, &[202]),
                    input("prebuilt", json!({"handle":78})),
                    finish,
                    applied(5, Some(403), false),
                ],
            )
        })
        .collect();

    for (index, rows) in probe(&cases).iter().enumerate() {
        for before in [0, 1, 2, 4, 5, 7, 13] {
            quiet(&rows[before], &rows[before + 1]);
        }
        assert_eq!(
            rows[4]["effects"],
            json!([["send", 1, request(&basis, Some(41))]])
        );
        for (row, token, guard, expected) in [
            (&rows[7], 2, &basis, &slice_written),
            (&rows[11], 5, &slice_written, &final_written),
        ] {
            assert_eq!(row["effects"][0][0], "commit");
            assert_eq!(row["effects"][0][1], token);
            assert_eq!(row["effects"][0][2]["guard"], json!({"state":{"s":guard}}));
            assert_eq!(row["effects"][0][2]["state"], *expected);
            assert_eq!(row["core"]["state"], *guard);
        }
        assert_eq!(rows[9]["effects"], json!([["read", 3]]));
        assert_eq!(rows[9]["core"]["state"], slice_written);
        assert_eq!(
            rows[9]["core"]["queue"],
            json!([[["poll", []], ["read", 3]]])
        );

        let settled = &rows[13];
        assert_eq!(settled["core"]["resets"], 0);
        match index {
            0 | 1 => {
                assert_eq!(settled["effects"], json!([["read", 6]]));
                assert_eq!(settled["core"]["status"], "catchingUp");
                assert_eq!(
                    &settled["core"]["state"],
                    if index == 0 { &slice_written } else { &found }
                );
                assert_eq!(
                    settled["core"]["queue"],
                    json!([[["poll", []], ["read", 6]], [["prebuilt", 78], null]])
                );
            }
            _ => {
                assert_eq!(
                    settled["effects"],
                    json!([["status", "idle"], ["prebuilt", 6, 78]])
                );
                assert_eq!(settled["core"]["state"], final_written);
                assert_eq!(settled["core"]["status"], "idle");
                assert_eq!(
                    settled["core"]["queue"],
                    json!([[["prebuilt", 78], ["prebuilt", 6]]])
                );
            }
        }
    }
}

#[test]
fn extension_terminal_answers_and_prebuilt_fallback_keep_distinct_effects() {
    let basis = state(40, 4, 1800, 7);
    let found = state(40, 8, 1800, 7);
    let (cases, follow): (Vec<_>, Vec<_>) = [
        ("too long", callback("long", 1, json!({"pts":90}))),
        (
            "duplicate",
            callback(
                "fail",
                1,
                json!({"error":{"definite":{"code":406,"description":"AUTH_KEY_DUPLICATED"}}}),
            ),
        ),
        (
            "wrong code",
            callback(
                "fail",
                1,
                json!({"error":{"definite":{"code":407,"description":"AUTH_KEY_DUPLICATED"}}}),
            ),
        ),
        (
            "wrong text",
            callback(
                "fail",
                1,
                json!({"error":{"definite":{"code":406,"description":"AUTH_KEY_DUPLICATED "}}}),
            ),
        ),
    ]
    .into_iter()
    .map(|(label, stop)| {
        let retry = label.starts_with("wrong");
        let mut schedule = vec![
            json!("launch"),
            read(0, &basis, Some(62)),
            input("prebuilt", json!({"handle":610})),
            stop,
        ];
        if retry {
            schedule.extend([
                callback("timer", 2, json!({})),
                callback("long", 3, json!({"pts":91})),
            ]);
        }
        let token = if retry { 4 } else { 2 };
        schedule.extend([
            callback("rejected", token, json!({"state":found})),
            input("prebuilt", json!({"handle":611})),
            applied(token + 1, Some(690), true),
            callback("dispatched", token + 2, json!({"incoming":null})),
        ]);
        (direct(true, schedule), (label, token))
    })
    .unzip();

    for (rows, (label, token)) in probe(&cases).iter().zip(follow) {
        let terminal = if token == 4 {
            assert_eq!(rows[3]["effects"], json!([["timer", 2, 200]]), "{label}");
            assert_eq!(
                rows[3]["core"]["queue"],
                json!([
                    [["poll", []], ["retry", 2, request(&basis, Some(62)), 1]],
                    [["prebuilt", 610], null]
                ]),
                "{label}"
            );
            assert_eq!(
                rows[4]["effects"],
                json!([["send", 3, request(&basis, Some(62))]])
            );
            5
        } else {
            3
        };
        assert_eq!(
            rows[terminal]["effects"],
            json!([["status", "idle"], ["prebuilt", token, 610]]),
            "{label}"
        );
        assert_eq!(rows[terminal]["core"]["state"], basis);
        assert_eq!(rows[terminal + 1]["effects"], json!([]));
        assert_eq!(rows[terminal + 1]["core"]["state"], found);
        assert_eq!(rows[terminal + 1]["core"]["queue"], json!([]));
        assert_eq!(
            rows[terminal + 2]["effects"],
            json!([["prebuilt", token + 1, 611]])
        );
        assert_eq!(
            rows[terminal + 3]["effects"],
            json!([["dispatch", token + 2, [690]]])
        );
        assert_eq!(rows[terminal + 4]["core"]["queue"], json!([]));
        assert_eq!(rows[terminal + 4]["effects"], json!([]));
    }

    let none = direct(
        true,
        vec![
            json!("launch"),
            input("store", json!({"state":basis})),
            read(0, &Value::Null, Some(62)),
        ],
    );
    let rows = &probe(&[none])[0];
    assert_eq!(rows[1]["core"]["state"], basis);
    assert_eq!(rows[2]["effects"], json!([["status", "idle"]]));
    assert_eq!(rows[2]["core"]["state"], Value::Null);
    assert_eq!(rows[2]["core"]["queue"], json!([]));
    assert_eq!(rows[2]["core"]["next"], 1);
}

#[test]
fn coordinator_early_late_and_declined_end_preserve_event_order() {
    let basis = state(50, 9, 2100, 7);
    let final_state = state(51, 10, 2105, 9);
    let prefix = vec![
        json!("launch"),
        read(0, &basis, None),
        answer(1, false, &final_state, 19, &[71]),
        applied(2, Some(81), false),
        input("barrier", json!({"id":31})),
    ];
    let (cases, paths): (Vec<_>, Vec<_>) = ["early none", "late some", "declined"]
        .into_iter()
        .map(|order| {
            let mut schedule = prefix.clone();
            let channels = |events: Option<u64>| input("channelsEnded", json!({"events":events}));
            let end = |taken| callback("ended", 3, json!({"taken":taken}));
            match order {
                "early none" => schedule.extend([channels(None), end(true)]),
                "late some" => schedule.extend([end(true), channels(Some(82))]),
                _ => schedule.extend([end(false), channels(Some(82))]),
            }
            schedule.push(callback("dispatched", 4, json!({"incoming":90})));
            let first_probe = if order == "late some" {
                schedule.push(callback("dispatched", 5, json!({"incoming":91})));
                6
            } else {
                5
            };
            schedule.extend([
                input("custom", json!({"id":93})),
                callback("probed", first_probe, json!({})),
                callback("customDone", first_probe + 1, json!({})),
                callback("probed", first_probe + 2, json!({})),
            ]);
            (direct(false, schedule), (order, first_probe))
        })
        .unzip();

    for (rows, (order, first_probe)) in probe(&cases).iter().zip(paths) {
        assert_eq!(rows[3]["effects"], json!([["end", 3, [81]]]));
        assert_eq!(rows[3]["core"]["state"], final_state);
        match order {
            "early none" => {
                assert_eq!(rows[5]["effects"], json!([]));
                assert_eq!(rows[5]["core"]["channels"], json!(["endedEarly", null]));
                assert_eq!(
                    rows[6]["effects"],
                    json!([["status", "idle"], ["dispatch", 4, [81]]])
                );
            }
            "late some" => {
                assert_eq!(rows[5]["core"]["channels"], json!(["awaiting"]));
                assert_eq!(rows[5]["core"]["status"], "catchingUp");
                assert_eq!(rows[5]["effects"], json!([["dispatch", 4, [81]]]));
                assert_eq!(rows[6]["effects"], json!([["status", "idle"]]));
                assert_eq!(
                    rows[6]["core"]["queue"][1],
                    json!([["dispatch", [82]], null])
                );
                assert_eq!(rows[7]["effects"], json!([["dispatch", 5, [82]]]));
            }
            _ => {
                assert_eq!(
                    rows[5]["effects"],
                    json!([["status", "idle"], ["dispatch", 4, [81]]])
                );
                quiet(&rows[5], &rows[6]);
            }
        }
        assert_eq!(rows[6]["core"]["channels"], json!(["none"]));
        let probe_index = rows.len() - 5;
        let incoming = if order == "late some" {
            json!([90, 91])
        } else {
            json!([90])
        };
        assert_eq!(
            rows[probe_index]["effects"],
            json!([["probe", first_probe]])
        );
        assert_eq!(
            rows[probe_index + 2]["effects"],
            json!([["custom", first_probe + 1, 93]])
        );
        assert_eq!(
            rows[probe_index + 2]["core"]["queue"],
            json!([
                [["custom", 93], ["custom", first_probe + 1]],
                [["barrier", [31], incoming], null]
            ])
        );
        assert_eq!(
            rows[probe_index + 3]["effects"],
            json!([["probe", first_probe + 2]])
        );
        assert_eq!(
            rows[probe_index + 4]["effects"],
            json!([["passed", [31], incoming]])
        );
        assert_eq!(rows[probe_index + 4]["core"]["queue"], json!([]));
    }
}

#[test]
fn finishing_with_retained_state_preserves_the_prior_queue() {
    let stored = state(55, 5, 1900, 3);
    let inputs = [false, true].into_iter().flat_map(|retain| {
        [vec![], vec![912, 913]]
            .into_iter()
            .map(move |events| (retain, events))
    });
    let cases: Vec<_> = inputs.clone().map(|(retain, events)| {
        json!({"finish":{"input":{"stored":stored,"events":events,"custom":901,"retain":retain}}})
    }).collect();
    for (rows, (retain, events)) in probe(&cases).iter().zip(inputs) {
        let before = json!({
            "state":stored,"next":1,"status":"catchingUp","resets":0,"channels":["none"],
            "queue":[[["custom",901],["custom",0]]]
        });
        let expected_prior = if retain { before.clone() } else { Value::Null };
        let mut queue = vec![json!([["custom", 901], ["custom", 0]])];
        if !events.is_empty() {
            queue.push(json!([["dispatch", events], null]));
        }
        assert_eq!(rows[0]["previous"], expected_prior);
        assert_eq!(
            rows[0]["core"],
            json!({
                "state":stored,"next":1,"status":"idle","resets":0,"channels":["none"],"queue":queue
            })
        );
        assert_eq!(rows[0]["effects"], json!([["status", "idle"]]));
    }
}

#[test]
fn stale_reset_writer_keeps_the_newer_tail_and_anchor() {
    const TOP_ID: u64 = 2_147_483_646;
    let cases: Vec<_> = [true, false]
        .into_iter()
        .map(|past| {
            json!({"resetWriter":{"input":{"view":{"anchor":4,"newest":4,"above":[4]},
            "top":3,"tops":[3],"past":past}}})
        })
        .collect();
    for (rows, past) in probe(&cases).iter().zip([true, false]) {
        let plan = &rows[0];
        assert_eq!(
            plan["holes"],
            json!([{"addHoleEverywhere":{"lo":1,"hi":TOP_ID}},"dropAnchor"])
        );
        assert_eq!(plan["close"], json!([]));
        if past {
            assert_eq!(plan["tops"], json!([{"storeRandom":{"ids":[3]}}]));
            assert_eq!(plan["tail"], json!([]));
            assert_eq!(plan["anchor"], json!([{"setAnchor":{"a":4}}]));
        } else {
            assert_eq!(plan["tops"], json!([{"storeUpper":{"ids":[3]}}]));
            assert_eq!(
                plan["tail"],
                json!([
                    {"deleteAsReceived":{"ids":[4]}},
                    {"closeRange":{"sp":{"custom":0,"tag":0,"thread":0},"lo":3,"hi":TOP_ID}}
                ])
            );
            assert_eq!(plan["anchor"], json!([{"setAnchor":{"a":3}}]));
        }
    }
}

mod common;

use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};
use std::sync::OnceLock;

const TOP: u64 = 2_147_483_646;
const TAGS: [u64; 13] = [1, 2, 4, 8, 16, 64, 128, 256, 512, 1024, 4096, 8192, 16384];

fn run(inputs: &[Value]) -> Vec<Value> {
    let inputs: Vec<_> = inputs.iter().map(Value::to_string).collect();
    let args: Vec<_> = inputs.iter().map(String::as_str).collect();
    common::run("Guardhistoryextra", &args)
        .iter()
        .map(|row| serde_json::from_str(row).unwrap())
        .collect()
}

fn arr(v: &Value) -> &[Value] {
    v.as_array().unwrap()
}
fn nat(v: &Value) -> u64 {
    v.as_u64().unwrap()
}
fn ids(v: &Value) -> Vec<u64> {
    arr(v).iter().map(nat).collect()
}
fn yes(v: &Value) -> bool {
    v.as_bool().unwrap()
}
fn covered(holes: &Value, i: u64) -> bool {
    arr(holes)
        .iter()
        .any(|h| nat(&h[0]) <= i && i <= nat(&h[1]))
}

fn lookup<'a>(rows: &'a Value, key: &Value) -> Option<&'a Value> {
    arr(rows)
        .iter()
        .find_map(|row| (&row[0] == key).then_some(&row[1]))
}

fn fields(mut object: Value, overrides: Value) -> Value {
    object
        .as_object_mut()
        .unwrap()
        .extend(overrides.as_object().unwrap().clone());
    object
}

fn chat(peer: u64, server: &[u64], reconciles: bool) -> Value {
    json!({"peer":peer,"server":server,"reconciles":reconciles,"forum":false,"next":null})
}
fn history(overrides: Value) -> Value {
    fields(
        json!({"stored":[],"holes":[[1,TOP]],"unverified":[],"synced":null,"behind":[],"spaceHoles":[],"marks":[]}),
        overrides,
    )
}
fn msg_space(thread: Option<u64>, tags: &[u64]) -> Value {
    json!({"thread":thread,"tags":tags,"custom":[]})
}
fn main_space() -> Value {
    json!([null, 0])
}
fn th(n: u64) -> Value {
    json!([n, 0])
}
fn tag(n: u64) -> Value {
    json!([null, n])
}
fn t(n: u64) -> Value {
    json!({"n":n})
}
fn op(k: &str, body: Value) -> Value {
    json!({k:body})
}
fn choice(k: &str, body: Value) -> Value {
    op("next", json!({"choice":op(k,body)}))
}
fn at(k: &str, index: u64) -> Value {
    choice(k, json!({"i":index}))
}
fn peer(k: &str, p: u64) -> Value {
    choice(k, json!({"peer":p}))
}
fn msg(k: &str, p: u64, id: u64) -> Value {
    choice(k, json!({"peer":p,"id":id}))
}
fn view(k: &str, p: u64, sp: Value) -> Value {
    choice(k, json!({"peer":p,"sp":sp}))
}
fn owed(p: u64, more: u64) -> Value {
    choice("deliverOwed", json!({"peer":p,"more":more}))
}
fn drain(limit: u64) -> Value {
    let candidates = json!([["unwant",false],["unlink",false],[{"deliverOwed":{"peer":0,"more":0}},true],
        [{"want":{"peer":0,"sp":main_space()}},true],[{"validate":{"peer":0,"sp":main_space()}},true],
        [{"deliver":{"i":0}},true],[{"perform":{"i":0}},true],[{"answer":{"i":0}},true],
        [{"confirmAnswer":{"i":0}},true],[{"fire":{"i":0}},true]]);
    op("drain", json!({"candidates":candidates,"limit":limit}))
}
fn world(moves: Vec<Value>, overrides: Value) -> Value {
    json!([
        "world",
        fields(
            json!({"chats":[chat(1,&[1,2,3,5,8],false),chat(2,&[2,4,6],true)],
        "stores":[],"nextId":10,"spaces":[],"launched":true,"viewing":[],"answered":[],
        "query":[],"trace":false,"session":false,"moves":moves}),
            overrides
        )
    ])
}
fn base_store(w: &Value, p: u64) -> &Value {
    lookup(&w["stores"], &json!(p)).unwrap()
}
fn snapshot(w: &Value) -> &Value {
    &w["final"]
}
fn ws(w: &Value, p: u64) -> &Value {
    base_store(snapshot(w), p)
}
fn hole_in<'a>(s: &'a Value, sp: &Value, full: &'a Value) -> &'a Value {
    if *sp == main_space() {
        &s["holes"]
    } else {
        lookup(&s["spaceHoles"], sp).unwrap_or(full)
    }
}

fn belongs(w: &Value, id: u64, sp: &Value) -> bool {
    if *sp == main_space() {
        return true;
    }
    let record = if let Some(rows) = w.get("spaces") {
        lookup(rows, &json!(id))
    } else {
        seed_memberships().get(&id)
    };
    let Some(m) = record else {
        return false;
    };
    assert!(arr(&m["custom"]).is_empty());
    let tagged = arr(&m["tags"]).contains(&sp[1]);
    if sp[0].is_null() {
        tagged
    } else {
        m["thread"] == sp[0] && (sp[1] == 0 || tagged)
    }
}

fn spaces(w: &Value) -> Vec<Value> {
    let threads: BTreeSet<_> = if let Some(rows) = w.get("spaces") {
        arr(rows)
            .iter()
            .filter_map(|row| row[1]["thread"].as_u64())
            .collect()
    } else {
        seed_memberships()
            .values()
            .filter_map(|row| row["thread"].as_u64())
            .collect()
    };
    let mut result = vec![main_space()];
    result.extend(TAGS.into_iter().map(tag));
    for n in threads {
        result.push(th(n));
        result.extend(TAGS.into_iter().map(|t| json!([n, t])));
    }
    result
}

fn missing_in(w: &Value, s: &Value, server: &[u64], sp: &Value, floor: u64) -> Vec<u64> {
    let full = json!([[1, TOP]]);
    let holes = hole_in(s, sp, &full);
    let stored = arr(&s["stored"]);
    server
        .iter()
        .copied()
        .filter(|&i| {
            i <= floor && belongs(w, i, sp) && !stored.contains(&json!(i)) && !covered(holes, i)
        })
        .collect()
}

fn newest(w: &Value, s: &Value, sp: &Value) -> u64 {
    ids(&s["stored"])
        .into_iter()
        .filter(|&i| belongs(w, i, sp))
        .max()
        .unwrap_or(0)
}

fn violations(frame: &Value) -> Vec<(u64, Value, u64)> {
    let w = &frame["world"];
    let spaces = spaces(w);
    let mut bad = Vec::new();
    for c in arr(&w["chats"]) {
        let peer = nat(&c["peer"]);
        let s = base_store(frame, peer);
        let server = ids(&c["server"]);
        for sp in &spaces {
            bad.extend(
                missing_in(w, s, &server, sp, newest(w, s, sp))
                    .into_iter()
                    .map(|id| (peer, sp.clone(), id)),
            );
        }
        bad.extend(
            ids(&s["stored"])
                .into_iter()
                .filter(|&id| {
                    !server.contains(&id)
                        && !covered(&s["holes"], id)
                        && !arr(&s["unverified"]).contains(&json!(id))
                })
                .map(|id| (peer, main_space(), id)),
        );
    }
    bad
}

fn opened() -> Vec<Value> {
    vec![view("viewOn", 1, main_space()), drain(300)]
}
fn viewed_incident() -> Vec<Value> {
    [
        opened(),
        vec![
            view("viewOff", 1, main_space()),
            peer("newMessage", 1),
            peer("missed", 1),
            peer("missed", 1),
            msg("foreignWrite", 1, 12),
        ],
    ]
    .concat()
}
fn too_long() -> Vec<Value> {
    [
        opened(),
        vec![
            view("viewOff", 1, main_space()),
            peer("newMessage", 1),
            peer("missed", 1),
            peer("missed", 1),
            peer("missed", 1),
            msg("foreignWrite", 1, 13),
            choice("tooLong", json!({"peer":1,"drop":[]})),
        ],
    ]
    .concat()
}

#[test]
fn resumed_history_closes_holes_and_preserves_owed_pushes() {
    let reopen = [
        too_long(),
        vec![view("viewOn", 1, main_space()), drain(600)],
    ]
    .concat();
    let push = |more| choice("newMessages", json!({"peer":1,"more":more}));
    let a = [opened(), vec![push(2)]].concat();
    let b = [
        opened(),
        vec![
            peer("missed", 1),
            peer("missed", 1),
            peer("missed", 1),
            owed(1, 2),
        ],
    ]
    .concat();
    let held = [viewed_incident(), vec![push(1)]].concat();
    let held_singles = [
        viewed_incident(),
        vec![peer("missed", 1), peer("missed", 1)],
    ]
    .concat();
    let thread = json!([[3, msg_space(Some(9), &[])], [5, msg_space(Some(9), &[])]]);
    let setup = json!({"spaces":thread,"query":[[1,th(9)]]});
    let linked = [
        opened(),
        vec![
            view("viewOff", 1, main_space()),
            peer("missed", 1),
            peer("missed", 1),
            peer("missed", 1),
            peer("missed", 1),
            peer("missed", 1),
            choice("link", json!({"peer":1,"sp":main_space(),"id":14})),
            at("perform", 0),
            at("answer", 0),
            at("deliver", 0),
            at("perform", 0),
        ],
    ]
    .concat();
    let rows = run(&[
        world(reopen, json!({})),
        world(a, json!({})),
        world(b, json!({})),
        world(held, json!({})),
        world(held_singles, json!({})),
        world(vec![], setup.clone()),
        world(opened(), setup),
        world(linked, json!({})),
    ]);
    assert!(violations(snapshot(&rows[0])).is_empty(), "202");
    assert_eq!(ws(&rows[0], 1)["holes"], json!([]), "203");
    assert_eq!(
        snapshot(&rows[1])["world"],
        snapshot(&rows[2])["world"],
        "555"
    );
    assert_eq!(ws(&rows[1], 1)["synced"], 12);
    assert_eq!(ws(&rows[3], 1)["behind"], json!([11, 12, 13, 14]), "557");
    assert_eq!(
        snapshot(&rows[3])["world"],
        snapshot(&rows[4])["world"],
        "557"
    );
    assert!(violations(snapshot(&rows[3])).is_empty(), "557");
    assert_eq!(
        snapshot(&rows[5])["queries"],
        json!([[[1, th(9)], [[1, TOP]]]]),
        "680"
    );
    for row in &rows[5..=6] {
        assert!(violations(snapshot(row)).is_empty(), "681");
    }
    let s = ws(&rows[7], 1);
    assert!(arr(&s["stored"]).contains(&json!(14)), "696");
    assert!(covered(&s["holes"], 10) && covered(&s["holes"], 11), "697");
    assert!(violations(snapshot(&rows[7])).is_empty(), "698");
}

fn entry_top() -> Value {
    json!({"key":{"peer":1,"thread":null,"space":0},"direction":{"range":{"start":TOP,"finish":1}},"count":2,
        "shape":{"aroundInfers":false,"sparseAround":false,"implicit":false,"reconciles":false,"validates":false,"occupied":false}})
}
fn page_top() -> Value {
    json!({"token":t(90),"gaps":0,"entry":entry_top(),"b":{"offsetId":TOP+1,"addOffset":0,"limit":2,"maxId":TOP+1,"minId":0,"lo":1,"hi":TOP},
        "ids":[7,8],"total":null,"offset":null,"next":9,"cands":null,"batch":[],"gone":null,"found":null,"newest":5})
}
fn raise_top() -> Value {
    op(
        "commit",
        json!({"token":t(91),"plan":{"entry":entry_top(),"content":t(90),"closed":[7,TOP],"gone":[]}}),
    )
}
fn raising_fixture(sp: Value, m: Value) -> Value {
    json!({"chats":[chat(1,&[1,2,3,4,5,6,7,8],false)],"nextId":9,"launched":false,
        "stores":[[1,history(json!({"stored":[1,2,3,4,5],"holes":[[6,TOP]],"synced":5,"behind":[6,7,8],"spaceHoles":[[sp,[]]]}))]],
        "spaces":[[4,m],[6,m],[9,m]],"answered":[page_top()],"query":[[1,sp]]})
}

#[test]
fn raised_top_spreads_main_holes_to_thread_and_tag_spaces() {
    let thread = raising_fixture(th(3), msg_space(Some(3), &[]));
    let tag = raising_fixture(tag(1), msg_space(None, &[1]));
    let raised = || vec![raise_top()];
    let raised_then = || vec![raise_top(), peer("missed", 1), msg("foreignWrite", 1, 9)];
    let rows = run(&[
        world(raised(), thread.clone()),
        world(raised_then(), thread),
        world(raised(), tag.clone()),
        world(raised_then(), tag),
    ]);
    assert_eq!(ws(&rows[0], 1)["synced"], 8, "710");
    assert!(covered(&snapshot(&rows[0])["queries"][0][1], 6), "711");
    assert!(violations(snapshot(&rows[1])).is_empty(), "712");
    assert!(covered(&snapshot(&rows[2])["queries"][0][1], 6), "713");
    assert!(violations(snapshot(&rows[3])).is_empty(), "714");
}

fn store(
    s: Value,
    threads: &[u64],
    spaces: Value,
    actions: Vec<Value>,
    queries: &[Value],
) -> Value {
    json!(["store",s,{"channel":true,"threads":threads,"customs":[],"msgs":[]},spaces,actions,queries])
}
fn host(k: &str, body: Value) -> Value {
    op("host", json!({"op":op(k,body)}))
}
fn long(server: &[u64], raise: bool) -> Value {
    op("tooLong", json!({"server":server,"raise":raise}))
}
fn hole_every(lo: u64, hi: u64) -> Value {
    host("holeEvery", json!({"lo":lo,"hi":hi}))
}
fn add_hole(thread: u64, tag: u64, lo: u64, hi: u64) -> Value {
    host(
        "addHole",
        json!({"thread":thread,"tag":tag,"custom":0,"lo":lo,"hi":hi}),
    )
}
fn set_anchor(n: u64) -> Value {
    host("setAnchor", json!({"set":true,"anchor":n}))
}

#[test]
fn host_equivalent_history_writes_preserve_holes_and_marks() {
    let fresh = history(json!({}));
    let kept = history(json!({"stored":[7]}));
    let anchored = history(json!({"stored":[1,2,3,4,5,6,8],"holes":[[7,7]],"synced":8,
        "spaceHoles":[[tag(1),[[7,7]]],[tag(2),[[7,7]]]]}));
    let marked = history(
        json!({"stored":[1,2,3,4],"holes":[],"synced":4,"marks":[[5,4]],
        "spaceHoles":[[th(5),[]],[tag(1),[]],[tag(2),[]]]}),
    );
    let raw = |s, threads, actions| store(s, threads, json!([]), actions, &[tag(1024), th(5)]);
    let previous = || {
        vec![
            host("upper", json!({"top":5})),
            host("random", json!({"id":3})),
            hole_every(1, 4),
            add_hole(0, 1024, 1, 4),
            set_anchor(5),
        ]
    };
    let older = vec![
        host("upper", json!({"top":6})),
        host("random", json!({"id":5})),
        set_anchor(8),
    ];
    let reset = |forum| op("reset", json!({"forum":forum}));
    let rows = run(&[
        raw(fresh.clone(), &[], vec![long(&[1, 2, 3, 5], true)]),
        raw(fresh, &[], previous()),
        raw(kept.clone(), &[], vec![long(&[1, 2, 3, 5], true)]),
        raw(kept, &[], previous()),
        raw(anchored.clone(), &[], vec![long(&[1, 2, 3, 4, 5, 6], true)]),
        raw(anchored, &[], older),
        raw(marked.clone(), &[5], vec![reset(true)]),
        raw(
            marked.clone(),
            &[5],
            vec![hole_every(1, TOP), add_hole(5, 0, 1, TOP)],
        ),
        raw(marked.clone(), &[5], vec![reset(false)]),
        raw(marked, &[5], vec![hole_every(1, TOP)]),
    ]);
    for (pair, line) in rows.chunks_exact(2).zip([627, 629, 634, 645, 646]) {
        assert_eq!(pair[0]["canonical"], pair[1]["canonical"], "guard {line}");
    }
    assert_eq!(rows[0]["store"]["synced"], 5);
    assert!(covered(&rows[0]["holesIn"][0], 4));
    assert!(arr(&rows[2]["store"]["stored"]).contains(&json!(7)));
    assert_eq!(rows[4]["store"]["synced"], 8);
    assert!(covered(&rows[6]["holesIn"][1], 4));
    assert!(!covered(&rows[8]["holesIn"][1], 4));
    assert!(covered(&rows[8]["holesIn"][1], 5));
}

#[test]
fn old_anchor_loses_the_unseen_message_and_custom_spaces_skip_validation() {
    let server = [1, 2, 3, 5, 8, 10, 11, 12, 13];
    let before =
        history(json!({"stored":[1,2,3,5,8,10,13],"holes":[],"synced":10,"behind":[11,12,13]}));
    let rows = run(&[
        json!(["customValidation", null, 1, 0]),
        json!(["customValidation", null, 1, 1024]),
        store(
            before.clone(),
            &[],
            json!([]),
            vec![op("oldTooLong", json!({"server":server,"anchor":13}))],
            &[],
        ),
        store(before, &[], json!([]), vec![long(&server, true)], &[]),
    ]);
    assert_eq!(rows[0][1], false, "164");
    assert_eq!(rows[1][1], false, "164");
    assert_eq!(rows[0][0][0], rows[1][0][0]);
    assert_eq!(rows[2]["store"]["holes"], json!([]), "214");
    let worlds = run(&rows[2..]
        .iter()
        .map(|r| {
            world(
                vec![],
                json!({"chats":[chat(1,&server,false)],
        "nextId":14,"stores":[[1,r["store"]]]}),
            )
        })
        .collect::<Vec<_>>());
    assert_eq!(
        violations(snapshot(&worlds[0])),
        vec![(1, main_space(), 11)],
        "215"
    );
    assert!(violations(snapshot(&worlds[1])).is_empty());
}

#[test]
fn thread_mark_survives_deletion_of_the_newest_fill() {
    let m = json!((6..=19)
        .chain([22])
        .map(|i| (i, msg_space(Some(5), &[])))
        .collect::<Vec<_>>());
    let base = history(json!({"stored":[1,2,3,4,5],"holes":[[6,TOP]]}));
    let fill = |ids: &[u64], lo| op("commitIn", json!({"sp":th(5),"page":ids,"closed":[lo,TOP]}));
    let f2 = vec![fill(&[11, 12], 11)];
    let f1 = [
        f2.clone(),
        vec![
            op("replaceStored", json!({"stored":[1,2,3,4,5]})),
            fill(&[6, 7], 6),
        ],
    ]
    .concat();
    let later = [
        f1.clone(),
        vec![
            long(&[1, 2, 3, 4, 5, 6, 7, 10, 20, 21], false),
            op("deliver", json!({"ids":[22]})),
        ],
    ]
    .concat();
    let rows =
        run(&[f2, f1, later].map(|moves| store(base.clone(), &[5], m.clone(), moves, &[th(5)])));
    assert_eq!(
        lookup(&rows[0]["store"]["marks"], &json!(5)),
        Some(&json!(12)),
        "785"
    );
    assert!(covered(&rows[0]["holesIn"][0], 10), "785");
    assert!(covered(&rows[1]["holesIn"][0], 10), "788");
    let w = json!({"spaces":m});
    let s = &rows[2]["store"];
    assert!(
        missing_in(
            &w,
            s,
            &[1, 2, 3, 4, 5, 6, 7, 10, 20, 21, 22],
            &th(5),
            newest(&w, s, &th(5))
        )
        .is_empty(),
        "790"
    );
    assert!(arr(&s["stored"]).contains(&json!(22)));
}

#[test]
fn covered_history_ids_count_the_union_of_ranges() {
    let input = [
        json!(["uncovered", [[3, 5], [1, 2], [4, 9], [12, 12]], 1, 12]),
        json!(["uncovered", [], 1, 12]),
        json!(["uncovered", [[2, 4], [2, 4]], 1, 12]),
    ];
    for (r, count) in run(&input).iter().zip([10, 0, 3]) {
        assert_eq!((1..=12).filter(|&i| !covered(r, i)).count(), count, "909");
    }
}

fn anchor(s: &Value) -> u64 {
    s["synced"].as_u64().unwrap_or(0)
}
fn proven(w: &Value, s: &Value, sp: &Value) -> u64 {
    let mark = if sp[1] == 0 && !sp[0].is_null() {
        lookup(&s["marks"], &sp[0]).map(nat).unwrap_or(0)
    } else {
        0
    };
    newest(w, s, sp).max(anchor(s)).max(mark)
}

fn space_errors(frame: &Value) -> Vec<(u64, Value, u64)> {
    let w = &frame["world"];
    let full = json!([[1, TOP]]);
    let known = spaces(w);
    let mut errors = Vec::new();
    for c in arr(&w["chats"]) {
        let p = nat(&c["peer"]);
        let s = base_store(frame, p);
        let server = ids(&c["server"]);
        for mark in arr(&s["marks"]) {
            let n = nat(&mark[1]);
            if n >= nat(&w["nextId"])
                || (n != 0 && server.contains(&n) && !arr(&s["stored"]).contains(&mark[1]))
            {
                errors.push((p, th(nat(&mark[0])), n));
            }
        }
        for sp in &known[1..] {
            let bound = proven(w, s, sp);
            let stricter = yes(&c["reconciles"]) && s["synced"].is_null();
            errors.extend(
                server
                    .iter()
                    .filter(|&&i| {
                        belongs(w, i, sp)
                            && !arr(&s["stored"]).contains(&json!(i))
                            && !covered(hole_in(s, sp, &full), i)
                            && (i <= bound || (stricter && !arr(&s["behind"]).contains(&json!(i))))
                    })
                    .map(|&i| (p, sp.clone(), i)),
            );
        }
    }
    errors
}

fn safe_shape(entry: &Value) -> bool {
    let count = nat(&entry["count"]);
    if yes(&entry["shape"]["implicit"]) || count == 0 {
        return false;
    }
    if let Some(r) = entry["direction"].get("range") {
        let lo = nat(&r["start"]);
        let hi = nat(&r["finish"]);
        lo >= 1
            && if lo <= hi {
                hi <= TOP
            } else {
                hi == 1 && lo <= TOP
            }
    } else {
        (2..=100).contains(&count)
    }
}

fn local_invariants(frame: &Value) {
    let w = &frame["world"];
    assert_eq!(violations(frame), vec![]);
    assert_eq!(space_errors(frame), vec![]);
    let next = nat(&w["nextId"]);
    for c in arr(&w["chats"]) {
        let s = base_store(frame, nat(&c["peer"]));
        let a = anchor(s);
        let server = ids(&c["server"]);
        let saved = ids(&s["stored"]);
        let checked = ids(&s["unverified"]);
        let owed = ids(&s["behind"]);
        let hole = |i| covered(&s["holes"], i);
        let excepted = |i| hole(i) || checked.contains(&i) || owed.contains(&i);
        for &i in &server {
            assert!(excepted(i) || saved.contains(&i));
            assert!(a < i || saved.contains(&i) || hole(i));
            assert!(s["synced"].is_null() || i <= a || saved.contains(&i) || owed.contains(&i));
        }
        for &i in &saved {
            assert!(excepted(i) || server.contains(&i));
            assert!(s["synced"].is_null() || server.contains(&i) || checked.contains(&i) || i <= a);
            if yes(&c["reconciles"]) && !server.contains(&i) {
                assert!(hole(i));
                assert!(!s["synced"].is_null() || owed.iter().all(|b| i < *b));
            }
        }
        assert!(checked.iter().all(|i| saved.contains(i)));
        assert!(owed.windows(2).all(|p| p[0] < p[1]));
        assert!(a < next);
        if !s["synced"].is_null() && server.contains(&a) && owed.contains(&a) {
            assert!(saved.contains(&a));
        }
        for &b in &owed {
            assert!(b < next && b <= TOP);
            assert!(
                !server.contains(&b)
                    || saved.contains(&b)
                    || hole(b)
                    || saved.iter().all(|&i| i < b)
            );
            assert!(server
                .iter()
                .all(|&i| i <= b || saved.contains(&i) || owed.contains(&i)));
        }
    }
    assert!(arr(&w["sentNewest"]).iter().all(|q| nat(&q[1]) < next));
    for (r, ob) in arr(&w["answered"]).iter().zip(arr(&frame["records"])) {
        let p = &r["entry"]["key"]["peer"];
        let c = arr(&w["chats"]).iter().find(|c| c["peer"] == *p).unwrap();
        let s = base_store(frame, nat(p));
        assert!(nat(&r["newest"]) < nat(&r["next"]));
        if r["gaps"] == w["gaps"] || (s["synced"].is_null() && !yes(&c["reconciles"])) {
            for i in arr(&c["server"]) {
                assert!(
                    nat(i) < nat(&r["next"])
                        || arr(&s["stored"]).contains(i)
                        || arr(&s["behind"]).contains(i)
                );
            }
        }
        if safe_shape(&r["entry"]) && r["b"] == ob[1] {
            assert!(ids(&r["ids"])
                .iter()
                .all(|&i| nat(&ob[0][0]) <= i && i <= nat(&ob[0][1])));
        }
    }
}

fn hole_count(holes: &Value) -> u64 {
    let mut ranges: Vec<_> = arr(holes)
        .iter()
        .map(|h| (nat(&h[0]), nat(&h[1])))
        .filter(|&(lo, hi)| lo <= hi)
        .collect();
    ranges.sort_unstable();
    let mut end = None;
    let mut count = 0;
    for (lo, hi) in ranges {
        let start = end.map_or(lo, |last: u64| lo.max(last + 1));
        count += (hi + 1).saturating_sub(start);
        end = Some(end.map_or(hi, |last| last.max(hi)));
    }
    count
}

fn measure(frame: &Value) -> (usize, usize, usize, u64, u64) {
    let w = &frame["world"];
    let stale = arr(&w["requests"])
        .iter()
        .filter(|r| r[1][1][1] != w["gaps"])
        .count()
        + arr(&w["answered"])
            .iter()
            .filter(|r| r["gaps"] != w["gaps"])
            .count();
    let chats = arr(&w["chats"]);
    let owed = chats
        .iter()
        .filter(|c| !arr(&base_store(frame, nat(&c["peer"]))["behind"]).is_empty())
        .count();
    let missing = chats
        .iter()
        .map(|c| {
            arr(&c["server"])
                .iter()
                .filter(|i| !arr(&base_store(frame, nat(&c["peer"]))["stored"]).contains(i))
                .count()
        })
        .sum();
    let full = json!([[1, TOP]]);
    let views = arr(&w["viewing"]);
    let distance = views
        .iter()
        .map(|v| nat(&w["nextId"]).saturating_sub(anchor(base_store(frame, nat(&v[0])))))
        .sum();
    let holes = views
        .iter()
        .map(|v| hole_count(hole_in(base_store(frame, nat(&v[0])), &v[1], &full)))
        .sum();
    (stale, owed, missing, distance, holes)
}

fn progress_commit(frame: &Value, choice: &Value) -> bool {
    let w = &frame["world"];
    let Some(act) = choice.get("perform") else {
        return false;
    };
    let Some(c) = w["effects"][nat(&act["i"]) as usize].get("commit") else {
        return false;
    };
    let p = &c["plan"];
    let Some((r, bounds)) = arr(&w["answered"])
        .iter()
        .zip(arr(&frame["records"]))
        .find(|(r, _)| r["token"] == p["content"])
    else {
        return false;
    };
    let e = &r["entry"];
    let k = &e["key"];
    let peer = &k["peer"];
    let sp = json!([k["thread"], k["space"]]);
    let s = base_store(frame, nat(peer));
    let (lo, hi) = (nat(&p["closed"][0]), nat(&p["closed"][1]));
    let full = json!([[1, TOP]]);
    if !arr(&w["viewing"]).contains(&json!([peer, sp]))
        || yes(&e["shape"]["validates"])
        || nat(&r["newest"]) != proven(w, s, &sp)
        || !arr(hole_in(s, &sp, &full)).iter().any(|h| {
            let (a, b) = (nat(&h[0]), nat(&h[1]));
            a <= b && a <= hi && lo <= b
        })
        || !safe_shape(e)
        || r["b"] != bounds[1]
        || nat(&bounds[0][0]) > lo
        || hi > nat(&bounds[0][1])
        || lo > hi
    {
        return false;
    }
    let confirms = yes(&arr(&w["chats"])
        .iter()
        .find(|c| c["peer"] == *peer)
        .unwrap()["reconciles"]);
    if r["gaps"] != w["gaps"] {
        !confirms && hi < nat(&r["next"]) && ids(&r["ids"]).iter().all(|&i| lo <= i)
    } else if confirms {
        hi <= TOP + 1
            && r["cands"].as_array().is_some_and(|cs| {
                cs.iter().all(|i| {
                    !(lo..=hi).contains(&nat(i))
                        || (arr(&r["batch"]).contains(i) && !r["gone"].is_null())
                })
            })
    } else {
        hi <= TOP + 1 && ids(&r["ids"]).iter().all(|&i| lo <= i)
    }
}

#[test]
fn history_safety_checks_resolve_space_gaps_and_bound_quiescence() {
    let spaces = json!([[3, msg_space(Some(9), &[])], [5, msg_space(Some(9), &[])]]);
    let hidden = |holes: Value| {
        world(
            vec![],
            json!({"spaces":spaces,
        "stores":[[1,history(json!({"stored":[5],"spaceHoles":[[th(9),holes]]}))]]}),
        )
    };
    let wanted = || {
        vec![
            view("viewOn", 1, main_space()),
            view("want", 1, main_space()),
            at("deliver", 0),
            at("perform", 0),
            at("answer", 0),
        ]
    };
    let passed = [
        vec![peer("missed", 1); 4],
        wanted(),
        vec![
            at("deliver", 0),
            at("perform", 0),
            view("viewOff", 1, main_space()),
            msg("delete", 1, 12),
            msg("delete", 1, 13),
            owed(1, 0),
        ],
    ]
    .concat();
    let after = [
        passed.clone(),
        vec![
            peer("newMessage", 1),
            peer("missed", 1),
            msg("foreignWrite", 1, 15),
        ],
    ]
    .concat();
    let kept = [
        wanted(),
        vec![
            peer("missed", 1),
            peer("missed", 1),
            msg("foreignWrite", 1, 11),
            at("deliver", 0),
            at("perform", 0),
            drain(600),
        ],
    ]
    .concat();
    let rows = run(&[
        world(vec![], json!({"spaces":spaces})),
        hidden(json!([])),
        hidden(json!([[1, 4]])),
        world(passed, json!({})),
        world(after, json!({})),
        world(kept, json!({"trace":true})),
    ]);
    assert!(space_errors(snapshot(&rows[0])).is_empty(), "881");
    assert_eq!(space_errors(snapshot(&rows[1])), vec![(1, th(9), 3)], "881");
    assert!(space_errors(snapshot(&rows[2])).is_empty(), "881");
    for row in &rows[3..5] {
        local_invariants(snapshot(row));
    }
    let drained = arr(&rows[5]["drained"]);
    assert!(!drained.is_empty() && drained.len() < 600, "957");
    let mut progressed = 0;
    for row in drained {
        let before = measure(&row[1]);
        let after = measure(&row[2]);
        if progress_commit(&row[1], &row[0]) {
            assert!(after < before, "957 {}", row[0]);
            progressed += 1;
        } else {
            assert!(after <= before, "957 {}", row[0]);
        }
    }
    assert!(progressed > 0);
}

fn session_spaces() -> Value {
    json!((0..90)
        .filter_map(|i| {
            let thread = if i % 2 == 0 {
                Some(5)
            } else if i % 3 == 0 {
                Some(7)
            } else {
                None
            };
            let mut tags = Vec::new();
            if i % 2 == 1 {
                tags.push(1);
            }
            if i % 3 == 0 {
                tags.push(2);
            }
            (thread.is_some() || !tags.is_empty()).then(|| (i, msg_space(thread, &tags)))
        })
        .collect::<Vec<_>>())
}
fn session_views() -> Vec<Value> {
    [1, 2]
        .into_iter()
        .flat_map(|p| [main_space(), tag(1), tag(2), th(5), th(7)].map(|sp| json!([p, sp])))
        .collect()
}

fn seed_memberships() -> &'static BTreeMap<u64, Value> {
    static SPACES: OnceLock<BTreeMap<u64, Value>> = OnceLock::new();
    SPACES.get_or_init(|| {
        arr(&session_spaces())
            .iter()
            .map(|row| (nat(&row[0]), row[1].clone()))
            .collect()
    })
}

#[test]
fn filling_confirming_history_leaves_no_anchor() {
    let row = run(&[world(
        vec![drain(2000)],
        json!({"spaces":session_spaces(),"viewing":session_views()}),
    )])
    .remove(0);
    let s = ws(&row, 2);
    assert!(
        s["synced"].is_null() && !arr(&s["stored"]).is_empty(),
        "1117"
    );
    assert_eq!(
        ids(&s["stored"]).into_iter().collect::<BTreeSet<_>>(),
        BTreeSet::from([2, 4, 6])
    );
}

fn message_index<'a>(
    entries: impl Iterator<Item = (&'a Value, &'a Value)>,
) -> BTreeMap<String, &'a Value> {
    entries
        .map(|(peer, m)| (json!([peer, m[0]]).to_string(), m))
        .collect()
}

fn verify_refinement(frame: &Value) {
    let (coarse, fine) = (&frame["coarse"], &frame["fine"]);
    assert_eq!(coarse["state"], fine["state"]);
    let states = |rows: &Value| {
        arr(rows)
            .iter()
            .map(|row| (nat(&row[0]), row[1].clone()))
            .collect::<BTreeMap<_, _>>()
    };
    assert_eq!(
        states(&coarse["channelStates"]),
        states(&fine["channelStates"])
    );
    let owed = |row: &Value| ids(row).into_iter().collect::<BTreeSet<_>>();
    assert_eq!(owed(&coarse["owed"]), owed(&fine["owed"]));
    let account = message_index(arr(&coarse["messages"]).iter().map(|m| (&m[1], m)));
    let account_dates = message_index(
        arr(&fine["chats"])
            .iter()
            .flat_map(|row| arr(&row[1]["dates"]).iter().map(|m| (&row[0], m))),
    );
    assert_eq!(account, account_dates);
    let channel_dates = message_index(
        arr(&fine["channels"])
            .iter()
            .flat_map(|row| arr(&row[1]["dates"]).iter().map(|m| (&row[0], m))),
    );
    let mut visible = channel_dates;
    for row in arr(&fine["kept"]) {
        assert!(visible.remove(&row.to_string()).is_some());
    }
    let posts = message_index(
        arr(&coarse["channels"])
            .iter()
            .map(|row| (&row[0], &row[1])),
    );
    assert_eq!(visible, posts);
    for (kind, numeric_peer) in [("chats", false), ("channels", true)] {
        for row in arr(&fine[kind]) {
            let peer = if numeric_peer {
                json!([2, row[0]])
            } else {
                row[0].clone()
            };
            for m in arr(&row[1]["dates"]) {
                assert!(
                    arr(&row[1]["stored"]).contains(&m[0])
                        || arr(&fine["gone"]).contains(&json!([peer, m[0]]))
                );
            }
        }
    }
}

#[test]
fn fresh_seeded_finer_store_runs_refine_every_changed_store() {
    let cases: Vec<_> = (1..=10)
        .map(|seed| json!(["freshRun", seed, 300, 3, 1700000000, 50, 2, 5, 2]))
        .collect();
    let mut writes = 0;
    let mut checked_frames = 0;
    for (i, row) in run(&cases).iter().enumerate() {
        assert_eq!(row["steps"], 300);
        let frames = arr(&row["frames"]);
        assert!(frames[0]["coarse"]["state"].is_null());
        checked_frames += frames.len();
        for frame in frames {
            verify_refinement(frame);
        }
        for first in arr(&row["firstLaunchWrites"]) {
            assert!(
                first[2].is_null() && !first[3].is_null(),
                "seed {}: {first}",
                i + 1
            );
            writes += 1;
        }
    }
    assert!(writes > 0, "161");
    assert!(checked_frames > cases.len());
}

#[test]
fn chat_agreement_has_concrete_gap_and_ghost_witnesses() {
    let deletion =
        json!([{"pts":5,"ptsCount":1,"event":{"delete":{"chat":{"user":{"id":201}},"ids":[3]}}}]);
    let no_hole = history(json!({"stored":[3],"holes":[],"synced":3}));
    let holed = fields(no_hole.clone(), json!({"holes":[[1,3]]}));
    let below = fields(no_hole.clone(), json!({"holes":[[1,2]]}));
    let unverified = fields(no_hole.clone(), json!({"unverified":[3]}));
    let empty = json!([]);
    let cases = [
        (
            196,
            no_hole.clone(),
            vec![3],
            vec![],
            empty.clone(),
            4,
            vec![],
            vec![],
        ),
        (
            198,
            no_hole.clone(),
            vec![],
            vec![],
            deletion.clone(),
            4,
            vec![],
            vec![],
        ),
        (
            200,
            no_hole.clone(),
            vec![],
            vec![],
            deletion.clone(),
            5,
            vec![],
            vec![3],
        ),
        (
            201,
            holed,
            vec![],
            vec![],
            deletion.clone(),
            5,
            vec![],
            vec![],
        ),
        (
            202,
            unverified,
            vec![],
            vec![],
            deletion.clone(),
            5,
            vec![],
            vec![],
        ),
        (
            203,
            no_hole.clone(),
            vec![],
            vec![3],
            deletion,
            5,
            vec![],
            vec![],
        ),
        (
            205,
            no_hole.clone(),
            vec![2, 3],
            vec![],
            empty.clone(),
            4,
            vec![2],
            vec![],
        ),
        (
            206,
            below,
            vec![2, 3],
            vec![],
            empty.clone(),
            4,
            vec![],
            vec![],
        ),
        (207, no_hole, vec![3, 4], vec![], empty, 4, vec![], vec![]),
    ];
    let input: Vec<_> = cases
        .iter()
        .map(|(_, s, server, _, log, _, _, _)| {
            let queried: BTreeSet<_> = ids(&s["stored"])
                .into_iter()
                .chain(server.iter().copied())
                .collect();
            json!(["chatWitnesses", s, queried, log])
        })
        .collect();
    for ((line, s, server, cleared, _, pts, missing, ghosts), observed) in
        cases.iter().zip(run(&input))
    {
        let saved = ids(&s["stored"]);
        let holes = ids(&observed["covered"]);
        let later: BTreeSet<_> = arr(&observed["logIds"])
            .iter()
            .filter(|e| nat(&e[0]) > *pts)
            .flat_map(|e| ids(&e[1]))
            .collect();
        let unseen: Vec<_> = server
            .iter()
            .copied()
            .filter(|i| !saved.contains(i) && !holes.contains(i) && saved.iter().any(|j| j > i))
            .collect();
        let invalid: Vec<_> = saved
            .into_iter()
            .filter(|i| {
                !later.contains(i)
                    && !holes.contains(i)
                    && !arr(&s["unverified"]).contains(&json!(i))
                    && !server.contains(i)
                    && !cleared.contains(i)
            })
            .collect();
        assert_eq!((&unseen, &invalid), (missing, ghosts), "guard {line}");
    }
}

fn draw(seed: &mut u64, limit: u64) -> u64 {
    *seed = seed.wrapping_add(0x9E3779B97F4A7C15);
    let a = (*seed ^ (*seed >> 30)).wrapping_mul(0xBF58476D1CE4E5B9);
    let b = (a ^ (a >> 27)).wrapping_mul(0x94D049BB133111EB);
    (b ^ (b >> 31)) % limit
}

fn select(k: &str, fields: Value) -> Value {
    op("selectMove", json!({"selection":op(k,fields)}))
}

fn atom(k: &str) -> Value {
    op("next", json!({"choice":k}))
}

fn seeded_move(seed: &mut u64) -> Vec<Value> {
    let kind = draw(seed, 30);
    let n = draw(seed, 4);
    let p = n % 2 + 1;
    let lo = draw(seed, 9) + 1;
    let index = draw(seed, 5);
    let sp = [main_space(), tag(1), tag(2), th(5), th(7)][index as usize].clone();
    let one = match kind {
        0 => json!("kill"),
        1 => json!("launch"),
        2 if n % 2 == 0 => peer("newMessage", p),
        2 => choice("newMessages", json!({"peer":p,"more":n})),
        3 => select("deleteAt", json!({"peer":p,"index":n})),
        4 => select("gapEven", json!({"peer":p,"lo":lo,"hi":lo+n+1})),
        5 if n == 3 => view(
            "seed",
            p,
            json!([
                if lo % 2 == 0 { 5 } else { 7 },
                if lo % 3 == 0 { 2 } else { 1 }
            ]),
        ),
        5 => select("toggleView", json!({"peer":p,"sp":sp})),
        6 => at("answer", n),
        7 => at("fail", n),
        8 => at("confirmAnswer", n),
        9 => at("confirmFail", n),
        10 | 11 => at("perform", n),
        12 | 13 => at("deliver", n),
        14 => at("fire", n),
        15 => view("want", p, sp),
        16 => select("gapLast", json!({"peer":p,"width":n})),
        17 => atom("unwant"),
        18 => view("validate", p, sp),
        19 => atom("unvalidate"),
        20 => peer("missed", p),
        21 => select("foreignAt", json!({"peer":p,"reverseIndex":n})),
        22 => owed(p, n % 3),
        23 => drain(40),
        24 => select("linkAt", json!({"peer":p,"sp":sp,"reverseIndex":n})),
        25 => atom("unlink"),
        26 if n == 3 && lo % 2 == 0 => {
            select("resetPastAt", json!({"peer":p,"reverseIndex":(lo/2)%3}))
        }
        26 if n == 3 => peer("resetPastNoTop", p),
        26 if n == 0 => select(
            "channelResetAt",
            json!({"peer":p,"reverseIndex":index%3,"mode":lo%6,"preferDrop":lo%2==0}),
        ),
        27 => {
            return [
                vec![peer("missed", p); (n + 2) as usize],
                vec![select("foreignAt", json!({"peer":p,"reverseIndex":0}))],
            ]
            .concat()
        }
        28 => {
            let candidates = json!([[{"want":{"peer":0,"sp":main_space()}},true],
                [{"deliver":{"i":0}},true],[{"perform":{"i":0}},true],[{"answer":{"i":0}},true],
                [{"confirmAnswer":{"i":0}},true],[{"fire":{"i":0}},true]]);
            return [
                vec![peer("missed", p); (n + 3) as usize],
                vec![
                    select("linkAt", json!({"peer":p,"sp":sp,"reverseIndex":0})),
                    op(
                        "drainSpace",
                        json!({"candidates":candidates,"limit":40,"peer":p,"sp":sp}),
                    ),
                ],
            ]
            .concat();
        }
        29 => choice("dialogTop", json!({"peer":p,"newState":n%2==0})),
        _ => select("tooLongModulo", json!({"peer":p,"divisor":3,"residue":n})),
    };
    vec![one]
}

fn choice_is_quiescent(c: &Value) -> bool {
    c.as_str()
        .or_else(|| {
            c.as_object()
                .and_then(|v| v.keys().next().map(String::as_str))
        })
        .is_some_and(|k| {
            matches!(
                k,
                "perform"
                    | "answer"
                    | "confirmAnswer"
                    | "deliver"
                    | "fire"
                    | "want"
                    | "unwant"
                    | "validate"
                    | "unvalidate"
                    | "deliverOwed"
                    | "unlink"
                    | "refuse"
                    | "refuseConfirm"
            )
        })
}

fn check_views(frame: &Value) {
    let w = &frame["world"];
    for row in arr(&frame["shown"]) {
        let (peer, sp) = (nat(&row[0][0]), &row[0][1]);
        let shown = ids(&row[1]);
        let s = base_store(frame, peer);
        assert!(shown
            .iter()
            .all(|&i| arr(&s["stored"]).contains(&json!(i)) && belongs(w, i, sp)));
        if let (Some(lo), Some(hi)) = (shown.iter().min(), shown.iter().max()) {
            let c = arr(&w["chats"]).iter().find(|c| c["peer"] == peer).unwrap();
            assert!(ids(&c["server"])
                .iter()
                .all(|i| i <= lo || i >= hi || !belongs(w, *i, sp) || shown.contains(i)));
        }
    }
}

#[derive(Clone, Copy)]
enum Session {
    Default,
    AllViews,
    Filled,
    EmptyChannel,
}

fn seed_input(mode: Session, seed: u64, steps: usize) -> Value {
    let all = session_views();
    let initial_views = if matches!(mode, Session::AllViews) {
        all.clone()
    } else {
        vec![]
    };
    let mut actions = if matches!(mode, Session::Filled) {
        vec![
            op("views", json!({"views":all})),
            drain(2000),
            json!("clearShown"),
        ]
    } else {
        vec![]
    };
    actions.push(op("views", json!({"views":initial_views})));
    let mut state = seed;
    for _ in 0..steps {
        actions.push(json!("mark"));
        actions.extend(seeded_move(&mut state));
    }
    actions.extend([
        json!("mark"),
        json!("launch"),
        op("views", json!({"views":all})),
        drain(4000),
    ]);
    let mut setup = json!({"spaces":session_spaces(),"session":true,"query":all});
    if matches!(mode, Session::EmptyChannel) {
        setup["chats"] = json!([chat(1, &[], false), chat(2, &[2, 4, 6], true)]);
    }
    world(actions, setup)
}

fn apply_delta(frame: &mut Value, delta: &Value) {
    let world = frame["world"].as_object_mut().unwrap();
    world.extend(delta["world"].as_object().unwrap().clone());
    let stores = frame["stores"].as_array_mut().unwrap();
    for changed in arr(&delta["stores"]) {
        let old = stores.iter_mut().find(|r| r[0] == changed[0]).unwrap();
        *old = changed.clone();
    }
    for field in ["shown", "records"] {
        if let Some(value) = delta.get(field) {
            frame[field] = value.clone();
        }
    }
}

fn check_seeded(row: &Value, steps: usize, seed: u64) {
    let events = arr(&row["drained"]);
    assert_eq!(events[0][0], "initial");
    let mut frame = events[0][2].clone();
    let mut boundaries = 0;
    for event in &events[1..] {
        let label = event[0].as_str().unwrap();
        let choice = &event[1];
        if label == "boundary" {
            local_invariants(&frame);
            check_views(&frame);
            boundaries += 1;
        } else {
            let measure_step = label == "measured" || choice_is_quiescent(choice);
            let before = measure_step.then(|| (measure(&frame), progress_commit(&frame, choice)));
            apply_delta(&mut frame, &event[2]);
            if label != "environment" {
                check_views(&frame);
            }
            if let Some((before, progress)) = before {
                let after = measure(&frame);
                let allowed = if progress {
                    after < before
                } else {
                    after <= before
                };
                assert!(allowed, "seed {seed} {choice}: {before:?} to {after:?}");
            }
        }
    }
    assert_eq!(boundaries, steps + 1);
    let end = snapshot(row);
    for (key, value) in frame["world"].as_object().unwrap() {
        assert_eq!(end["world"][key], *value, "seed {seed}, replay of {key}");
    }
    for field in ["stores", "shown", "records"] {
        assert_eq!(end[field], frame[field], "seed {seed}, replay of {field}");
    }
    assert!(violations(end).is_empty());
    assert_eq!(arr(&end["queries"]).len(), 10);
    assert!(arr(&end["queries"]).iter().all(|q| arr(&q[1]).is_empty()));
    assert!(arr(&end["eligible"]).iter().all(|q| arr(&q[1]).is_empty()));
}

fn check_sessions(mode: Session, seeds: u64, steps: usize) {
    let cases: Vec<_> = (1..=seeds)
        .map(|seed| seed_input(mode, seed, steps))
        .collect();
    let mut checked = 0;
    for batch in cases.chunks(10) {
        for row in run(batch) {
            checked += 1;
            check_seeded(&row, steps, checked);
        }
    }
    assert_eq!(checked, seeds);
}

#[test]
fn seeded_history_sessions_from_unopened_views() {
    check_sessions(Session::Default, 60, 60);
}

#[test]
fn seeded_history_sessions_from_all_open_views() {
    check_sessions(Session::AllViews, 30, 80);
}

#[test]
fn seeded_history_sessions_from_filled_chats() {
    check_sessions(Session::Filled, 30, 60);
}

#[test]
fn seeded_history_sessions_from_empty_channel() {
    check_sessions(Session::EmptyChannel, 60, 60);
}

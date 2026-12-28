// Phase 2 Bucket C: ProvedIndex + Counters + ReadState Swift reference parity tests
use super::*;
use std::collections::BTreeSet;

fn p2c_case(id: &str, op_name: &str, expect: Value) {
    let mut rows = vec![];
    push(
        &mut rows,
        id,
        json!(["p2indexc", op_name]),
        expect,
        json!([]),
    );
    check(rows);
}

fn p2c_observe(id: &str, op_name: &str, expect: Value) {
    let mut rows = vec![];
    push(
        &mut rows,
        id,
        json!(["p2indexc", op_name]),
        expect,
        json!([]),
    );
    p2c_observe_rows(rows);
}

fn p2c_observe_rows(rows: Vec<Value>) {
    export_rows(&rows);
    let want = expected(&rows);
    let paths = backend_paths();
    let replay = |first: &str, second: &str| {
        let dir = tempfile::tempdir().unwrap();
        fs::create_dir(dir.path().join("db")).unwrap();
        let mut start = 0;
        for (index, batch) in rows
            .split_inclusive(|row| row["op"][0] == "restart")
            .enumerate()
        {
            let exe = if index % 2 == 0 { first } else { second };
            let mut replies = run_batch(exe, dir.path(), batch);
            assert_eq!(replies.len(), batch.len());
            for (row, reply) in batch.iter().zip(&mut replies) {
                if row["op"][0] == "restart" {
                    continue;
                }
                let operation = row["op"][1].as_str().unwrap();
                reply["reads"] = p2c_normalize(operation, array(&reply["reads"]));
            }
            compare(&want[start..start + batch.len()], &replies)
                .unwrap_or_else(|err| panic!("{exe}: {err}"));
            start += batch.len();
        }
        assert_eq!(start, want.len());
    };
    for exe in &paths {
        replay(exe, exe);
    }
    if let [swift, candidate] = paths.as_slice() {
        if rows.iter().any(|row| row["op"][0] == "restart") {
            replay(swift, candidate);
            replay(candidate, swift);
        }
    }
}

fn array(value: &Value) -> &[Value] {
    value.as_array().expect("observation array")
}

fn nat(value: &Value) -> u64 {
    value.as_u64().expect("nonnegative observation")
}

fn optional_nat(value: &Value) -> Option<u64> {
    (!value.is_null()).then(|| nat(value))
}

fn flag(value: &Value) -> bool {
    value.as_bool().expect("boolean observation")
}

fn string(value: &Value) -> &str {
    value.as_str().expect("text observation")
}

type Ranges = Vec<[u64; 2]>;

fn ranges(value: &Value) -> Ranges {
    array(value)
        .iter()
        .map(|range| [nat(&range[0]), nat(&range[1])])
        .collect()
}

fn p2c_normalize(operation: &str, reads: &[Value]) -> Value {
    match operation {
        "im-interactive-clear-to-top" => {
            let intersects = |value| ranges(value).iter().any(|[lo, hi]| *lo <= 14 && *hi >= 11);
            json!([
                intersects(&reads[0]),
                intersects(&reads[1]),
                reads[2],
                reads[3],
                reads[4],
                reads[1] == reads[5],
                reads[6],
                reads[7],
                reads[8]
            ])
        }
        "mci-touch-moves-version-only" => {
            let before = reads[0].as_i64().unwrap();
            let after = reads[1].as_i64().unwrap();
            assert_eq!(after, before + 1);
            assert_eq!(reads[2], json!([3, 0, null, true]));
            json!([
                true,
                before != after,
                reads[2] == reads[3],
                reads[4],
                reads[5]
            ])
        }
        "mcr-survive-cache-clear" => json!([reads[0], reads[1] == reads[0], reads[2], reads[3]]),
        "nmc-server-reset-replaces" => json!([reads[0], reads[0] == reads[1], reads[2]]),
        "mcr-random-sessions" => check_counter_sessions(reads),
        name if name.starts_with("sbs-") => check_shadow(name, reads),
        name if name.starts_with("pir-") => check_index_parity(name, reads),
        name if name.starts_with("pitr-") => check_trusted_rows(name, reads),
        _ => panic!("unhandled probe {operation}"),
    }
}

struct CounterSession {
    rng: u64,
    server: BTreeMap<u64, bool>,
    top: u64,
    stored: BTreeSet<u64>,
}

impl CounterSession {
    fn new(seed: u64) -> Self {
        let mut state = Self {
            rng: seed.wrapping_mul(0x9E3779B97F4A7C15),
            server: BTreeMap::new(),
            top: 10,
            stored: [10].into(),
        };
        for id in 1..=state.top {
            let member = state.next(3) == 0;
            state.server.insert(id, member);
        }
        state
    }

    fn next(&mut self, bound: u64) -> u64 {
        self.rng = self
            .rng
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        (self.rng >> 33) % bound
    }

    fn step(&mut self) -> Option<()> {
        match self.next(6) {
            0 => {
                self.top += 1;
                let member = self.next(2) == 0;
                self.server.insert(self.top, member);
                self.stored.insert(self.top);
            }
            action @ (1 | 2) => {
                let ids: Vec<_> = self.server.keys().copied().collect();
                if ids.is_empty() {
                    return None;
                }
                let id = ids[self.next(ids.len() as u64) as usize];
                if action == 1 {
                    let member = self.server.get_mut(&id).unwrap();
                    *member = !*member;
                } else {
                    self.server.remove(&id);
                    self.stored.remove(&id);
                }
            }
            3 => {
                if self.server.contains_key(&self.top) {
                    self.stored.insert(self.top);
                }
            }
            4 => {
                let unstored: Vec<_> = self
                    .server
                    .keys()
                    .filter(|&&id| !self.stored.contains(&id))
                    .copied()
                    .collect();
                if unstored.is_empty() {
                    return None;
                }
                let id = unstored[self.next(unstored.len() as u64) as usize];
                self.stored.insert(id);
            }
            5 => {
                let lo = 1 + self.next(self.top);
                let hi = self.top.min(lo + self.next(8));
                self.stored.extend(
                    self.server
                        .range(lo..=hi)
                        .filter_map(|(&id, &member)| member.then_some(id)),
                );
            }
            _ => unreachable!(),
        }
        Some(())
    }
}

fn check_counter_sessions(reads: &[Value]) -> Value {
    assert_eq!(reads.len(), 120);
    let mut total = 0;
    for (index, session) in reads.iter().enumerate() {
        let seed = index as u64 + 1;
        assert_eq!(nat(&session[0]), seed);
        let mut model = CounterSession::new(seed);
        let mut observations = array(&session[1]).iter();
        for step in 0..40 {
            if model.step().is_none() {
                continue;
            }
            let observation = observations
                .next()
                .unwrap_or_else(|| panic!("missing seed {seed} step {step}"));
            assert_eq!(nat(&observation[0]), step, "seed {seed}");
            let stats = array(&observation[1]);
            let (count, known, lowest, confirmed) = (
                nat(&stats[0]),
                nat(&stats[1]),
                optional_nat(&stats[2]),
                flag(&stats[3]),
            );
            let holes = ranges(&observation[2]);
            let members: Vec<_> = array(&observation[3]).iter().map(nat).collect();
            let context = format!("seed {seed} step {step}");
            assert!(count >= known, "{context}: count is less than known");
            if holes.is_empty() {
                assert_eq!(count, known, "{context}: count without holes");
            }
            assert_eq!(known as usize, members.len(), "{context}: known members");
            assert_eq!(lowest, members.first().copied(), "{context}: lowest member");
            assert!(members.is_sorted(), "{context}: member order");
            assert!(
                holes.iter().all(|[lo, hi]| lo <= hi),
                "{context}: empty hole"
            );
            assert!(
                holes.windows(2).all(|pair| pair[0][1] < pair[1][0]),
                "{context}: overlapping holes"
            );
            if confirmed {
                assert_eq!(
                    count as usize,
                    model.server.values().filter(|&&member| member).count(),
                    "{context}: confirmed count"
                );
            }
            assert!(
                members.iter().all(|id| model.server.get(id) == Some(&true)),
                "{context}: unexpected member"
            );
            for id in 1..=model.top {
                if !holes.iter().any(|[lo, hi]| (*lo..=*hi).contains(&id)) {
                    assert_eq!(
                        members.binary_search(&id).is_ok(),
                        model.server.get(&id) == Some(&true),
                        "{context}: membership of {id} outside holes"
                    );
                }
            }
            total += 1;
        }
        assert!(observations.next().is_none(), "extra steps for seed {seed}");
    }
    json!([total, total > 120 * 30, []])
}

const INDEX_RULES: [&str; 15] = [
    "random",
    "inOrder",
    "upper",
    "fill",
    "raiseAnchor",
    "writeAnchor",
    "raiseMark",
    "addHole",
    "addHoleEverywhere",
    "closeRange",
    "historyStart",
    "retag",
    "sentInPlace",
    "clearTo",
    "clear",
];

fn rule_names(decisions: &[Value]) -> Vec<&str> {
    decisions.iter().map(|d| string(&d[0])).collect()
}

fn covers_index_rules(rules: &[&str]) -> bool {
    rules.iter().copied().collect::<BTreeSet<_>>()
        == INDEX_RULES.into_iter().collect::<BTreeSet<_>>()
}

fn check_shadow(name: &str, reads: &[Value]) -> Value {
    let failures = array(&reads[0]);
    assert!(
        failures.is_empty(),
        "{name}: check hooks reported {failures:?}"
    );
    let rules: Vec<_> = array(&reads[1]).iter().map(string).collect();
    let swift = string(&reads[2]);
    let checked = string(&reads[3]);
    assert_eq!(
        rules,
        rule_names(array(&reads[4])),
        "{name}: checked decision order"
    );
    let same_rows = swift == checked;
    let includes = |rule| rules.contains(&rule);
    match name {
        "sbs-checked-every-rule" => {
            assert_eq!(swift, string(&reads[5]));
            let lean = rule_names(array(&reads[6]));
            json!([
                failures.len(),
                rules == lean,
                covers_index_rules(&rules),
                rules.len(),
                same_rows
            ])
        }
        "sbs-checked-seeds-fresh-space-once" => json!([
            failures.len(),
            includes("fill"),
            same_rows,
            checked.contains("thread 1 own"),
            !checked.contains("t2 unseeded")
        ]),
        "sbs-checked-repeated-id-two-threads-unchecked" => json!([
            failures.len(),
            includes("inOrder"),
            includes("random"),
            same_rows
        ]),
        _ => panic!("unknown checked scenario {name}"),
    }
}

fn check_index_parity(name: &str, reads: &[Value]) -> Value {
    match name {
        "pir-benchmark-large-chat" => {
            let post_setup: Vec<_> = array(&reads[2])
                .iter()
                .map(string)
                .filter(|rule| ["random", "inOrder"].contains(rule))
                .collect();
            assert_eq!(post_setup, ["random", "inOrder"].repeat(10));
            return json!([
                array(&reads[0]).len(),
                post_setup.len(),
                string(&reads[3]).starts_with("anchor 3110 main [100,200,"),
                reads[3] == reads[4]
            ]);
        }
        "pir-benchmark-every-rule" => return check_rule_benchmark(reads),
        _ => {}
    }
    let text = string(&reads[1]);
    let mut normalized = vec![
        json!(string(&reads[0]) == text),
        json!(array(&reads[2]).len()),
    ];
    let decisions: Vec<_> = array(&reads[3])
        .iter()
        .filter(|decision| match name {
            "pir-every-rule-kind-decided-by-lean" => true,
            "pir-fill-mark-raise-initializes-thread" => decision[0] == "raiseMark",
            _ => ["random", "inOrder", "upper", "fill"].contains(&string(&decision[0])),
        })
        .cloned()
        .collect();
    let view = |i: usize| &decisions[i][3][1];
    let prims = |i: usize| &decisions[i][4];
    let contains = |fragment| text.contains(fragment);
    let len = decisions.len();
    let last = len.checked_sub(1).expect("a Lean decision");
    let observe = match name {
        "pir-view-anchor-after-seed" => json!([
            len, view(0)[0], view(0)[1], prims(0), contains("main [4-6]"), contains("anchor 3")
        ]),
        "pir-view-newest-before-rows" => json!([
            len, view(1)[0], view(1)[1], view(1)[2], prims(1), contains("main [13-19]"), contains("anchor 12")
        ]),
        "pir-view-lowest-hole-above-anchor" => json!([
            len, view(1)[0], view(1)[1], view(1)[2], prims(1), contains("main [12-29]"), contains("anchor 11")
        ]),
        "pir-view-lowest-hole-above-batch" => json!([
            len, view(2)[0], view(2)[1], view(2)[2], view(2)[3], prims(2), contains("main [14-19]"), contains("anchor 13")
        ]),
        "pir-view-threads-and-marks-without-anchor" => {
            let threads: Vec<_> = array(&view(1)[4]).iter().map(|thread| format!("{}:{}", thread[0], thread[2])).collect();
            json!([
                len, array(&view(0)[4]).len(), view(0)[3], view(1)[0], threads,
                array(prims(1)).iter().take(7).collect::<Vec<_>>(),
                contains("thread 7 own [4-9] t2 [1-9]"), contains("thread 9 own [1-9]")
            ])
        }
        "pir-apply-adds-below-message-every-space" => json!([
            len, array(&view(last)[5]).iter().map(|item| &item[3]).collect::<Vec<_>>(), prims(last),
            contains("main [4-8] t2 [4-8] t4 [4-8] t8 []; thread 7 own [4-8] t2 [4-8] t4 unseeded t8 unseeded")
        ]),
        "pir-apply-add-everywhere-records-addition" => json!([
            len, prims(0)[0], contains("main [1-4] t2 [1-4] t4 [1-4]"), text.ends_with("hole additions 1")
        ]),
        "pir-apply-removes-over-in-order-batch" => json!([
            len, array(&view(last)[5]).iter().map(|item| &item[1]).collect::<Vec<_>>(), prims(last),
            contains("main [] t2 [] t4 [] t8 []; thread 7 own [1-3,11-60,2147483587-2147483646] t2 [1-3,11-60,")
        ]),
        "pir-apply-set-anchor" => json!([
            len, array(&view(last)[5]).iter().map(|item| &item[1]).collect::<Vec<_>>(), prims(last),
            contains("main []"), contains("anchor 6")
        ]),
        "pir-apply-empty-range-writes-nothing" => json!([
            len, prims(0), contains("thread 7 uninitialized"), contains("thread 8 uninitialized"), text.ends_with("hole additions 0")
        ]),
        "pir-every-rule-kind-decided-by-lean" => {
            let rules = rule_names(&decisions);
            json!([rules, covers_index_rules(&rules)])
        }
        "pir-fill-mark-raise-initializes-thread" => json!([
            decisions.iter().map(|d| &d[4]).collect::<Vec<_>>(),
            contains("thread 2 own [1-60,"), contains("thread 3 uninitialized")
        ]),
        "pir-mixed-batch-decides-per-chat" => {
            assert_eq!(len, 8);
            let groups = (0..4).map(|group| {
                let mut rows: Vec<_> = decisions[group * 2..group * 2 + 2].iter().map(|d| {
                    let items_index = if d[3][0] == "fill" { 7 } else { 5 };
                    let ids: Vec<_> = array(&d[3][1][items_index]).iter().map(|item| nat(&item[0])).collect();
                    format!("{} {}/{}: {ids:?}", string(&d[0]), d[1], d[2])
                }).collect();
                rows.sort();
                json!(rows)
            });
            let mut result = vec![json!(len)];
            result.extend(groups);
            json!(result)
        }
        "pir-edge-ids-write-nothing-extra" => json!([
            decisions.iter().map(|d| &d[4]).collect::<Vec<_>>(),
            contains("stored [1-6,2147483646] main [] t2 [] t4 [] t8 []"), contains("anchor 2147483646")
        ]),
        "pir-thread-ids-round-trip" => json!([
            len, array(&view(1)[5]).iter().map(|item| &item[2]).collect::<Vec<_>>(),
            array(&view(3)[4]).iter().map(|thread| &thread[0]).collect::<Vec<_>>(),
            contains("peer 1 ns 0: stored [1-3,9-10] main [4-9] t2 [] t4 [] t8 []; thread 1099511627783 own [4-8]"),
            contains("thread 2147483646 uninitialized"),
            contains("peer 2 ns 0: stored [3,10] main [1-9] t2 [1-9] t4 [1-9] t8 []; thread 1099511627783 own [1-9]")
        ]),
        "pir-newest-highest-id-whatever-date" => json!([prims(last), text.ends_with("anchor 11\nhole additions 0")]),
        _ => panic!("unknown parity scenario {name}"),
    };
    normalized.extend(array(&observe).iter().cloned());
    json!(normalized)
}

fn check_rule_benchmark(reads: &[Value]) -> Value {
    let regular = [
        ("random", "random"),
        ("retag", "retag"),
        ("inOrder", "inOrder"),
        ("sentInPlace", "sentInPlace"),
        ("upper", "upper"),
        ("fill", "fill"),
        ("writeAnchor", "writeAnchor"),
        ("raiseMark", "raiseMark"),
        ("addHole", "addHole"),
        ("addHoleEverywhere", "addHoleEverywhere"),
        ("closeRange", "closeRange"),
        ("historyStart", "historyStart"),
        ("clearThread", "clear"),
    ];
    let clearing = [("clearTo", "clearTo"), ("clearChat", "clear")];
    let mut moves = array(&reads[0]).iter();
    let mut undecided = Vec::new();
    let mut unwritten = Vec::new();
    for round in 0..6 {
        let (scenario, sides): (&[_], [_; 2]) = (
            if round < 4 { &regular } else { &clearing },
            if round % 2 == 0 {
                ["swift", "lean"]
            } else {
                ["lean", "swift"]
            },
        );
        for &(key, rule) in scenario {
            for side in sides {
                let move_read = moves.next().expect("missing benchmark move");
                assert_eq!(
                    (&move_read[0], &move_read[1], &move_read[2]),
                    (&json!(key), &json!(rule), &json!(side))
                );
                let decisions = array(&move_read[3]);
                if side == "lean" && !decisions.iter().any(|decision| decision == rule) {
                    undecided.push(key);
                }
                if key == "sentInPlace" {
                    let write = array(&move_read[4]);
                    let anchor = 2202 + round * 217;
                    assert_eq!(write[1], json!(anchor));
                    if write[0] != write[1] {
                        unwritten.push(format!("{key} {side}"));
                    }
                } else {
                    assert!(move_read[4].is_null());
                }
            }
        }
    }
    assert!(moves.next().is_none());
    let raised = array(&reads[1]);
    assert_eq!(raised.len(), 8);
    let unraised = raised.iter().filter(|value| !flag(value)).count();
    let swift_decisions = array(&reads[2]);
    let lean_decisions = array(&reads[3]);
    let missing: Vec<_> = INDEX_RULES
        .iter()
        .filter(|&&rule| !lean_decisions.iter().any(|value| value == rule))
        .collect();
    let cleared = array(&reads[6]);
    assert_eq!(cleared.len(), 4);
    json!([
        undecided,
        unraised,
        unwritten,
        swift_decisions.len(),
        missing,
        reads[4] == reads[5],
        cleared.iter().all(|pair| pair[0] == pair[1])
    ])
}

const HISTORY_TOP: u64 = i32::MAX as u64 - 1;
const ALL_HOLES: [[u64; 2]; 1] = [[1, HISTORY_TOP]];
const HOLE_TAGS: [u64; 13] = [1, 2, 4, 8, 16, 64, 128, 256, 512, 1024, 4096, 8192, 16384];
type Space = [u64; 3];
const MAIN_SPACE: Space = [0, 0, 0];

fn space(value: &Value) -> Space {
    [nat(&value[0]), nat(&value[1]), nat(&value[2])]
}

fn ordered_ranges(mut input: Ranges) -> Ranges {
    input.sort_unstable();
    let mut result: Ranges = Vec::new();
    for [lo, hi] in input {
        assert!(lo <= hi);
        match result.last_mut() {
            Some(last) if lo <= last[1].saturating_add(1) => last[1] = last[1].max(hi),
            _ => result.push([lo, hi]),
        }
    }
    result
}

fn space_ranges(value: &Value) -> BTreeMap<Space, Ranges> {
    array(value)
        .iter()
        .map(|row| (space(&row[0]), ordered_ranges(ranges(&row[1]))))
        .collect()
}

fn thread_marks(value: &Value) -> BTreeMap<u64, u64> {
    array(value)
        .iter()
        .map(|row| (nat(&row[0]), nat(&row[1])))
        .collect()
}

fn sparse_spaces(spaces: &BTreeMap<Space, Ranges>) -> BTreeMap<Space, &Ranges> {
    spaces
        .iter()
        .filter(|(_, holes)| holes.as_slice() != ALL_HOLES)
        .map(|(&space, holes)| (space, holes))
        .collect()
}

fn sorted_json_rows(value: &Value) -> Vec<String> {
    let mut rows: Vec<_> = array(value).iter().map(Value::to_string).collect();
    rows.sort_unstable();
    rows.dedup();
    rows
}

#[derive(Clone, Debug, Eq, PartialEq)]
struct HoleMessage {
    id: u64,
    thread: u64,
    tags: u64,
    customs: Vec<u64>,
}

impl HoleMessage {
    fn read(value: &Value) -> Self {
        Self {
            id: nat(&value[0]),
            thread: nat(&value[1]),
            tags: nat(&value[2]),
            customs: array(&value[3]).iter().map(nat).collect(),
        }
    }

    fn in_space(&self, [thread, tag, custom]: Space) -> bool {
        (thread == 0 || self.thread == thread)
            && (tag == 0 || (self.tags & tag) != 0)
            && (custom == 0 || self.customs.contains(&(custom - 1)))
    }

    fn item(&self, stored: bool) -> Value {
        let tags: Vec<_> = HOLE_TAGS
            .into_iter()
            .filter(|tag| (self.tags & tag) != 0)
            .collect();
        json!([self.id, stored, self.thread, tags, self.customs])
    }
}

#[derive(Clone, Debug)]
struct TrustedRows {
    messages: BTreeMap<u64, HoleMessage>,
    anchor: Option<u64>,
    main: Ranges,
    spaces: BTreeMap<Space, Ranges>,
    marks: BTreeMap<u64, u64>,
}

impl TrustedRows {
    fn read(value: &Value) -> Self {
        Self {
            messages: array(&value[0])
                .iter()
                .map(HoleMessage::read)
                .map(|msg| (msg.id, msg))
                .collect(),
            anchor: optional_nat(&value[1]),
            main: ordered_ranges(ranges(&value[2])),
            spaces: space_ranges(&value[3]),
            marks: thread_marks(&value[4]),
        }
    }

    fn same_state(&self, other: &Self, context: &str) {
        assert!(
            self.messages.keys().eq(other.messages.keys()),
            "{context}: stored message IDs"
        );
        assert_eq!(self.anchor, other.anchor, "{context}: anchor");
        assert_eq!(self.main, other.main, "{context}: main holes");
        assert_eq!(
            sparse_spaces(&self.spaces),
            sparse_spaces(&other.spaces),
            "{context}: hole spaces"
        );
        assert!(
            self.marks
                .iter()
                .filter(|(_, mark)| **mark != 0)
                .eq(other.marks.iter().filter(|(_, mark)| **mark != 0)),
            "{context}: marks"
        );
    }

    fn newest(&self) -> Option<u64> {
        self.messages.last_key_value().map(|(&id, _)| id)
    }

    fn lowest_above(&self, above: Option<u64>) -> Option<u64> {
        let above = above?;
        self.main
            .iter()
            .find(|[_, hi]| *hi > above)
            .map(|[lo, _]| (*lo).max(above + 1))
    }

    fn mark(&self, thread: u64) -> u64 {
        self.marks.get(&thread).copied().unwrap_or(0)
    }

    fn holes(&self, space: Space) -> &[[u64; 2]] {
        if space == MAIN_SPACE {
            &self.main
        } else {
            self.spaces.get(&space).map_or(&ALL_HOLES, Vec::as_slice)
        }
    }

    fn threads(&self) -> Vec<[u64; 3]> {
        let mut marks: Vec<_> = self
            .spaces
            .keys()
            .filter_map(|&[thread, _, custom]| {
                (thread != 0 || custom != 0).then(|| {
                    [
                        thread,
                        custom,
                        if custom == 0 { self.mark(thread) } else { 0 },
                    ]
                })
            })
            .collect();
        marks.sort_unstable();
        marks.dedup();
        marks
    }

    fn item(&self, message: &HoleMessage) -> Value {
        message.item(self.messages.contains_key(&message.id))
    }

    fn fan_reaches(&self, space: Space) -> bool {
        let [thread, tag, custom] = space;
        tag == 0 || (thread == 0 && custom == 0) || self.spaces.contains_key(&space)
    }

    fn write_holes(&mut self, space: Space, [lo, hi]: [u64; 2], add: bool) {
        let mut holes = self.holes(space).to_vec();
        if lo <= hi {
            if add {
                holes.push([lo, hi]);
                holes = ordered_ranges(holes);
            } else {
                holes = holes
                    .into_iter()
                    .flat_map(|[start, end]| {
                        if end < lo || hi < start {
                            return [Some([start, end]), None];
                        }
                        [
                            (start < lo).then(|| [start, lo - 1]),
                            (hi < end).then(|| [hi + 1, end]),
                        ]
                    })
                    .flatten()
                    .collect();
            }
        }
        if space == MAIN_SPACE {
            self.main = holes;
        } else {
            self.spaces.insert(space, holes);
        }
    }

    fn apply(&mut self, primitive: &str) {
        let fields: Vec<_> = primitive.split_whitespace().collect();
        let op = fields[0];
        let int = |index: usize| fields[index].parse::<u64>().unwrap();
        match op {
            "setAnchor" => self.anchor = Some(int(1)),
            "setMark" => {
                self.marks.insert(int(1), int(2));
            }
            "dropMarks" if int(1) == 0 => self.marks.clear(),
            "dropMarks" => {
                self.marks.remove(&int(1));
            }
            "noteStored" => {
                let id = int(1);
                self.messages.insert(
                    id,
                    HoleMessage {
                        id,
                        thread: 0,
                        tags: 0,
                        customs: vec![],
                    },
                );
            }
            "noteDeleted" => {
                self.messages.remove(&int(1));
            }
            "noteCleared" => self.messages.clear(),
            _ => {
                let (lo, hi) = fields
                    .last()
                    .unwrap()
                    .split_once('-')
                    .expect("primitive range");
                let span = [lo.parse().unwrap(), hi.parse().unwrap()];
                let custom = if fields.len() == 4 {
                    fields[2].strip_prefix('c').unwrap().parse().unwrap()
                } else {
                    0
                };
                let targets: Vec<_> = match op {
                    "add" | "addIn" | "removeIn" => {
                        let (thread, tag) = fields[1].split_once('/').unwrap();
                        let sp = [thread.parse().unwrap(), tag.parse().unwrap(), custom];
                        if op == "add" && !self.fan_reaches(sp) {
                            vec![]
                        } else {
                            vec![sp]
                        }
                    }
                    "addEverywhere" | "removeEverywhere" => [0]
                        .into_iter()
                        .chain(HOLE_TAGS)
                        .map(|tag| [0, tag, 0])
                        .collect(),
                    "addThreadEverywhere" | "addThreadTags" | "removeThreadEverywhere" => [0]
                        .into_iter()
                        .chain(HOLE_TAGS)
                        .filter(|&tag| tag != 0 || op != "addThreadTags")
                        .map(|tag| [int(1), tag, custom])
                        .filter(|&space| self.fan_reaches(space))
                        .collect(),
                    "removeWritten" => self
                        .spaces
                        .keys()
                        .filter(|space| space[2] == 0)
                        .copied()
                        .collect(),
                    _ => panic!("unknown primitive {primitive}"),
                };
                for space in targets {
                    self.write_holes(space, span, op.starts_with("add"));
                }
            }
        }
    }
}

fn check_build(read: &[Value], context: &str) -> TrustedRows {
    assert_eq!(read[0], "build", "{context}");
    let actual = TrustedRows::read(&read[1]);
    let designed = TrustedRows::read(&read[2]);
    actual.same_state(&designed, context);
    assert_eq!(
        actual.messages, designed.messages,
        "{context}: fixture message operands"
    );
    assert_eq!(
        flag(&read[3]),
        flag(&read[4]),
        "{context}: main initialization"
    );
    let mut masks = BTreeMap::new();
    for thread in array(&read[6][0]) {
        masks.insert(thread.as_i64().unwrap(), 0u64);
    }
    for entry in array(&read[6][1]) {
        let mask = array(&entry[1])
            .iter()
            .map(nat)
            .fold(0, |bits, tag| bits | tag);
        masks.insert(entry[0].as_i64().unwrap(), mask);
    }
    let seeded = json!(masks.into_iter().collect::<Vec<_>>());
    assert_eq!(
        sorted_json_rows(&read[5]),
        sorted_json_rows(&seeded),
        "{context}: thread initialization and seeded tags"
    );
    let custom: Vec<_> = array(&read[8])
        .iter()
        .map(|row| {
            let thread = if row[0].is_null() {
                0
            } else {
                row[0].as_i64().unwrap()
            };
            let tag = row[1].as_i64().expect("missing custom tag ID");
            let regular = if row[2].is_null() {
                "-".to_string()
            } else {
                nat(&row[2]).to_string()
            };
            format!("{thread}/{tag}/{regular}")
        })
        .collect();
    assert_eq!(
        sorted_json_rows(&read[7]),
        sorted_json_rows(&json!(custom)),
        "{context}: custom initialization"
    );
    actual
}

fn check_snapshot(predicted: &Value, actual: &Value, context: &str) {
    assert_eq!(
        optional_nat(&predicted[0]),
        optional_nat(&actual[0]),
        "{context}: snapshot anchor"
    );
    assert_eq!(
        ranges(&predicted[1]),
        ranges(&actual[1]),
        "{context}: snapshot main holes"
    );
    assert_eq!(
        sparse_spaces(&space_ranges(&predicted[2])),
        sparse_spaces(&space_ranges(&actual[2])),
        "{context}: snapshot hole spaces"
    );
    assert_eq!(
        thread_marks(&predicted[3]),
        thread_marks(&actual[3]),
        "{context}: snapshot marks"
    );
}

fn normalize_index_item(item: &Value) -> Value {
    let canonical = |field: &Value| {
        let mut numbers: Vec<_> = array(field).iter().map(nat).collect();
        numbers.sort_unstable();
        numbers.dedup();
        numbers
    };
    json!([
        nat(&item[0]),
        flag(&item[1]),
        nat(&item[2]),
        canonical(&item[3]),
        canonical(&item[4])
    ])
}

fn check_trusted_rows(name: &str, reads: &[Value]) -> Value {
    let kinds = match name {
        "pitr-hole-reads" => ["anchor"; 15]
            .into_iter()
            .chain(["store"])
            .collect::<Vec<_>>(),
        "pitr-mark-read" => vec!["mark"],
        "pitr-fill-read" => vec!["fill"],
        "pitr-space-reads" => vec!["start", "threads", "clear", "clear", "clear"],
        "pitr-one-space" | "pitr-many-space" | "pitr-anchor-mark-row-primitives" => vec!["apply"],
        _ => panic!("unknown trusted row probe {name}"),
    };
    let mut count = 0;
    let mut cases = reads.chunks_exact(1 + kinds.len());
    for (case, observations) in cases.by_ref().enumerate() {
        let context = format!("{name} fixture {case}");
        let built = check_build(array(&observations[0]), &context);
        for (index, (&kind, observation)) in kinds.iter().zip(&observations[1..]).enumerate() {
            assert_eq!(observation[0], kind, "{context} observation {index}");
            let actual = &observation[1];
            match kind {
                "anchor" => {
                    let above = if index == 0 {
                        built.anchor
                    } else {
                        Some(index as u64 - 1)
                    };
                    assert_eq!(
                        optional_nat(&observation[2]),
                        above,
                        "{context}: anchor query"
                    );
                    assert_eq!(
                        *actual,
                        json!([built.anchor, built.newest(), built.lowest_above(above)]),
                        "{context}: anchor view at {above:?}"
                    );
                }
                "store" => {
                    let asked = array(actual);
                    assert_eq!(asked.len(), 1, "{context}: store view count");
                    let view = array(&asked[0]);
                    let batch = HoleMessage::read(&observation[2]);
                    assert_eq!(
                        view[..3],
                        [
                            json!(built.anchor),
                            json!(built.newest()),
                            json!(built.lowest_above(built.anchor))
                        ],
                        "{context}: store anchor facts"
                    );
                    if flag(&observation[3]) {
                        assert_eq!(
                            view[3],
                            json!(built.lowest_above(Some(batch.id))),
                            "{context}: first hole above the batch"
                        );
                        let threads = if built.anchor.is_none() {
                            built.threads()
                        } else {
                            vec![]
                        };
                        assert_eq!(
                            sorted_json_rows(&view[4]),
                            sorted_json_rows(&json!(threads)),
                            "{context}: store thread marks"
                        );
                    }
                    let items: Vec<_> = array(&view[5]).iter().map(normalize_index_item).collect();
                    assert_eq!(items, [built.item(&batch)], "{context}: store items");
                }
                "mark" => {
                    let thread = nat(&observation[2]);
                    assert_eq!(
                        optional_nat(&actual[0]),
                        built.anchor,
                        "{context}: mark anchor"
                    );
                    assert_eq!(nat(&actual[1]), built.mark(thread), "{context}: mark");
                    assert_eq!(
                        ordered_ranges(ranges(&actual[2])),
                        ordered_ranges(ranges(&observation[3])),
                        "{context}: closed ranges"
                    );
                    assert_eq!(
                        ordered_ranges(ranges(&actual[3])).as_slice(),
                        built.holes([thread, 0, 0]),
                        "{context}: thread holes"
                    );
                }
                "fill" => {
                    let state = TrustedRows::read(&observation[2]);
                    let page: Vec<_> = array(&observation[3])
                        .iter()
                        .map(HoleMessage::read)
                        .collect();
                    let expected_space = [
                        [0, 0, 0],
                        [0, 4, 0],
                        [11, 0, 0],
                        [11, 4, 0],
                        [0, 0, 2],
                        [0, 4, 2],
                        [11, 0, 2],
                    ][nat(&observation[5]) as usize];
                    let space_newest = state
                        .messages
                        .values()
                        .rev()
                        .find(|msg| msg.in_space(expected_space))
                        .map(|msg| msg.id);
                    let [thread, tag, custom] = expected_space;
                    let mark = if tag == 0 && custom == 0 {
                        state.mark(thread)
                    } else {
                        0
                    };
                    let observed_floor = optional_nat(&actual[0])
                        .unwrap_or(0)
                        .max(optional_nat(&actual[4]).unwrap_or(0))
                        .max(nat(&actual[5]));
                    let expected_floor = state
                        .anchor
                        .unwrap_or(0)
                        .max(space_newest.unwrap_or(0))
                        .max(mark);
                    assert_eq!(observed_floor, expected_floor, "{context}: fill floor");
                    let items: Vec<_> =
                        array(&actual[7]).iter().map(normalize_index_item).collect();
                    let expected_items: Vec<_> = page.iter().map(|msg| state.item(msg)).collect();
                    assert_eq!(items, expected_items, "{context}: fill items");
                    assert_eq!(
                        array(actual)[..4],
                        [
                            json!(state.anchor),
                            json!(state.newest()),
                            json!(state.lowest_above(state.anchor)),
                            json!(expected_space)
                        ],
                        "{context}: fill anchor facts and space"
                    );
                    assert_eq!(actual[5], json!(mark), "{context}: fill mark");
                    assert_eq!(actual[6], observation[4], "{context}: fill page range");
                }
                "start" => {
                    let spaces: Vec<_> =
                        built.spaces.keys().filter(|space| space[2] == 0).collect();
                    assert_eq!(
                        sorted_json_rows(actual),
                        sorted_json_rows(&json!(spaces)),
                        "{context}: start spaces"
                    );
                }
                "threads" => assert_eq!(
                    sorted_json_rows(actual),
                    sorted_json_rows(&json!(built.threads())),
                    "{context}: written thread marks"
                ),
                "clear" => {
                    let thread = nat(&observation[2]);
                    assert_eq!(
                        optional_nat(&actual[0]),
                        built.anchor,
                        "{context}: clear anchor"
                    );
                    assert_eq!(
                        optional_nat(&actual[1]),
                        built.newest(),
                        "{context}: clear newest"
                    );
                    let (threads, items): (Vec<_>, Vec<_>) = if thread == 0 {
                        (built.threads(), vec![])
                    } else {
                        (
                            vec![],
                            built
                                .messages
                                .values()
                                .filter(|msg| msg.thread == thread)
                                .map(|msg| msg.item(true))
                                .collect(),
                        )
                    };
                    assert_eq!(
                        sorted_json_rows(&actual[2]),
                        sorted_json_rows(&json!(threads)),
                        "{context}: clear thread marks"
                    );
                    let mut actual_items: Vec<_> =
                        array(&actual[3]).iter().map(normalize_index_item).collect();
                    actual_items.sort_by_key(|item| nat(&item[0]));
                    assert_eq!(actual_items, items, "{context}: clear items");
                }
                "apply" => {
                    let mut expected = built.clone();
                    let primitive = string(&observation[2]);
                    expected.apply(primitive);
                    let context = format!("{context}: {primitive}");
                    let actual = TrustedRows::read(actual);
                    actual.same_state(&expected, &context);
                    check_snapshot(&observation[3], &observation[4], &context);
                    count += 1;
                }
                _ => unreachable!(),
            }
            count += 1;
        }
    }
    assert!(cases.remainder().is_empty(), "{name}: incomplete batch");
    json!([count, []])
}

// MARK: - Group 1: IndexMovesTests (13)

#[test]
fn im_restore_held_pinned_holes_pinned_space() {
    let row = json!(["[]", "[11-19]", "[]", "[11-19]", 0]);
    p2c_case(
        "P2C-IM-01",
        "im-restore-held-pinned",
        json!([row, row, row]),
    );
}

#[test]
fn im_restore_held_custom_tag_holes_space() {
    let row = json!(["[]", "[11-19]", 0]);
    p2c_case(
        "P2C-IM-02",
        "im-restore-held-custom",
        json!([row, row, row]),
    );
}

#[test]
fn im_restore_held_main_fill_holes_pinned_below_page() {
    let row = json!(["[]", "[11-29]", "[11-24]", "[]", "[11-24]", 0]);
    p2c_case(
        "P2C-IM-03",
        "im-restore-held-main-fill",
        json!([row, row, row]),
    );
}

#[test]
fn im_restore_held_dialog_top_pinned_holes_pinned() {
    let row = json!(["[11-19]", "[11-19]", 0]);
    p2c_case(
        "P2C-IM-04",
        "im-restore-held-dialog-top",
        json!([row, row, row]),
    );
}

#[test]
fn im_restore_held_in_order_or_unpinned_holes_nothing() {
    let row = json!(["[]", "[]", "[]", 0]);
    p2c_case(
        "P2C-IM-05",
        "im-restore-held-in-order-or-unpinned",
        json!([row, row, row]),
    );
}

#[test]
fn im_custom_tag_space_holes_below_random() {
    let row = json!(["[11-19]", "[11-19]", "[11-19]", false, 0]);
    p2c_case(
        "P2C-IM-06",
        "im-custom-tag-holes-below-random",
        json!([row, row]),
    );
}

#[test]
fn im_custom_tag_space_seeded_once_after_upgrade() {
    let row = json!([false, true, "[1-60]", "[11-29]", 0]);
    p2c_case(
        "P2C-IM-07",
        "im-custom-tag-seeded-once-after-upgrade",
        json!([row, row]),
    );
}

#[test]
fn im_in_order_delivery_clears_custom_space() {
    let row = json!(["[1-60]", true, "[1-10,13-60]", "[1-10,13-60]", 0]);
    p2c_case(
        "P2C-IM-08",
        "im-in-order-clears-custom-space",
        json!([row, row]),
    );
}

#[test]
fn im_interactive_clear_removes_holes_to_top_and_raises_anchor() {
    p2c_observe(
        "P2C-IM-09",
        "im-interactive-clear-to-top",
        json!([true, true, "[25-30]", "[25-30]", "[]", true, 20, false, false]),
    );
}

#[test]
fn im_deleting_chat_holes_whole_history() {
    p2c_case(
        "P2C-IM-10",
        "im-deleting-chat-holes-whole-history",
        json!(["[1-18]", "[1-18]", "[1-18]", true, true, 10, 10, false, false, false]),
    );
}

#[test]
fn im_thread_clear_holes_only_deleted_range() {
    p2c_case(
        "P2C-IM-11",
        "im-thread-clear-holes-deleted-range",
        json!(["[]", "[13-17]", "[13-17]", "[]", true, true, true, true, false, false]),
    );
}

#[test]
fn im_date_range_clear_holes_deleted_range() {
    p2c_case(
        "P2C-IM-12",
        "im-date-range-clear-holes-deleted-range",
        json!(["[13-15]", true, false, false, false, true]),
    );
}

#[test]
fn im_group_created_removes_every_hole_below() {
    p2c_case(
        "P2C-IM-13",
        "im-group-created-removes-every-hole-below",
        json!(["[20-40]", "[20-40]", "[20-60]"]),
    );
}

// MARK: - Group 2: IndexSideBySideTests (4)

#[test]
fn sbs_checked_mode_agrees_on_every_rule() {
    p2c_observe(
        "P2C-SBS-01",
        "sbs-checked-every-rule",
        json!([0, true, true, 35, true]),
    );
}

#[test]
fn sbs_checked_mode_seeds_fresh_space_once() {
    p2c_observe(
        "P2C-SBS-02",
        "sbs-checked-seeds-fresh-space-once",
        json!([0, true, true, true, true]),
    );
}

#[test]
fn sbs_checked_mode_leaves_repeated_id_in_two_threads_unchecked() {
    p2c_observe(
        "P2C-SBS-03",
        "sbs-checked-repeated-id-two-threads-unchecked",
        json!([0, true, false, true]),
    );
}

#[test]
fn sbs_checked_mode_checks_only_anchored_chats() {
    p2c_case(
        "P2C-SBS-04",
        "sbs-checked-only-anchored",
        json!([0, ["raiseAnchor", "inOrder"]]),
    );
}

// MARK: - Group 3: MessageCounterConversionTests (5)

#[test]
fn mcc_old_summaries_become_keys() {
    p2c_case(
        "P2C-MCC-01",
        "mcc-old-summaries-become-keys",
        json!([
            [2, 0, null, false],
            [[1, 10]],
            [1, 0, null, false],
            [[1, 5]],
            true,
            true
        ]),
    );
}

#[test]
fn mcc_key_with_stats_is_kept() {
    p2c_case(
        "P2C-MCC-02",
        "mcc-key-with-stats-is-kept",
        json!([[5, 0, null, true], true]),
    );
}

#[test]
fn mcc_tags_are_stripped() {
    p2c_case(
        "P2C-MCC-03",
        "mcc-tags-are-stripped",
        json!([true, true, false, 0, false, 1]),
    );
}

#[test]
fn mcc_conversion_runs_once() {
    p2c_case("P2C-MCC-04", "mcc-conversion-runs-once", json!([true, 2]));
}

#[test]
fn mcc_converted_count_shows_before_confirmed() {
    p2c_case(
        "P2C-MCC-05",
        "mcc-converted-count-shows-before-confirmed",
        json!([[3, 0, null, false]]),
    );
}

// MARK: - Group 4: MessageCounterStatsViewTests (2)

#[test]
fn mcsv_stats_view_sees_each_change() {
    p2c_case("P2C-MCSV-01", "mcsv-sees-each-change", json!([true, 3, 4]));
}

#[test]
fn mcsv_stats_view_ignores_other_keys() {
    p2c_case(
        "P2C-MCSV-02",
        "mcsv-ignores-other-keys",
        json!([2, 2, true, 1]),
    );
}

// MARK: - Group 5: MessageCountersIndexTests (10)

#[test]
fn mci_keys_where_lists_every_key_filter_takes() {
    p2c_case(
        "P2C-MCI-01",
        "mci-keys-where",
        json!([["1/-/1", "2/-/2", "2/7/4"], ["2/-/2"]]),
    );
}

#[test]
fn mci_change_after_mark_is_seen() {
    p2c_case(
        "P2C-MCI-02",
        "mci-change-after-mark",
        json!([false, true, false, false]),
    );
}

#[test]
fn mci_touch_moves_version_only() {
    p2c_observe(
        "P2C-MCI-03",
        "mci-touch-moves-version-only",
        json!([true, true, true, [[1, 100]], true]),
    );
}

#[test]
fn mci_change_in_checking_tx_not_seen() {
    p2c_case(
        "P2C-MCI-04",
        "mci-change-in-checking-tx-not-seen",
        json!([false, true]),
    );
}

#[test]
fn mci_version_moves_with_membership_not_confirmation() {
    p2c_case(
        "P2C-MCI-05",
        "mci-version-moves-with-membership-not-confirmation",
        json!([1, 2, 2]),
    );
}

#[test]
fn mci_member_that_stops_counts_minus_one() {
    p2c_case(
        "P2C-MCI-06",
        "mci-member-stops-counts-minus-one",
        json!([3, null]),
    );
}

#[test]
fn mci_unknown_non_member_in_hole_with_counted_unconfirms() {
    p2c_case(
        "P2C-MCI-07",
        "mci-unknown-non-member-with-counted-unconfirms",
        json!([false, 3]),
    );
}

#[test]
fn mci_unknown_non_member_in_hole_nothing_uncounted_stays_confirmed() {
    p2c_case(
        "P2C-MCI-08",
        "mci-unknown-non-member-nothing-uncounted-stays-confirmed",
        json!([[1, 1, 90, true]]),
    );
}

#[test]
fn mci_filling_last_hole_makes_count_exact() {
    p2c_case(
        "P2C-MCI-09",
        "mci-filling-last-hole-exact",
        json!([[], 1, 1]),
    );
}

#[test]
fn mci_fill_with_count_confirms() {
    p2c_case(
        "P2C-MCI-10",
        "mci-fill-with-count-confirms",
        json!([[[1, 29]], [4, 1, 40, true]]),
    );
}

// MARK: - Group 6: MessageCountersReferenceTests (2)

#[test]
fn mcr_stats_and_keys_survive_memory_cache_clear() {
    p2c_observe(
        "P2C-MCR-01",
        "mcr-survive-cache-clear",
        json!([[3, 1, 120, true], true, [[1, 100]], 4]),
    );
}

#[test]
fn mcr_random_sessions_agree_with_server() {
    p2c_observe("P2C-MCR-02", "mcr-random-sessions", json!([4588, true, []]));
}

// MARK: - Group 7: MessageHistoryReadStateTableTests (9)

#[test]
fn rst_delete_more_unread_stores_zero_and_invalidates() {
    p2c_case("P2C-RST-01", "rst-delete-more-unread", json!([true, 0, 0]));
}

#[test]
fn rst_delete_fewer_unread_subtracts() {
    p2c_case(
        "P2C-RST-02",
        "rst-delete-fewer-unread",
        json!([false, 2, 2]),
    );
}

#[test]
fn rst_interactive_read_past_stored_top_at_server_top() {
    p2c_case(
        "P2C-RST-03",
        "rst-interactive-past-stored-at-server-top",
        json!([0, ["idBased", 12, 0, 12, 0, false], true, 0]),
    );
}

#[test]
fn rst_interactive_read_past_stored_top_short_of_server_top() {
    p2c_case(
        "P2C-RST-04",
        "rst-interactive-past-stored-short-of-server",
        json!([2]),
    );
}

#[test]
fn rst_interactive_read_below_mark_leaves_in_place() {
    p2c_case("P2C-RST-05", "rst-interactive-below-mark", json!([true, 1]));
}

#[test]
fn rst_server_read_past_stored_top_subtracts_stored() {
    p2c_case(
        "P2C-RST-06",
        "rst-server-read-past-stored-top",
        json!([1, false]),
    );
}

#[test]
fn rst_remove_more_unread_leaves_zero_and_schedules_validation() {
    p2c_case(
        "P2C-RST-07",
        "rst-remove-more-unread-schedules-validation",
        json!([null, 0, "validate"]),
    );
}

#[test]
fn rst_older_incoming_read_never_lowers_local_mark() {
    p2c_case(
        "P2C-RST-08",
        "rst-older-incoming-never-lowers-mark",
        json!([25, 0]),
    );
}

#[test]
fn rst_read_over_maximal_mark_clears_without_overflow() {
    p2c_case(
        "P2C-RST-09",
        "rst-read-over-maximal-mark",
        json!([["idBased", 2147483647, 0, 30, 0, false], true, 0]),
    );
}

// MARK: - Group 8: NonMemberChannelReadStateTests (6)

#[test]
fn nmc_posts_after_non_member_state_not_counted() {
    p2c_case("P2C-NMC-01", "nmc-posts-non-member-not-counted", json!([0]));
}

#[test]
fn nmc_posts_after_legacy_reset_counted() {
    p2c_case("P2C-NMC-02", "nmc-posts-legacy-reset-counted", json!([8]));
}

#[test]
fn nmc_history_view_non_member_no_read_index() {
    p2c_case(
        "P2C-NMC-03",
        "nmc-history-view-non-member",
        json!([5, true]),
    );
}

#[test]
fn nmc_history_view_legacy_reset_has_read_index() {
    p2c_case(
        "P2C-NMC-04",
        "nmc-history-view-legacy-reset",
        json!([5, true]),
    );
}

#[test]
fn nmc_interactive_read_non_member_schedules_push() {
    p2c_case(
        "P2C-NMC-05",
        "nmc-interactive-read-schedules-push",
        json!([true, "push"]),
    );
}

#[test]
fn nmc_server_reset_replaces_non_member_state() {
    p2c_observe(
        "P2C-NMC-06",
        "nmc-server-reset-replaces",
        json!([["idBased", 0, 0, 6, 5, false], true, 6]),
    );
}

// MARK: - Group 9: ProvedIndexRulesTests (20)

#[test]
fn pir_index_answers_through_bindings() {
    p2c_case(
        "P2C-PIR-01",
        "pir-index-bindings",
        json!([["setAnchor 12", "add 0/0 13-19", "noteStored 20"]]),
    );
}

#[test]
fn pir_every_decision_answers_through_bindings() {
    p2c_case(
        "P2C-PIR-02",
        "pir-every-decision-bindings",
        json!([
            ["addEverywhere 3-5"],
            ["addThreadEverywhere 11 3-5"],
            ["addIn 11/4 3-5"],
            [],
            ["removeEverywhere 3-5"],
            ["removeThreadEverywhere 11 3-5"],
            ["removeIn 11/4 3-5"],
            ["addEverywhere 2-9", "add 11/0 5-9", "addThreadTags 11 2-9"],
            [
                "removeEverywhere 1-4",
                "removeIn 0/4 1-4",
                "removeIn 11/0 1-4"
            ],
            ["removeThreadEverywhere 11 1-4"],
            ["setAnchor 5"],
            ["setAnchor 4", "setAnchor 6"],
            ["setMark 11 7"],
            [],
            ["add 0/4 4-8"],
            ["noteStored 9"],
            ["add 0/0 4-8", "noteStored 9"],
            [
                "noteCleared",
                "removeEverywhere 1-9",
                "removeWritten 1-9",
                "dropMarks 0",
                "setAnchor 9"
            ],
            ["noteCleared", "dropMarks 0"],
            ["dropMarks 0", "addEverywhere 1-7", "noteCleared"],
            [
                "dropMarks 11",
                "add 0/0 5-5",
                "add 11/0 5-5",
                "add 11/4 5-5",
                "add 0/4 5-5",
                "noteDeleted 5"
            ],
            ["setAnchor 5"],
            ["noteStored 7", "add 0/0 1-6", "addIn 11/0 3-4"],
            [
                "setAnchor 3",
                "noteStored 12",
                "noteStored 13",
                "add 0/0 4-11",
                "add 0/0 4-12",
                "addIn 11/0 8-9"
            ],
            [
                "setAnchor 3",
                "noteStored 12",
                "noteStored 13",
                "add 0/0 4-11",
                "add 0/0 4-12",
                "addIn 11/0 9-9"
            ]
        ]),
    );
}

#[test]
fn pir_view_reads_anchor_after_seed() {
    p2c_observe(
        "P2C-PIR-03",
        "pir-view-anchor-after-seed",
        json!([
            true,
            0,
            1,
            3,
            null,
            ["add 0/0 4-6", "noteStored 7"],
            true,
            true
        ]),
    );
}

#[test]
fn pir_view_reads_newest_before_rows() {
    p2c_observe(
        "P2C-PIR-04",
        "pir-view-newest-before-rows",
        json!([
            true,
            0,
            2,
            10,
            12,
            null,
            ["setAnchor 12", "add 0/0 13-19", "noteStored 20"],
            true,
            true
        ]),
    );
}

#[test]
fn pir_view_reads_lowest_hole_above_anchor() {
    p2c_observe(
        "P2C-PIR-05",
        "pir-view-lowest-hole-above-anchor",
        json!([
            true,
            0,
            2,
            10,
            14,
            12,
            ["setAnchor 11", "add 0/0 12-29", "noteStored 30"],
            true,
            true
        ]),
    );
}

#[test]
fn pir_view_reads_lowest_hole_above_batch() {
    p2c_observe(
        "P2C-PIR-06",
        "pir-view-lowest-hole-above-batch",
        json!([
            true,
            0,
            3,
            5,
            20,
            6,
            14,
            [
                "removeEverywhere 6-10",
                "noteStored 6",
                "noteStored 7",
                "noteStored 8",
                "noteStored 9",
                "noteStored 10",
                "setAnchor 10",
                "setAnchor 13"
            ],
            true,
            true
        ]),
    );
}

#[test]
fn pir_view_reads_threads_and_marks_without_anchor() {
    p2c_observe(
        "P2C-PIR-07",
        "pir-view-threads-and-marks-without-anchor",
        json!([
            true,
            0,
            2,
            0,
            null,
            null,
            ["7:3", "9:0", "11:0"],
            [
                "addEverywhere 1-9",
                "add 7/0 4-9",
                "addThreadTags 7 1-9",
                "add 9/0 1-9",
                "addThreadTags 9 1-9",
                "add 11/0 1-9",
                "addThreadTags 11 1-9"
            ],
            true,
            true
        ]),
    );
}

#[test]
fn pir_apply_adds_below_message_in_every_space() {
    p2c_observe(
        "P2C-PIR-08",
        "pir-apply-adds-below-message-every-space",
        json!([
            true,
            0,
            2,
            [[2, 4]],
            [
                "add 0/0 4-8",
                "noteStored 9",
                "add 7/0 4-8",
                "add 7/2 4-8",
                "add 7/4 4-8",
                "add 0/2 4-8",
                "add 0/4 4-8"
            ],
            true
        ]),
    );
}

#[test]
fn pir_apply_add_everywhere_records_hole_addition() {
    p2c_observe(
        "P2C-PIR-09",
        "pir-apply-add-everywhere-records-addition",
        json!([true, 0, 1, "addEverywhere 1-4", true, true]),
    );
}

#[test]
fn pir_apply_removes_over_in_order_batch() {
    p2c_observe(
        "P2C-PIR-10",
        "pir-apply-removes-over-in-order-batch",
        json!([
            true,
            0,
            3,
            [false, false, false, false, false, false, true],
            [
                "removeEverywhere 4-10",
                "removeThreadEverywhere 7 4-10",
                "removeThreadEverywhere 7 4-10",
                "removeThreadEverywhere 7 4-10",
                "removeThreadEverywhere 7 4-10",
                "noteStored 4",
                "noteStored 5",
                "noteStored 6",
                "noteStored 7",
                "noteStored 8",
                "noteStored 9",
                "setAnchor 10",
                "removeEverywhere 10-2147483646"
            ],
            true
        ]),
    );
}

#[test]
fn pir_apply_set_anchor() {
    p2c_observe(
        "P2C-PIR-11",
        "pir-apply-set-anchor",
        json!([true, 0, 2, [true], ["setAnchor 6"], true, true]),
    );
}

#[test]
fn pir_apply_empty_range_writes_nothing() {
    p2c_observe(
        "P2C-PIR-12",
        "pir-apply-empty-range-writes-nothing",
        json!([
            true,
            0,
            2,
            [
                "add 0/0 1-0",
                "noteStored 1",
                "add 7/0 1-0",
                "add 7/2 1-0",
                "add 0/2 1-0"
            ],
            true,
            true,
            true
        ]),
    );
}

#[test]
fn pir_every_rule_kind_decided_by_lean() {
    p2c_observe(
        "P2C-PIR-13",
        "pir-every-rule-kind-decided-by-lean",
        json!([
            true,
            0,
            [
                "closeRange",
                "raiseAnchor",
                "closeRange",
                "raiseAnchor",
                "inOrder",
                "random",
                "upper",
                "fill",
                "random",
                "addHole",
                "addHole",
                "addHole",
                "addHoleEverywhere",
                "closeRange",
                "closeRange",
                "historyStart",
                "raiseAnchor",
                "historyStart",
                "raiseAnchor",
                "retag",
                "sentInPlace",
                "raiseAnchor",
                "sentInPlace",
                "raiseAnchor",
                "raiseMark",
                "clear",
                "clear",
                "clearTo",
                "raiseAnchor",
                "writeAnchor",
                "raiseAnchor",
                "writeAnchor",
                "random",
                "writeAnchor",
                "writeAnchor"
            ],
            true
        ]),
    );
}

#[test]
fn pir_fill_mark_raise_initializes_thread_where_swift_reads() {
    p2c_observe(
        "P2C-PIR-14",
        "pir-fill-mark-raise-initializes-thread",
        json!([true, 0, [["setMark 2 6"], ["setMark 3 6"]], true, true]),
    );
}

#[test]
fn pir_mixed_batch_decides_per_chat() {
    p2c_observe(
        "P2C-PIR-15",
        "pir-mixed-batch-decides-per-chat",
        json!([
            true,
            0,
            8,
            ["random 1/0: [5, 9]", "random 2/0: [4]"],
            ["inOrder 1/0: [10, 11]", "inOrder 2/0: [5]"],
            ["upper 1/0: [14]", "upper 2/0: [8]"],
            ["fill 1/0: [12]", "fill 2/0: [6]"]
        ]),
    );
}

#[test]
fn pir_edge_ids_write_nothing_extra() {
    p2c_observe(
        "P2C-PIR-16",
        "pir-edge-ids-write-nothing-extra",
        json!([
            true,
            0,
            [
                [
                    "addEverywhere 1-0",
                    "noteStored 1",
                    "noteStored 2",
                    "noteStored 3",
                    "noteStored 4",
                    "noteStored 5",
                    "setAnchor 5",
                    "removeEverywhere 5-2147483646"
                ],
                [],
                ["add 0/0 6-5", "noteStored 6", "setAnchor 6"],
                ["add 0/0 7-2147483645", "noteStored 2147483646"],
                [
                    "removeEverywhere 7-2147483646",
                    "setAnchor 2147483646",
                    "removeEverywhere 2147483646-2147483646"
                ]
            ],
            true,
            true
        ]),
    );
}

#[test]
fn pir_thread_ids_round_trip() {
    p2c_observe(
        "P2C-PIR-17",
        "pir-thread-ids-round-trip",
        json!([
            true,
            0,
            4,
            [1099511627783_i64, 0],
            [1099511627783_i64],
            true,
            true,
            true
        ]),
    );
}

#[test]
fn pir_newest_is_highest_id_whatever_date() {
    p2c_observe(
        "P2C-PIR-18",
        "pir-newest-highest-id-whatever-date",
        json!([
            true,
            0,
            ["add 0/0 11-10", "noteStored 11", "setAnchor 11"],
            true
        ]),
    );
}

#[test]
fn pir_benchmark_large_chat() {
    p2c_observe(
        "P2C-PIR-19",
        "pir-benchmark-large-chat",
        json!([0, 20, true, true]),
    );
}

#[test]
fn pir_benchmark_every_rule() {
    p2c_observe(
        "P2C-PIR-20",
        "pir-benchmark-every-rule",
        json!([[], 0, [], 0, [], true, true]),
    );
}

// MARK: - Group 10: ProvedIndexTrustedRowsTests (8)

#[test]
fn pitr_harness_counts_what_it_builds() {
    p2c_case("P2C-PITR-01", "pitr-harness-counts", json!([2510, 64, 29]));
}

#[test]
fn pitr_hole_reads_are_models_views() {
    let mut rows = vec![];
    for (i, (start, end)) in [
        (0, 1004),
        (1004, 2008),
        (2008, 3012),
        (3012, 4016),
        (4016, 5020),
    ]
    .into_iter()
    .enumerate()
    {
        if i > 0 {
            push(
                &mut rows,
                "P2C-PITR-02",
                json!(["restart"]),
                json!([]),
                json!([]),
            );
        }
        push(
            &mut rows,
            "P2C-PITR-02",
            json!(["p2indexc", "pitr-hole-reads", start, end]),
            json!([16064, []]),
            json!([]),
        );
    }
    p2c_observe_rows(rows);
}

#[test]
fn pitr_mark_read_is_models_view() {
    p2c_observe("P2C-PITR-03", "pitr-mark-read", json!([2536, []]));
}

#[test]
fn pitr_fill_read_is_models_view() {
    let mut rows = vec![];
    for space_idx in 0..7 {
        if space_idx > 0 {
            push(
                &mut rows,
                "P2C-PITR-04",
                json!(["restart"]),
                json!([]),
                json!([]),
            );
        }
        push(
            &mut rows,
            "P2C-PITR-04",
            json!(["p2indexc", "pitr-fill-read", space_idx]),
            json!([256, []]),
            json!([]),
        );
    }
    p2c_observe_rows(rows);
}

#[test]
fn pitr_space_reads_are_models_views() {
    p2c_observe("P2C-PITR-05", "pitr-space-reads", json!([3840, []]));
}

#[test]
fn pitr_one_space_primitives_are_apply() {
    let mut rows = vec![];
    let mut first = true;
    for make in ["add", "addIn", "removeIn"] {
        for group in ["main", "threadOwn", "custom"] {
            for (start, end) in [(0, 16), (16, 32), (32, 48), (48, 64)] {
                if !first {
                    push(
                        &mut rows,
                        "P2C-PITR-06",
                        json!(["restart"]),
                        json!([]),
                        json!([]),
                    );
                }
                first = false;
                push(
                    &mut rows,
                    "P2C-PITR-06",
                    json!(["p2indexc", "pitr-one-space", make, group, start, end]),
                    json!([928, []]),
                    json!([]),
                );
            }
        }
        for (other, expected) in [("other1", 1024), ("other2", 1024), ("other3", 232)] {
            push(
                &mut rows,
                "P2C-PITR-06",
                json!(["restart"]),
                json!([]),
                json!([]),
            );
            push(
                &mut rows,
                "P2C-PITR-06",
                json!(["p2indexc", "pitr-one-space", make, other]),
                json!([expected, []]),
                json!([]),
            );
        }
    }
    p2c_observe_rows(rows);
}

#[test]
fn pitr_many_space_primitives_are_apply() {
    let mut rows = vec![];
    for (group, expected) in [
        (0, 1024),
        (1, 608),
        (2, 1024),
        (3, 1024),
        (4, 1024),
        (5, 1024),
        (6, 512),
    ] {
        if group > 0 {
            push(
                &mut rows,
                "P2C-PITR-07",
                json!(["restart"]),
                json!([]),
                json!([]),
            );
        }
        push(
            &mut rows,
            "P2C-PITR-07",
            json!(["p2indexc", "pitr-many-space", group]),
            json!([expected, []]),
            json!([]),
        );
    }
    p2c_observe_rows(rows);
}

#[test]
fn pitr_anchor_mark_and_row_primitives_are_apply() {
    p2c_observe(
        "P2C-PITR-08",
        "pitr-anchor-mark-row-primitives",
        json!([110, []]),
    );
}

// MARK: - Group 11: ThreadTagHoleSpacesTests (6)

#[test]
fn tths_topics_tag_space_seeded_at_first_read() {
    p2c_case(
        "P2C-TTHS-01",
        "tths-seeded-at-first-read",
        json!(["[1-100]", false, "[1-100]", true, false]),
    );
}

#[test]
fn tths_thread_hole_reaches_only_seeded_tags() {
    p2c_case(
        "P2C-TTHS-02",
        "tths-thread-hole-reaches-only-seeded",
        json!(["[]", "[10-11,15-20]", "[10-11,15-20]", false, "[1-100]"]),
    );
}

#[test]
fn tths_out_of_order_store_holes_only_seeded_tags() {
    p2c_case(
        "P2C-TTHS-03",
        "tths-out-of-order-holes-only-seeded",
        json!(["[11-29]", "[11-29]", "[]", false, "[1-100]"]),
    );
}

#[test]
fn tths_gap_reaches_only_seeded_tags() {
    p2c_case(
        "P2C-TTHS-04",
        "tths-gap-reaches-only-seeded",
        json!(["[10-20]", "[10-20]", false]),
    );
}

#[test]
fn tths_write_naming_tag_space_seeds_it_first() {
    p2c_case(
        "P2C-TTHS-05",
        "tths-write-naming-tag-seeds-first",
        json!(["[1-100]", false, true, "[51-100]", true, "[1-100]"]),
    );
}

#[test]
fn tths_tag_space_seeded_once_across_upgrade_and_reopen() {
    p2c_case(
        "P2C-TTHS-06",
        "tths-seeded-once-upgrade-reopen",
        json!(["[1-100]", "[1-100]", false, "[1-100]", "[]", "[]"]),
    );
}

use super::*;

type Sequence = Vec<(Value, Value)>;

pub(super) fn sequence(domain: u8, seed: u64) -> Vec<(Value, Value)> {
    let mut rng = Rng::new(seed);
    match domain {
        5 => holes(&mut rng, seed),
        6 => tags(&mut rng, seed),
        7 => read_state(&mut rng, seed),
        8 => chats(&mut rng, seed),
        9 => queues(&mut rng, seed),
        10 => peers(&mut rng, seed),
        _ => unreachable!("unsupported social domain {domain}"),
    }
}

fn transaction(header: Value, actions: Vec<Value>, reads: Vec<Value>) -> (Value, Value) {
    let mut op = header.as_array().unwrap().clone();
    op.extend(actions);
    (Value::Array(op), Value::Array(reads))
}

fn restart(steps: &mut Sequence, seed: u64) {
    if seed % 16 == 0 {
        steps.push((json!(["restart"]), json!([])));
    }
}

fn intervals(ids: impl IntoIterator<Item = i32>) -> Vec<[i32; 2]> {
    let mut ranges: Vec<[i32; 2]> = Vec::new();
    for id in ids {
        match ranges.last_mut() {
            Some(last) if last[1] + 1 == id => last[1] = id,
            _ => ranges.push([id, id]),
        }
    }
    ranges
}

fn holes(rng: &mut Rng, seed: u64) -> Sequence {
    let peer = 900 + rng.pick(4096);
    let base = 20 + rng.pick(1024) as i32;
    let gap = base + 3 + rng.pick(5) as i32;
    let end = gap + 3 + rng.pick(5) as i32;
    let split = gap + rng.pick(3) as i32 - 1;
    let mut spaces: [BTreeSet<i32>; 2] = Default::default();
    let snapshot = |spaces: &[BTreeSet<i32>; 2], from, through, probe| {
        let contained = intervals(spaces[0].iter().copied())
            .into_iter()
            .find(|[lower, upper]| (*lower..=*upper).contains(&probe))
            .map_or_else(|| json!({}), |range| json!({".everywhere": range}));
        [
            json!(["list", peer, 0, null, [], from, through]),
            json!(["list", peer, 1, null, [], from, through]),
            json!(["contains", peer, 0, null, probe]),
        ]
        .into_iter()
        .zip([
            json!(intervals(spaces[0].range(from..=through).copied())),
            json!(intervals(spaces[1].range(from..=through).copied())),
            contained,
        ])
        .unzip::<Value, Value, Vec<_>, Vec<_>>()
    };
    let (mut actions, reads) = snapshot(&spaces, base, end, gap);
    actions.splice(
        0..0,
        (0..2).map(|ns| json!(["close", peer, ns, null, [], 1, i32::MAX - 1])),
    );
    let mut steps = vec![transaction(json!(["holes", "tx"]), actions, reads)];
    let mut opens = [(0, base, gap - 1), (0, gap + 1, end), (1, base, end)];
    opens.rotate_left(rng.pick(3));
    let mut mutations = opens
        .map(|(ns, from, through)| (true, ns, from, through))
        .to_vec();
    mutations.extend([
        (true, 0, gap, gap),
        (false, 0, split, split + rng.pick(2) as i32),
        (false, 1, end + 1, end + 3),
    ]);
    if rng.pick(2) == 0 {
        mutations.push((true, 0, split, split));
    }
    for (open, ns, from, through) in mutations {
        let branch = &mut spaces[ns];
        if open {
            branch.extend(from..=through);
        } else {
            for id in from..=through {
                branch.remove(&id);
            }
        }
        let action = if open { "open" } else { "close" };
        let (mut actions, reads) = snapshot(&spaces, base - 1, end + 1, from);
        actions.insert(0, json!([action, peer, ns, null, [], from, through]));
        steps.push(transaction(json!(["holes", "tx"]), actions, reads));
    }
    restart(&mut steps, seed);
    let (actions, reads) = snapshot(&spaces, base + 1, end - 1, split);
    steps.push(transaction(json!(["holes", "tx"]), actions, reads));
    steps
}

struct TaggedMessage {
    timestamp: i32,
    mask: u8,
    custom: Option<&'static str>,
    thread: Option<i32>,
}

impl TaggedMessage {
    fn fields(&self, id: i32) -> Value {
        let custom: Vec<_> = self.custom.into_iter().collect();
        json!([id, self.timestamp, self.mask, 0, 0, custom, self.thread])
    }
}

fn tags(rng: &mut Rng, seed: u64) -> Sequence {
    let peer = 100 + rng.pick(4096);
    let base = 1 + rng.pick(1024) as i32;
    let topic = 20 + rng.pick(12) as i32;
    let header = json!(["tags", peer, "tx"]);
    let mut messages = BTreeMap::<i32, TaggedMessage>::new();
    let snapshot =
        |messages: &BTreeMap<i32, TaggedMessage>, id, mask, thread: Option<i32>, limit| {
            let mut ordered: Vec<_> = messages.iter().collect();
            ordered.sort_by_key(|(&id, message)| (message.timestamp, id));
            let regular: Vec<_> = ordered
                .iter()
                .rev()
                .filter(|(_, m)| m.mask & mask != 0 && (thread.is_none() || m.thread == thread))
                .map(|(&id, _)| id)
                .collect();
            let custom: Vec<_> = ordered
                .iter()
                .rev()
                .filter(|(_, m)| {
                    m.custom == Some("00ff") && (thread.is_none() || m.thread == thread)
                })
                .take(limit)
                .map(|(&id, _)| id)
                .collect();
            (
                vec![
                    json!(["get", id]),
                    json!(["regular", mask, thread]),
                    json!(["custom", "00ff", thread, limit]),
                ],
                vec![
                    messages.get(&id).map_or(Value::Null, |m| m.fields(id)),
                    json!(regular),
                    json!(custom),
                ],
            )
        };
    let (actions, reads) = snapshot(&messages, base, 1, None, 2);
    let mut steps = vec![transaction(header.clone(), actions, reads)];
    for offset in 0..3 {
        let id = base + offset;
        let message = TaggedMessage {
            timestamp: 100 + rng.pick(400) as i32,
            mask: [1, 3, 5][rng.pick(3)],
            custom: Some("00ff"),
            thread: Some(topic + rng.pick(2) as i32),
        };
        let mut action = vec![json!("add")];
        action.extend(message.fields(id).as_array().unwrap().iter().cloned());
        messages.insert(id, message);
        let (mut actions, reads) = snapshot(&messages, id, 1, None, 1 + rng.pick(3));
        actions.insert(0, Value::Array(action));
        steps.push(transaction(header.clone(), actions, reads));
    }
    let edited = base + rng.pick(3) as i32;
    let mut deleted = base + rng.pick(2) as i32;
    if deleted >= edited {
        deleted += 1;
    }
    let replacement = TaggedMessage {
        timestamp: messages[&edited].timestamp,
        mask: 2,
        custom: Some("00ff00"),
        thread: Some(topic + 2),
    };
    let mut edit = vec![json!("edit")];
    edit.extend(
        replacement
            .fields(edited)
            .as_array()
            .unwrap()
            .iter()
            .cloned(),
    );
    edit.push(json!(edited));
    messages.insert(edited, replacement);
    let (mut actions, reads) = snapshot(&messages, edited, 1, None, 3);
    actions.insert(0, Value::Array(edit));
    steps.push(transaction(header.clone(), actions, reads));
    messages.remove(&deleted);
    let (mut actions, reads) = snapshot(&messages, deleted, 1, None, 3);
    actions.insert(0, json!(["delete", deleted]));
    steps.push(transaction(header.clone(), actions, reads));
    restart(&mut steps, seed);
    let (mut actions, mut reads) = snapshot(&messages, edited, 2, Some(topic + 2), 2);
    let (more_actions, more_reads) = snapshot(&messages, deleted, 1, None, 3);
    actions.extend(more_actions);
    reads.extend(more_reads);
    steps.push(transaction(header, actions, reads));
    steps
}

fn read_state(rng: &mut Rng, seed: u64) -> Sequence {
    let peer = 40 + rng.pick(8192);
    let first = 20 + rng.pick(1024) as i32;
    let mut incoming = first - 1;
    let mut outgoing = first - 2;
    let known = incoming;
    let mut marked = false;
    let mut messages = BTreeSet::new();
    let snapshot = |messages: &BTreeSet<i32>, incoming, outgoing, marked| {
        let count = messages.iter().filter(|&&id| id > incoming).count();
        let state = json!([
            count,
            marked,
            count > 0 || marked,
            [[0, incoming, outgoing, known, count, marked]]
        ]);
        (
            json!(["counters", "read", peer, 0]),
            json!([state, state, count]),
        )
    };
    let mut steps = vec![
        (json!(["counters", "read", peer, 0]), json!([null, null, 0])),
        (
            json!(["counters", "ids", peer, 0, incoming, outgoing, known, 0, marked]),
            json!([]),
        ),
    ];
    let added: Vec<_> = (first..first + 5 + rng.pick(4) as i32).collect();
    messages.extend(added.iter().copied());
    steps.push((json!(["counters", "add", peer, 0, added]), json!([])));
    steps.push(snapshot(&messages, incoming, outgoing, marked));
    incoming = first + 1 + rng.pick(3) as i32;
    steps.push((
        json!(["counters", "incoming", peer, 0, incoming]),
        json!([]),
    ));
    steps.push((json!(["counters", "incoming", peer, 0, first]), json!([])));
    outgoing = first + rng.pick(6) as i32;
    steps.push((
        json!(["counters", "outgoing", peer, 0, outgoing]),
        json!([]),
    ));
    let deleted = *messages.last().unwrap();
    messages.remove(&deleted);
    steps.push((
        json!(["counters", "delete", peer, 0, [deleted, deleted + 1]]),
        json!([]),
    ));
    marked = rng.pick(2) == 0;
    steps.push((
        json!(["counters", "mark", peer, 0, marked, false]),
        json!([]),
    ));
    steps.push(snapshot(&messages, incoming, outgoing, marked));
    restart(&mut steps, seed);
    let probe = first + rng.pick(7) as i32;
    steps.push((
        json!(["counters", "boundary", peer, 0, probe, 77]),
        json!([probe <= incoming, probe <= outgoing]),
    ));
    steps.push(snapshot(&messages, incoming, outgoing, marked));
    steps
}

fn chats(rng: &mut Rng, seed: u64) -> Sequence {
    let first = 100 + rng.pick(8192) as i32;
    let ids = [first, first + 1, first + 2, first + 3];
    let mut groups = [Some(0), Some(0), Some(0), Some(1)];
    let mut tops = ids.map(|_| (1, 100 + rng.pick(700) as i32));
    let mut pins = [None; 2];
    let header = json!(["chats", "tx"]);
    let page = |groups: &[Option<i32>; 4],
                tops: &[(i32, i32); 4],
                pins: &[Option<i32>; 2],
                count: usize| {
        let pages: Vec<_> = (0..2)
            .map(|group| {
                let mut rows: Vec<_> = ids
                    .iter()
                    .zip(groups.iter().zip(tops))
                    .filter(|(_, (position, _))| **position == Some(group))
                    .map(|(&id, (_, &(message, timestamp)))| {
                        let pin = pins
                            .iter()
                            .position(|&p| p == Some(id))
                            .map_or(-1, |p| p as i32);
                        [id, message, timestamp, pin]
                    })
                    .collect();
                rows.sort_by_key(|&[id, message, timestamp, pin]| {
                    (pin < 0, pin, -timestamp, -message, -id)
                });
                rows.truncate(count);
                let resolved: Vec<_> = rows.iter().map(|row| row[0]).collect();
                json!([rows, false, resolved])
            })
            .collect();
        transaction(
            header.clone(),
            vec![
                json!(["page", 0, count]),
                json!(["page", 1, count]),
                json!(["pins", 0]),
            ],
            vec![
                pages[0].clone(),
                pages[1].clone(),
                json!(pins.iter().flatten().collect::<Vec<_>>()),
            ],
        )
    };
    let mut steps = vec![transaction(
        header.clone(),
        vec![json!(["index", first]), json!(["page", 0, 3])],
        vec![Value::Null, json!([[], false, []])],
    )];
    let mut actions = Vec::new();
    for (index, peer) in ids.into_iter().enumerate() {
        actions.extend([
            json!(["peer", peer, format!("Chat {peer}")]),
            json!(["include", peer, groups[index], null]),
            json!(["message", peer, 1, tops[index].1, "initial"]),
        ]);
    }
    steps.push(transaction(header.clone(), actions, vec![]));
    steps.push(page(&groups, &tops, &pins, 2));
    let mut root = [0, 1, 2];
    root.rotate_left(rng.pick(3));
    if rng.pick(2) == 0 {
        root.swap(0, 1);
    }
    pins = [Some(ids[root[0]]), Some(ids[root[1]])];
    steps.push(transaction(
        header.clone(),
        vec![json!(["pin", 0, pins])],
        vec![],
    ));
    steps.push(page(&groups, &tops, &pins, 1 + rng.pick(3)));
    let moved = root[0];
    let excluded = root[2];
    let previous = tops[moved];
    tops[moved] = (2, 900 + rng.pick(300) as i32);
    groups[moved] = Some(1);
    groups[excluded] = None;
    pins[0] = None;
    steps.push(transaction(
        header.clone(),
        vec![
            json!(["include", ids[moved], 1, null]),
            json!(["exclude", ids[excluded]]),
            json!(["message", ids[moved], 2, tops[moved].1, "replacement"]),
        ],
        vec![],
    ));
    steps.push(page(&groups, &tops, &pins, 4));
    restart(&mut steps, seed);
    steps.push(page(&groups, &tops, &pins, 4));
    tops[moved] = previous;
    steps.push(transaction(
        header.clone(),
        vec![json!(["delete", ids[moved], 2])],
        vec![],
    ));
    steps.push(page(&groups, &tops, &pins, 4));
    steps
}

fn queues(rng: &mut Rng, seed: u64) -> Sequence {
    let peer = (51 + rng.pick(8192)).to_string();
    let tag = 5 + rng.pick(8);
    let first = 10 + rng.pick(1024) as i32;
    let earlier = first - 1 - rng.pick(4) as i32;
    let header = json!(["ops", "tx"]);
    let mut pending = BTreeMap::<i32, (Option<i32>, &str)>::new();
    let snapshot = |pending: &BTreeMap<i32, (Option<i32>, &str)>, next, limit| {
        let rows: Vec<_> = pending
            .iter()
            .take(limit)
            .map(|(&index, &(merged, payload))| json!([peer, index, merged, payload]))
            .collect();
        (
            vec![
                json!(["log-list", peer, tag, limit]),
                json!(["log-next", peer, tag]),
                json!(["log-list", peer, tag + 1, 0]),
            ],
            vec![json!(rows), json!(next), json!([])],
        )
    };
    let (mut actions, reads) = snapshot(&pending, 0, 3);
    actions.push(json!(["log-reset", peer, tag, first]));
    let mut steps = vec![transaction(header.clone(), actions, reads)];
    let merged = rng.pick(2) == 0;
    pending.insert(first, (merged.then_some(1), "automatic"));
    let next = first + 1;
    let (mut actions, reads) = snapshot(&pending, next, 3);
    actions.insert(0, json!(["log-add", peer, tag, null, merged, "automatic"]));
    steps.push(transaction(header.clone(), actions, reads));
    let mut adds = [(earlier, "earlier"), (first + 3, "later")];
    adds.rotate_left(rng.pick(2));
    for (index, payload) in adds {
        pending.insert(index, (None, payload));
        let (mut actions, reads) = snapshot(&pending, next, 1 + rng.pick(3));
        actions.insert(0, json!(["log-add", peer, tag, index, false, payload]));
        steps.push(transaction(header.clone(), actions, reads));
    }
    let edited = [earlier, first, first + 3][rng.pick(3)];
    let (merged, payload) = pending[&edited];
    pending.insert(edited, (None, "revised"));
    let (mut actions, mut reads) = snapshot(&pending, next, 3);
    actions.splice(
        0..0,
        [
            json!(["log-update", peer, tag, first + 6, "keep", "missing"]),
            json!(["log-update", peer, tag, edited, "remove", "revised"]),
        ],
    );
    reads.splice(0..0, [Value::Null, json!([peer, edited, merged, payload])]);
    steps.push(transaction(header.clone(), actions, reads));
    let cutoff = [earlier, first][rng.pick(2)];
    pending.retain(|&index, _| index > cutoff);
    let (mut actions, reads) = snapshot(&pending, next, 3);
    actions.insert(0, json!(["log-cut", peer, tag, cutoff]));
    steps.push(transaction(header.clone(), actions, reads));
    restart(&mut steps, seed);
    let (actions, reads) = snapshot(&pending, next, 3);
    steps.push(transaction(header.clone(), actions, reads));
    steps.push(transaction(
        header,
        vec![
            json!(["log-remove", peer, tag, earlier]),
            json!(["log-list", peer, tag, 1]),
        ],
        vec![
            json!(false),
            json!(pending
                .iter()
                .take(1)
                .map(|(&index, &(merged, payload))| json!([peer, index, merged, payload]))
                .collect::<Vec<_>>()),
        ],
    ));
    steps
}

type PeerFields = (&'static str, Option<i32>, Option<i32>, bool);

fn peers(rng: &mut Rng, seed: u64) -> Sequence {
    let parent = 10 + rng.pick(8192) as i32;
    let other = parent + 1 + rng.pick(7) as i32;
    let first = parent + 10;
    let second = first + 1;
    let missing = first + 2;
    let header = json!(["peers", "tx"]);
    let mut records = BTreeMap::<i32, PeerFields>::new();
    let snapshot = |stored: &BTreeMap<i32, PeerFields>, visible: &BTreeMap<i32, PeerFields>| {
        let linked = |id| -> Vec<_> {
            stored
                .iter()
                .filter(|(_, fields)| fields.1 == Some(id))
                .map(|(&peer, _)| peer)
                .collect()
        };
        let lookup = |id| {
            visible.get(&id).map_or(
                Value::Null,
                |&(title, association, container, overrides)| {
                    json!([id, title, association, container, overrides])
                },
            )
        };
        (
            vec![
                json!(["associated", parent]),
                json!(["associated", other]),
                json!(["get", first]),
                json!(["get", second]),
                json!(["get", missing]),
            ],
            vec![
                json!(linked(parent)),
                json!(linked(other)),
                lookup(first),
                lookup(second),
                lookup(missing),
            ],
        )
    };
    let (actions, reads) = snapshot(&records, &records);
    let mut steps = vec![transaction(header.clone(), actions, reads)];
    let mut inserts = [(first, "First"), (second, "Second")];
    inserts.rotate_left(rng.pick(2));
    for (peer, title) in inserts {
        let container = (rng.pick(2) == 0).then_some(other);
        let overrides = rng.pick(2) == 0;
        let mut visible = records.clone();
        visible.insert(peer, (title, Some(parent), container, overrides));
        let (mut actions, reads) = snapshot(&records, &visible);
        actions.insert(0, json!(["put", peer, title, parent, container, overrides]));
        steps.push(transaction(header.clone(), actions, reads));
        records = visible;
    }
    let moved = [first, second][rng.pick(2)];
    let kept = first + second - moved;
    let (mut actions, reads) = snapshot(&records, &records);
    actions.splice(
        0..0,
        [
            json!(["reject", moved, "Rejected", other, parent, false]),
            json!(["reject", missing, "Absent", other, null, false]),
        ],
    );
    steps.push(transaction(header.clone(), actions, reads));
    let mut visible = records.clone();
    visible.insert(moved, ("Moved", Some(other), Some(parent), true));
    let (mut actions, reads) = snapshot(&records, &visible);
    actions.insert(0, json!(["put", moved, "Moved", other, parent, true]));
    steps.push(transaction(header.clone(), actions, reads));
    records = visible;
    let count = 2 + rng.pick(40);
    let remain_contact = [first, second][rng.pick(2)];
    steps.push(transaction(
        header.clone(),
        vec![
            json!(["contacts", first, second]),
            json!(["contactCount", count]),
            json!(["contactIds"]),
            json!(["isContact", missing]),
        ],
        vec![json!([count, [first, second]]), json!(false)],
    ));
    records.insert(kept, ("Detached", None, Some(other), false));
    steps.push(transaction(
        header.clone(),
        vec![
            json!(["put", kept, "Detached", null, other, false]),
            json!(["contacts", remain_contact]),
        ],
        vec![],
    ));
    restart(&mut steps, seed);
    let (mut actions, mut reads) = snapshot(&records, &records);
    actions.extend([
        json!(["contactIds"]),
        json!(["isContact", first]),
        json!(["isContact", second]),
    ]);
    reads.extend([
        json!([count, [remain_contact]]),
        json!(first == remain_contact),
        json!(second == remain_contact),
    ]);
    steps.push(transaction(header, actions, reads));
    steps
}

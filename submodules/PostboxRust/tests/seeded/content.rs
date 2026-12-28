use super::*;

pub(super) fn sequence(domain: u8, seed: u64) -> Vec<(Value, Value)> {
    let mut rng = Rng::new(seed);
    let reopen = seed % 16 == 0;
    match domain {
        11 => partial_file(&mut rng, reopen),
        12 => stories(&mut rng, reopen),
        13 => lists(&mut rng, reopen),
        14 => history(&mut rng, reopen),
        15 => utilities(&mut rng),
        _ => unreachable!("unsupported seeded content domain {domain}"),
    }
}

fn command(mut header: Vec<Value>, actions: impl IntoIterator<Item = Value>) -> Value {
    header.extend(actions);
    Value::Array(header)
}

fn hex_payload(rng: &mut Rng) -> String {
    format!("{:04x}", rng.pick(1 << 16))
}

fn restart(steps: &mut Vec<(Value, Value)>) {
    steps.push((json!(["restart"]), json!([])));
}

fn partial_read(data: &[Option<u8>]) -> Value {
    let payload = data
        .iter()
        .map(|byte| byte.map(|value| format!("{value:02x}")))
        .collect::<Option<String>>();
    json!([payload, payload, payload])
}

fn partial_file(rng: &mut Rng, reopen: bool) -> Vec<(Value, Value)> {
    let mut steps = Vec::new();
    let mut data = [None; 12];
    let mut chunks = vec![0, 4, 8];
    let writes = 1 + rng.pick(3);
    let rounds = 6 + rng.pick(4);
    for turn in 0..=rounds {
        if turn == 1 + writes && reopen {
            restart(&mut steps);
        }
        let mut actions = Vec::new();
        let (offset, count) = match turn {
            0 => (0, 12),
            _ if turn <= writes => {
                let offset = chunks.swap_remove(rng.pick(chunks.len()));
                (offset, 4)
            }
            _ if turn == 1 + writes => (data.iter().position(Option::is_some).unwrap(), 4),
            _ => (rng.pick(10), 1 + rng.pick(3)),
        };
        match turn {
            0 => {}
            _ if turn <= writes => {
                let bytes: [u8; 4] = std::array::from_fn(|_| rng.pick(256) as u8);
                let payload: String = bytes.iter().map(|byte| format!("{byte:02x}")).collect();
                actions.push(json!(["write", offset, format!("ff{payload}ff"), 1, 5]));
                data[offset..offset + 4].copy_from_slice(&bytes.map(Some));
            }
            _ if turn == 1 + writes => {}
            _ => match rng.pick(5) {
                0 => {
                    actions.push(json!(["reset"]));
                    data.fill(None);
                }
                1 | 2 => {
                    let byte = rng.pick(256) as u8;
                    let payload = format!("{byte:02x}").repeat(count);
                    actions.push(json!(["write", offset, payload, 0, count]));
                    data[offset..offset + count].fill(Some(byte));
                }
                _ => {}
            },
        }
        actions.extend([
            json!(["size"]),
            json!(["read", offset, offset + count]),
            json!(["read", 0, 12]),
            json!(["read", 12, 13]),
        ]);
        let reads = [
            json!(data.iter().flatten().count()),
            partial_read(&data[offset..offset + count]),
            partial_read(&data),
            json!([null, null, null]),
        ];
        steps.push((
            command(vec![json!("content"), json!("partial")], actions),
            json!(reads),
        ));
    }
    let count = 1 + rng.pick(12);
    let byte = rng.pick(256);
    let payload = format!("{byte:02x}").repeat(count);
    steps.push((
        json!([
            "content",
            "partial",
            ["reset"],
            ["truncate", count],
            ["write", 0, payload, 0, count],
            ["size"],
            ["read", 0, count + 2]
        ]),
        json!([["complete", count], count, [payload, payload, payload]]),
    ));
    steps
}

#[derive(Default)]
struct StoryPeer {
    items: BTreeMap<i32, Story>,
    by_id: BTreeMap<i32, String>,
    seen: i32,
}

struct Story {
    body: String,
    expiry: Option<i32>,
    close_friends: bool,
    live: bool,
}

impl Story {
    fn row(&self, id: i32) -> Value {
        json!([id, self.body, self.expiry, self.close_friends, self.live])
    }
}

impl StoryPeer {
    fn rows(&self) -> Vec<Value> {
        self.items
            .iter()
            .map(|(&id, story)| story.row(id))
            .collect()
    }

    fn stats(&self) -> Value {
        if self.items.is_empty() {
            return Value::Null;
        }
        let unseen = self.items.iter().filter(|(&id, _)| id > self.seen);
        json!([
            self.items.len(),
            unseen.clone().count(),
            unseen.clone().any(|(_, story)| story.close_friends),
            self.items.values().any(|story| story.live)
        ])
    }
}

fn stories(rng: &mut Rng, reopen: bool) -> Vec<(Value, Value)> {
    let peers = [7_i64, (1 << 32) | 7];
    let mut states = [StoryPeer::default(), StoryPeer::default()];
    let mut steps = Vec::new();
    let rounds = 8 + rng.pick(4);
    for turn in 0..=rounds {
        if turn == 4 && reopen {
            restart(&mut steps);
        }
        let slot = match turn {
            1 | 2 => turn - 1,
            _ => rng.pick(2),
        };
        let peer = peers[slot];
        let random_id = 1 + rng.pick(4) as i32;
        let expiry = 100 + 10 * rng.pick(4) as i32;
        let mut actions = Vec::new();
        let state = &mut states[slot];
        let action = match turn {
            0 | 4 => 6,
            1 | 2 => 0,
            _ => rng.pick(7),
        };
        let id = if action == 2 {
            state.items.keys().next().copied().unwrap_or(random_id)
        } else {
            random_id
        };
        match action {
            0 | 1 => {
                state.items.clear();
                for story_id in [id, id % 4 + 1] {
                    let story = Story {
                        body: hex_payload(rng),
                        expiry: (story_id == id).then_some(expiry),
                        close_friends: rng.pick(2) == 0,
                        live: rng.pick(2) == 0,
                    };
                    state.by_id.insert(story_id, story.body.clone());
                    state.items.insert(story_id, story);
                }
                actions.push(json!(["replaceItems", peer, state.rows()]));
            }
            2 => {
                state.items.clear();
                actions.push(json!(["replaceItems", peer, []]));
            }
            3 => {
                state.seen = id;
                actions.push(json!(["putPeer", peer, "01", id]));
            }
            4 => {
                state.seen = 0;
                actions.push(json!(["putPeer", peer, null]));
            }
            5 => {
                let body = hex_payload(rng);
                actions.push(json!(["putStory", peer, id, body]));
                state.by_id.insert(id, body);
            }
            _ => {}
        }
        let mut reads = Vec::new();
        for (&peer, state) in peers.iter().zip(&states) {
            actions.extend([
                json!(["items", peer]),
                json!(["stats", peer]),
                json!(["story", peer, id]),
                json!(["story", peer, 99]),
            ]);
            reads.extend([
                json!(state.rows()),
                state.stats(),
                json!(state.by_id.get(&id)),
                Value::Null,
            ]);
        }
        let threshold = states[slot]
            .items
            .values()
            .find_map(|story| story.expiry)
            .unwrap_or(expiry);
        for time in [threshold - 1, threshold] {
            let expired: Vec<_> = peers
                .iter()
                .zip(&states)
                .flat_map(|(&peer, state)| {
                    state.items.iter().filter_map(move |(&id, story)| {
                        story
                            .expiry
                            .filter(|&expiry| expiry <= time)
                            .map(|_| (peer, id))
                    })
                })
                .collect();
            actions.push(json!(["expired", time]));
            reads.push(json!(expired));
        }
        steps.push((
            command(vec![json!("stories"), json!("tx")], actions),
            json!([reads, []]),
        ));
    }
    steps
}

fn lists(rng: &mut Rng, reopen: bool) -> Vec<(Value, Value)> {
    let mut steps = Vec::new();
    let mut ordered: [Vec<(&str, String)>; 2] = [Vec::new(), Vec::new()];
    let mut cache = [BTreeMap::new(), BTreeMap::new()];
    let keys = ["00", "0000", "01", "ff", "ff00"];
    let rounds = 9 + rng.pick(4);
    for turn in 0..=rounds {
        if turn == 4 && reopen {
            restart(&mut steps);
        }
        let slot = match turn {
            1 | 2 => turn - 1,
            _ => rng.pick(2),
        };
        let collection = slot + 1;
        let key = keys[rng.pick(keys.len())];
        let value = hex_payload(rng);
        let items = &mut ordered[slot];
        let position = items.iter().position(|row| row.0 == key);
        let mut actions = Vec::new();
        match turn {
            0 | 4 => {}
            1 | 2 => {
                items.clear();
                items.extend(keys[..3].iter().map(|&key| (key, hex_payload(rng))));
                actions.push(json!(["orderedReplace", collection, items]));
                actions.push(json!(["cachePut", collection, keys[0], value]));
                cache[slot].insert(keys[0], value);
            }
            _ => match rng.pick(8) {
                0 | 1 => {
                    let cap = 2 + rng.pick(3);
                    if let Some(position) = position {
                        items.remove(position);
                    } else if items.len() >= cap {
                        items.pop();
                    }
                    actions.push(json!(["orderedFront", collection, [key, value], cap]));
                    items.insert(0, (key, value));
                }
                2 => {
                    actions.push(json!(["orderedRemove", collection, key]));
                    if let Some(position) = position {
                        items.remove(position);
                    }
                }
                3 => {
                    actions.push(json!(["orderedUpdate", collection, key, value]));
                    if let Some(position) = position {
                        items[position].1 = value;
                    }
                }
                4 | 5 => {
                    actions.push(json!(["cachePut", collection, key, value]));
                    cache[slot].insert(key, value);
                }
                6 => {
                    actions.push(json!(["cacheRemove", collection, key]));
                    cache[slot].remove(key);
                }
                _ => {
                    actions.push(json!(["cacheClear", collection]));
                    cache[slot].clear();
                }
            },
        }
        let mut reads = Vec::new();
        for (slot, (items, entries)) in ordered.iter().zip(&cache).enumerate() {
            let collection = slot + 1;
            actions.extend([
                json!(["orderedItems", collection]),
                json!(["orderedGet", collection, key]),
                json!(["orderedGet", collection, "fe"]),
                json!(["cacheGet", collection, key]),
                json!(["cacheGet", collection, keys[0]]),
                json!(["cacheGet", collection, "fe"]),
            ]);
            reads.extend([
                json!(items),
                json!(items.iter().find(|row| row.0 == key)),
                Value::Null,
                json!(entries.get(key)),
                json!(entries.get(keys[0])),
                Value::Null,
            ]);
        }
        steps.push((
            command(vec![json!("lists"), json!("tx")], actions),
            json!(reads),
        ));
    }
    let key = keys[rng.pick(keys.len())];
    steps.push((
        json!([
            "lists",
            "watch",
            [
                ["ordered", 1],
                ["ordered", 2],
                ["cache", 1, key],
                ["cache", 2, key]
            ]
        ]),
        json!([[ordered[0], ordered[1], cache[0].get(key), cache[1].get(key)]]),
    ));
    steps
}

fn history(rng: &mut Rng, reopen: bool) -> Vec<(Value, Value)> {
    let mut steps = Vec::new();
    let mut rows = BTreeMap::new();
    for turn in 0..=5 {
        if turn == 3 && reopen {
            restart(&mut steps);
        }
        if turn > 0 && turn != 3 {
            let id = 1 + rng.pick(7) as i32;
            if turn == 1 {
                let batch = [[id, 100], [id % 7 + 1, 100], [(id + 1) % 7 + 1, 90]];
                rows.extend(batch.map(|[id, time]| (id, time)));
                steps.push((json!(["history", 0, "insert", batch]), json!([])));
            } else if rng.pick(4) == 0 {
                let erased = [id, 80];
                for key in erased {
                    rows.remove(&key);
                }
                steps.push((json!(["history", 0, "delete", erased]), json!([])));
            } else {
                let time = [90, 100, 110, 120][rng.pick(4)];
                rows.insert(id, time);
                steps.push((json!(["history", 0, "insert", [[id, time]]]), json!([])));
            }
        }
        let ignored = (rng.pick(2) == 0).then(|| 1 + rng.pick(7) as i32);
        let mut ordered: Vec<_> = rows
            .iter()
            .filter_map(|(&id, &time)| (Some(id) != ignored).then_some([id, time]))
            .collect();
        ordered.sort_by_key(|&[id, time]| (time, id));
        let (anchor, split) = match rng.pick(4) {
            0 => (json!("lower"), 0),
            1 => (json!("upper"), ordered.len()),
            _ => {
                let (id, time) = (1 + rng.pick(8) as i32, [90, 100, 110, 120][rng.pick(4)]);
                (
                    json!([id, time]),
                    ordered.partition_point(|&[i, t]| (t, i) <= (time, id)),
                )
            }
        };
        let count = 2 + rng.pick(3);
        let start = split.saturating_sub(count);
        let end = (split + count).min(ordered.len());
        let earlier = start.checked_sub(1).map(|index| ordered[index]);
        let ignored_ids: Vec<_> = ignored.into_iter().collect();
        steps.push((
            json!(["history", 0, "view", anchor, count, true, ignored_ids, []]),
            json!([
                anchor,
                &ordered[start..end],
                earlier,
                ordered.get(end),
                false,
                false,
                false,
                false,
                false
            ]),
        ));
    }
    steps
}

fn utilities(rng: &mut Rng) -> Vec<(Value, Value)> {
    let mut steps = Vec::new();
    let mut edits = Vec::new();
    let mut reads = Vec::new();
    let mut entries = BTreeMap::new();
    let mut order = Vec::new();
    let mut saved = Vec::new();
    let keys = [i32::MIN, -8, 0, 2, 5, 9, i32::MAX];
    let rounds = 8 + rng.pick(5);
    for turn in 0..=rounds {
        let key = keys[rng.pick(keys.len())];
        let action = match turn {
            0 => 0,
            1 => 1,
            2 => 5,
            3 => 4,
            _ => rng.pick(6),
        };
        match action {
            0 => {
                edits.push(json!(["save"]));
                saved = order.iter().map(|key| (*key, entries[key])).collect();
            }
            1 | 2 => {
                let value = rng.pick(101) as i32 - 50;
                edits.push(json!(["put", key, value]));
                if entries.insert(key, value).is_none() {
                    order.push(key);
                }
            }
            3 => {
                edits.push(json!(["put", key, null]));
                entries.remove(&key);
                order.retain(|&entry| entry != key);
            }
            4 => {
                let excluded = [key, 1, order.first().copied().unwrap_or(key)];
                edits.push(json!(["filter", excluded]));
                let surviving: Vec<_> = order
                    .iter()
                    .filter(|key| !excluded.contains(key))
                    .map(|key| (*key, entries[key]))
                    .collect();
                reads.push(json!((surviving.len() != order.len()).then_some(surviving)));
            }
            _ => {
                let sorted: Vec<_> = entries.keys().copied().collect();
                let probes = [
                    key,
                    1,
                    i32::MIN,
                    i32::MAX,
                    order.first().copied().unwrap_or(0),
                ];
                let expected: Vec<_> = probes
                    .iter()
                    .map(|probe| {
                        let lower = sorted.partition_point(|value| value < probe);
                        let upper = sorted.partition_point(|value| value <= probe);
                        let hit = (lower < upper).then_some(lower);
                        json!([hit, hit, lower, lower, sorted.len() - upper])
                    })
                    .collect();
                steps.push((
                    json!(["collections", "indices", sorted, probes]),
                    json!(expected),
                ));
                continue;
            }
        }
        let rows: Vec<_> = order.iter().map(|key| (*key, entries[key])).collect();
        reads.push(json!([rows.is_empty(), rows.len(), rows, rows == saved]));
        steps.push((
            command(
                vec![json!("collections"), json!("dictionary")],
                edits.iter().cloned(),
            ),
            json!(reads),
        ));
    }
    steps
}

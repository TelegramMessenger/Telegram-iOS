use std::collections::BTreeMap;

use postbox_core::chat_list::ChatInclusion;
use postbox_core::chat_list_view::{ChatListItem, ChatListRequest, ChatListView};
use postbox_core::counters::{CounterChanges, CounterKey, CounterStatsView, MENTION, POLL_VOTE, REACTION};
use postbox_core::holes::{HolePlace, HoleSpace};
use postbox_core::id_ranges::IdRanges;
use postbox_core::ids::{IdRange, MessageId, PeerId};
use postbox_core::message::StoreMessage;
use postbox_core::postbox::{Error, Postbox, Transaction};
use postbox_core::seed::Seed;
use postbox_core::tag_summaries::TagSummaryKey;
use serde_json::{json, Value};

use crate::convert::{ranges, stats_fields};
use crate::fixtures::text_message;
use crate::history_checks::{put_peer, user};
use crate::objects::COUNTED;
use crate::{int, list, sample, text, unsupported, Probe};

const CHAT: PeerId = PeerId { namespace: 0, id: 960 };
const MENTION_TAG: u32 = 1 << 5;
const REACTION_TAG: u32 = 1 << 11;
const POLL_VOTE_TAG: u32 = 1 << 15;

fn seed() -> Seed {
    Seed {
        chat_namespaces: [0].into(),
        holes: [(0, [(0, [].into())].into())].into(),
        tagged_counters: [(MENTION, MENTION_TAG), (REACTION, REACTION_TAG), (POLL_VOTE, POLL_VOTE_TAG)].into(),
        ..Seed::default()
    }
}

fn key(peer: PeerId, thread: Option<i64>, kind: i32) -> CounterKey {
    CounterKey { peer, thread, kind }
}

fn message(peer: PeerId, id: i32, timestamp: i32, is_member: bool) -> StoreMessage {
    let mut message = text_message(MessageId { peer, namespace: 0, id }, timestamp, "");
    message.data.attributes = vec![COUNTED.object(&json!(if is_member { MENTION } else { 0 }))];
    message
}

fn stats(tx: &Transaction, key: &CounterKey) -> Value {
    stats_fields(tx.tables().history.counters.stats(key))
}

fn holes(tx: &Transaction, key: &CounterKey) -> Value {
    ranges(&tx.tables().history.counters.holes(key))
}

fn summary_key(tag: u32, thread: Option<i64>) -> TagSummaryKey {
    TagSummaryKey { peer: CHAT, namespace: 0, tag, thread, custom_tag: None }
}

fn put_chat(tx: &mut Transaction, tags: u32, is_forum: bool) {
    put_peer(tx, CHAT, "Chat", is_forum);
    tx.set_chat_inclusion(CHAT, ChatInclusion::Included { group: 0, pin: None, minimum: None });
    let messages = (1..=5).map(|id| {
        let mut message = message(CHAT, id, 1000 + id, id == 4 && tags & MENTION_TAG != 0);
        message.data.tags = if id == 4 { tags } else { 0 };
        message
    });
    tx.add_messages(messages.collect());
}

fn convert(tx: &mut Transaction, is_fresh: bool) {
    if is_fresh {
        tx.tables().metadata.set_message_counters_converted(false);
    }
    tx.convert_tagged_counters();
}

fn conversion(postbox: &mut Postbox, name: &str) -> Result<Vec<Value>, Error> {
    let mentions = key(CHAT, None, MENTION);
    let summary = summary_key(MENTION_TAG, None);
    postbox.transaction(|tx| {
        let tags = if name == "tags-are-stripped" { MENTION_TAG } else { 0 };
        put_chat(tx, tags, name == "old-summaries-become-keys");
    })?;
    match name {
        "old-summaries-become-keys" => {
            let reactions = key(CHAT, Some(3), REACTION);
            let topic_summary = summary_key(REACTION_TAG, Some(3));
            postbox.transaction(|tx| {
                tx.replace_tag_summary(&summary, 2, 10);
                tx.replace_tag_summary(&topic_summary, 1, 4);
            })?;
            postbox.transaction(|tx| convert(tx, true))?;
            postbox.transaction(|tx| {
                let mut reads: Vec<_> =
                    [&mentions, &reactions].into_iter().flat_map(|key| [stats(tx, key), holes(tx, key)]).collect();
                reads.extend([&summary, &topic_summary].map(|key| json!(tx.tag_summary(key).is_none())));
                reads
            })
        }
        "key-with-stats-is-kept" => {
            postbox.transaction(|tx| tx.reset_counter(&mentions, 5, (5, true), &[]))?;
            postbox.transaction(|tx| tx.replace_tag_summary(&summary, 2, 5))?;
            postbox.transaction(|tx| convert(tx, true))?;
            postbox.transaction(|tx| vec![stats(tx, &mentions), json!(tx.tag_summary(&summary).is_none())])
        }
        "tags-are-stripped" => {
            let id = |id| MessageId { peer: CHAT, namespace: 0, id };
            let space = HoleSpace::Tag(MENTION_TAG);
            let place = HolePlace::new(CHAT, 0, None, space.clone());
            let has_hole = |tx: &mut Transaction| tx.holes_with(id(2), None).contains_key(&space);
            postbox.transaction(|tx| tx.replace_tag_summary(&summary, 1, 5))?;
            postbox.transaction(|tx| tx.add_hole(&place, &(1..=3)))?;
            let before = postbox.transaction(has_hole)?;
            postbox.transaction(|tx| convert(tx, true))?;
            postbox.transaction(|tx| {
                let tags = tx.message(id(4)).map(|message| message.tags);
                let tagged = tx.tables().history.list(CHAT, 0, None, Some(MENTION_TAG)).latest();
                let count = tx.tables().history.counters.stats(&mentions).map(|stats| stats.count);
                vec![
                    json!(before),
                    json!(tags.is_some()),
                    json!(tags.is_some_and(|tags| tags & MENTION_TAG != 0)),
                    json!(tagged.iter().len()),
                    json!(has_hole(tx)),
                    json!(count),
                ]
            })
        }
        "conversion-runs-once" => {
            postbox.transaction(|tx| convert(tx, true))?;
            postbox.transaction(|tx| tx.replace_tag_summary(&summary, 2, 5))?;
            postbox.transaction(|tx| convert(tx, false))?;
            postbox.transaction(|tx| {
                let count = tx.tag_summary(&summary).map(|summary| summary.count);
                vec![json!(tx.tables().history.counters.stats(&mentions).is_none()), json!(count)]
            })
        }
        "converted-count-shows-before-confirmed" => {
            postbox.transaction(|tx| tx.replace_tag_summary(&summary, 3, 5))?;
            postbox.transaction(|tx| convert(tx, true))?;
            let mut request = ChatListRequest::top(0, 10);
            request.parts.counter_kinds = MENTION;
            let shown = postbox.read(|tables| {
                ChatListView::new(tables, request).items().into_iter().find_map(|item| match item {
                    ChatListItem::Chat(row) if row.id() == CHAT => row.counters.get(&MENTION).copied(),
                    _ => None,
                })
            })?;
            Ok(vec![stats_fields(shown)])
        }
        name => unsupported(&format!("mcc-{name}")),
    }
}

fn watched(postbox: &mut Postbox, name: &str) -> Result<Vec<Value>, Error> {
    let [shown, other] = [1, 2].map(|id| key(user(id), None, MENTION));
    let fields = move |view: &CounterStatsView| {
        let count = view.stats().get(&shown).map(|stats| stats.count);
        json!([view.stats().is_empty(), count, !view.stats().contains_key(&other), view.stats().len()])
    };
    let (_, samples) = sample(postbox, |tables| CounterStatsView::new(tables, [shown].into()), fields)?;
    match name {
        "sees-each-change" => {
            postbox.transaction(|tx| tx.reset_counter(&shown, 100, (3, true), &[]))?;
            postbox.transaction(|tx| tx.set_unstored_counter_member(&shown, 120, true))?;
            let samples = samples.take();
            Ok(vec![samples[0][0].clone(), samples[1][1].clone(), samples[2][1].clone()])
        }
        "ignores-other-keys" => {
            postbox.transaction(|tx| tx.reset_counter(&other, 100, (5, true), &[]))?;
            postbox.transaction(|tx| tx.reset_counter(&shown, 100, (2, true), &[]))?;
            let samples = samples.take();
            let last = samples.last().expect("a sample");
            Ok(vec![json!(samples.len()), last[1].clone(), last[2].clone(), last[3].clone()])
        }
        name => unsupported(&format!("mcsv-{name}")),
    }
}

fn versions(postbox: &mut Postbox, name: &str) -> Result<Vec<Value>, Error> {
    let [counter, other] = [1, 2].map(|id| key(user(id), None, MENTION));
    let mark = |postbox: &mut Postbox| postbox.transaction(|tx| tx.tables().history.counters.mark());
    let is_changed = |postbox: &mut Postbox, key: &CounterKey, mark| {
        postbox.transaction(|tx| json!(tx.tables().history.counters.is_changed_since(key, mark)))
    };
    let version =
        |postbox: &mut Postbox| postbox.transaction(|tx| json!(tx.tables().history.counters.version(&counter)));
    let add = |tx: &mut Transaction| tx.set_unstored_counter_member(&counter, 120, true);
    postbox.transaction(|tx| tx.reset_counter(&counter, 100, (3, true), &[]))?;
    Ok(match name {
        "change-after-mark" => {
            let first = mark(postbox)?;
            let before = is_changed(postbox, &counter, first)?;
            postbox.transaction(add)?;
            let after = [is_changed(postbox, &counter, first)?, is_changed(postbox, &other, first)?];
            let second = mark(postbox)?;
            [before].into_iter().chain(after).chain([is_changed(postbox, &counter, second)?]).collect()
        }
        "touch-moves-version-only" => {
            let before = [version(postbox)?, postbox.transaction(|tx| stats(tx, &counter))?];
            let mark = mark(postbox)?;
            postbox.transaction(|tx| tx.touch_counter(&counter))?;
            let after = [version(postbox)?, postbox.transaction(|tx| stats(tx, &counter))?];
            let holes = postbox.transaction(|tx| holes(tx, &counter))?;
            let [[version, stats], [next_version, next_stats]] = [before, after];
            vec![version, next_version, stats, next_stats, holes, is_changed(postbox, &counter, mark)?]
        }
        "change-in-checking-tx-not-seen" => {
            let mark = mark(postbox)?;
            let inside = postbox.transaction(|tx| {
                add(tx);
                json!(tx.tables().history.counters.is_changed_since(&counter, mark))
            })?;
            vec![inside, is_changed(postbox, &counter, mark)?]
        }
        "version-moves-with-membership-not-confirmation" => {
            let mut reads = vec![version(postbox)?];
            postbox.transaction(add)?;
            reads.push(version(postbox)?);
            postbox.transaction(|tx| tx.set_counter_confirmed(&counter, false))?;
            reads.push(version(postbox)?);
            reads
        }
        name => unsupported(&format!("mci-{name}")),
    })
}

fn described_keys(mut keys: Vec<CounterKey>, includes: impl Fn(&CounterKey) -> bool) -> Value {
    keys.retain(includes);
    let describe = |key: &CounterKey| {
        let thread = key.thread.map_or("-".to_owned(), |thread| thread.to_string());
        format!("{}/{thread}/{}", key.peer.id, key.kind)
    };
    let mut names: Vec<_> = keys.iter().map(describe).collect();
    names.sort();
    json!(names)
}

fn members(postbox: &mut Postbox, name: &str) -> Result<Vec<Value>, Error> {
    let counter = key(user(1), None, MENTION);
    let set = |postbox: &mut Postbox, id, is_member| {
        postbox.transaction(|tx| tx.set_unstored_counter_member(&counter, id, is_member))
    };
    let reset =
        |postbox: &mut Postbox, count| postbox.transaction(|tx| tx.reset_counter(&counter, 100, (count, true), &[]));
    let read = |postbox: &mut Postbox| postbox.transaction(|tx| stats(tx, &counter));
    match name {
        "keys-where" => {
            let [reactions, votes] = [key(user(2), None, REACTION), key(user(2), Some(7), POLL_VOTE)];
            postbox.transaction(|tx| {
                tx.reset_counter(&counter, 10, (1, true), &[]);
                tx.reset_counter(&reactions, 0, (0, true), &[]);
            })?;
            let all = postbox.transaction(|tx| {
                tx.reset_counter(&votes, 5, (2, false), &[]);
                described_keys(tx.tables().history.counters.all_keys(), |_| true)
            })?;
            let reactions = postbox.transaction(|tx| {
                described_keys(tx.tables().history.counters.all_keys(), |key| key.kind == REACTION)
            })?;
            Ok(vec![all, reactions])
        }
        "member-stops-counts-minus-one" => {
            reset(postbox, 3)?;
            set(postbox, 120, true)?;
            set(postbox, 120, false)?;
            let stats = read(postbox)?;
            Ok(vec![stats[0].clone(), stats[2].clone()])
        }
        "unknown-non-member-with-counted-unconfirms" => {
            reset(postbox, 3)?;
            set(postbox, 60, false)?;
            let stats = read(postbox)?;
            Ok(vec![stats[3].clone(), stats[0].clone()])
        }
        "unknown-non-member-nothing-uncounted-stays-confirmed" => {
            postbox.transaction(|tx| {
                tx.reset_counter(&counter, 100, (1, true), &[90]);
                tx.set_unstored_counter_member(&counter, 90, true);
            })?;
            set(postbox, 60, false)?;
            Ok(vec![read(postbox)?])
        }
        "filling-last-hole-exact" | "fill-with-count-confirms" => {
            let is_whole = name == "filling-last-hole-exact";
            let (first, count) = if is_whole { (1, None) } else { (30, Some(4)) };
            reset(postbox, 5)?;
            set(postbox, 40, true)?;
            postbox.transaction(|tx| tx.fill_counter_hole(&counter, &(first..=100), &[40], count))?;
            let holes = postbox.transaction(|tx| holes(tx, &counter))?;
            let stats = read(postbox)?;
            Ok(if is_whole { vec![holes, stats[0].clone(), stats[1].clone()] } else { vec![holes, stats] })
        }
        name => unsupported(&format!("mci-{name}")),
    }
}

fn change_counter(tx: &Transaction, a: &[Value], changes: &mut CounterChanges) -> Option<Value> {
    let counters = &tx.tables().history.counters;
    let counter = &key(PeerId::from_i64(9611), Some(8), MENTION);
    let ids = |place: usize| list(&a[place]).iter().map(int).collect::<Vec<_>>();
    let range = || int(&a[1])..=int(&a[2]);
    match text(&a[0]) {
        "reset" => counters.reset(counter, int(&a[1]), int(&a[2]), true, &ids(3), changes),
        "touch" => counters.touch(counter, changes),
        "confirm" => counters.set_confirmed(counter, true, changes),
        "remove" => counters.remove_range(counter, &range(), changes),
        "fill" => counters.fill(counter, &range(), &ids(3), Some(int(&a[4])), changes),
        "member" => counters.set_member(counter, int(&a[1]), a[2] == true, a[3] == true, changes),
        "delete" => counters.delete(counter, int(&a[1]), changes),
        "has" => return Some(json!(counters.has_recorded(counter, int(&a[1])))),
        "keys" => return Some(counters.keys(counter.peer).iter().map(|key| key.kind).collect()),
        "state" => {
            return Some(json!(counters.stats(counter).map(|stats| {
                let (holes, members) = (holes(tx, counter), counters.members(counter, 0, 0));
                let version = counters.version(counter);
                json!([version, stats.count, stats.known_members, stats.lowest, stats.is_confirmed, holes, members])
            })));
        }
        name => unsupported(&format!("countlast index {name}")),
    }
    None
}

fn after_cache_clear(postbox: &mut Postbox) -> Result<Vec<Value>, Error> {
    let counter = key(user(1), None, MENTION);
    let mention = |id| message(user(1), id, id, true);
    postbox.transaction(|tx| {
        tx.reset_counter(&counter, 100, (2, true), &[]);
        tx.add_messages(vec![mention(120)]);
    })?;
    let before = postbox.transaction(|tx| stats(tx, &counter))?;
    postbox.clear_memory_caches();
    let after = postbox.transaction(|tx| [stats(tx, &counter), holes(tx, &counter)])?;
    postbox.transaction(|tx| tx.add_messages(vec![mention(130)]))?;
    let last = postbox.transaction(|tx| stats(tx, &counter)[0].clone())?;
    Ok([before].into_iter().chain(after).chain([last]).collect())
}

struct Server {
    random: u64,
    peer: PeerId,
    members: BTreeMap<i32, bool>,
    stored: IdRanges,
    top: i32,
}

impl Server {
    fn new(seed: u16) -> Self {
        let random = u64::from(seed).wrapping_mul(0x9E37_79B9_7F4A_7C15);
        let mut server = Self {
            random,
            peer: user(1000 + i64::from(seed)),
            members: BTreeMap::new(),
            stored: IdRanges::default(),
            top: 10,
        };
        for id in 1..=server.top {
            let is_member = server.next(3) == 0;
            server.members.insert(id, is_member);
        }
        server
    }

    fn next(&mut self, bound: usize) -> usize {
        self.random = self.random.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        ((self.random >> 33) % bound as u64) as usize
    }

    fn pick(&mut self, ids: &[i32]) -> Option<i32> {
        (!ids.is_empty()).then(|| ids[self.next(ids.len())])
    }

    fn any_id(&mut self) -> Option<i32> {
        let ids: Vec<_> = self.members.keys().copied().collect();
        self.pick(&ids)
    }

    fn count(&self) -> i32 {
        self.members.values().filter(|is_member| **is_member).count() as i32
    }

    fn message(&self, id: i32) -> StoreMessage {
        message(self.peer, id, id, self.members[&id])
    }

    fn reset(&mut self, tx: &mut Transaction, key: &CounterKey) {
        let answer = self.members.contains_key(&self.top).then_some(self.top);
        tx.reset_counter(key, self.top, (self.count(), true), answer.as_slice());
        tx.add_messages(answer.iter().map(|id| self.message(*id)).collect());
        answer.iter().for_each(|id| self.stored.insert(&(*id..=*id)));
    }

    fn step(&mut self, tx: &mut Transaction, key: &CounterKey) -> bool {
        match self.next(6) {
            0 => {
                self.top += 1;
                let is_member = self.next(2) == 0;
                self.members.insert(self.top, is_member);
                tx.add_messages(vec![self.message(self.top)]);
                self.stored.insert(&(self.top..=self.top));
            }
            1 => {
                let Some(id) = self.any_id() else { return false };
                let is_member = !self.members[&id];
                self.members.insert(id, is_member);
                if self.stored.contains(id) {
                    tx.update_message(MessageId { peer: self.peer, namespace: 0, id }, |_| Some(self.message(id)));
                } else {
                    tx.set_unstored_counter_member(key, id, is_member);
                }
            }
            2 => {
                let Some(id) = self.any_id() else { return false };
                self.members.remove(&id);
                self.stored.remove(&(id..=id));
                tx.delete_messages(&[MessageId { peer: self.peer, namespace: 0, id }], |_| {});
            }
            3 => self.reset(tx, key),
            4 => {
                let unstored: Vec<_> = self.members.keys().copied().filter(|id| !self.stored.contains(*id)).collect();
                let Some(id) = self.pick(&unstored) else { return false };
                tx.add_messages(vec![self.message(id)]);
                self.stored.insert(&(id..=id));
            }
            _ => {
                let lower = 1 + self.next(self.top as usize) as i32;
                let range: IdRange = lower..=self.top.min(lower + self.next(8) as i32);
                let members = self.members.range(range.clone()).filter(|(_, is_member)| **is_member);
                let members: Vec<_> = members.map(|(id, _)| *id).collect();
                let unstored = members.iter().filter(|id| !self.stored.contains(**id));
                tx.add_messages(unstored.map(|id| self.message(*id)).collect());
                tx.fill_counter_hole(key, &range, &members, Some(self.count()));
                members.iter().for_each(|id| self.stored.insert(&(*id..=*id)));
            }
        }
        true
    }
}

fn random_sessions(postbox: &mut Postbox) -> Result<Vec<Value>, Error> {
    let session = |seed| {
        let mut server = Server::new(seed);
        let counter = key(server.peer, None, MENTION);
        postbox.transaction(|tx| server.reset(tx, &counter))?;
        let mut observations = Vec::new();
        for step in 0..40 {
            if postbox.transaction(|tx| server.step(tx, &counter))? {
                observations.push(postbox.transaction(|tx| {
                    let members = tx.tables().history.counters.members(&counter, i32::MIN, 0);
                    json!([step, stats(tx, &counter), holes(tx, &counter), members])
                })?);
            }
        }
        Ok(json!([seed, observations]))
    };
    (1..=120).map(session).collect()
}

impl Probe {
    pub fn counter_checks(&mut self, name: &str) -> Result<Vec<Value>, Error> {
        let mut postbox = self.own(seed())?;
        match name.split_once('-') {
            Some(("mcc", name)) => conversion(&mut postbox, name),
            Some(("mcsv", name)) => watched(&mut postbox, name),
            Some(("mci", name)) if name.starts_with("change-") || name.contains("moves") => {
                versions(&mut postbox, name)
            }
            Some(("mci", name)) => members(&mut postbox, name),
            Some(("mcr", "survive-cache-clear")) => after_cache_clear(&mut postbox),
            Some(("mcr", "random-sessions")) => random_sessions(&mut postbox),
            _ => unsupported(name),
        }
    }

    pub fn last_counters(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        match text(&op[1]) {
            "index" => self.postbox.transaction(|tx| {
                let mut changes = CounterChanges::default();
                op[2..].iter().filter_map(|a| change_counter(tx, list(a), &mut changes)).collect()
            }),
            name => unsupported(&format!("countlast {name}")),
        }
    }
}

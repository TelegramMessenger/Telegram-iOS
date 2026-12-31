use postbox_core::history_entries::{Anchor, HoleDirection};
use postbox_core::history_view::{HistoryAnchor, HistoryRequest, HistorySnapshot, HistoryView, SnapshotEntry};
use postbox_core::holes::{HolePlace, HoleSpace};
use postbox_core::host::Object;
use postbox_core::ids::{IdRange, MessageId, MessageIndex, PeerId};
use postbox_core::interest_view::{InterestKey, InterestMedia, InterestView};
use postbox_core::message::StoreMessage;
use postbox_core::postbox::{Error, Postbox, Tables};
use postbox_core::read_states::{unread_count, ReadPosition, ReadState};
use postbox_core::rendered_message::Message;
use postbox_core::view::{CombinedPart, ViewKey};
use serde_json::{json, Value};

use crate::fixtures::{cached_data, media_id, title};
use crate::history::ids;
use crate::history_checks::{message, put_peer, user, ALL};
use crate::objects::{value, MEDIA, PEER, REFERENCE};
use crate::{sample, table_checks, text, unsupported, Samples};

const SHARED: i64 = 9_999_999;

struct Room {
    postbox: Postbox,
    peer: PeerId,
}

fn fields(snapshot: &HistorySnapshot) -> Value {
    let texts: Vec<_> = snapshot.entries.iter().map(|entry| &entry.entry.message.stored.text).collect();
    let anchor = if let Anchor::Index(index) = snapshot.anchor { Some(index.id.id) } else { None };
    json!({
        "loading": snapshot.is_loading,
        "anchor only": snapshot.is_anchor_only,
        "loading earlier": snapshot.is_loading_earlier,
        "hole earlier": snapshot.has_hole_below,
        "hole later": snapshot.has_hole_above,
        "texts": texts,
        "ids": ids(snapshot),
        "anchor": anchor,
        "read": snapshot.last_read.map(|index| index.id.id),
    })
}

fn pick(fields: &Value, names: &[&str]) -> Vec<Value> {
    names.iter().map(|name| fields[name].clone()).collect()
}

fn post(peer: PeerId, id: i32) -> StoreMessage {
    message(peer, id, id * 10, &format!("post {id}"))
}

impl Room {
    fn new(mut postbox: Postbox, peer: i64) -> Result<Self, Error> {
        let peer = user(peer);
        postbox.transaction(|tx| put_peer(tx, peer, "chat", false))?;
        Ok(Self { postbox, peer })
    }

    fn id(&self, id: i32) -> MessageId {
        MessageId { peer: self.peer, namespace: 0, id }
    }

    fn put(&mut self, messages: Vec<StoreMessage>) -> Result<(), Error> {
        self.postbox.transaction(|tx| tx.add_messages(messages)).map(drop)
    }

    fn close(&mut self, range: IdRange) -> Result<(), Error> {
        let place = HolePlace::everywhere(self.peer, 0, None);
        self.postbox.transaction(|tx| tx.close_history_range(&place, &range))
    }

    fn put_under_hole(&mut self, id: i32, hole: IdRange) -> Result<(), Error> {
        let (place, message) = (HolePlace::everywhere(self.peer, 0, None), post(self.peer, id));
        self.postbox.transaction(|tx| {
            tx.add_hole(&place, &hole);
            tx.add_messages(vec![message]);
        })
    }

    fn fill(&mut self, posts: IdRange, closed: IdRange) -> Result<(), Error> {
        let place = HolePlace::everywhere(self.peer, 0, None);
        let posts: Vec<_> = posts.map(|id| post(self.peer, id)).collect();
        self.postbox.transaction(|tx| {
            tx.add_messages(posts);
            tx.close_history_range(&place, &closed);
        })
    }

    fn watch(
        &mut self,
        anchor: HistoryAnchor,
        count: usize,
        edit: impl FnOnce(&mut HistoryRequest),
        shown: impl Fn(&HistoryView) -> Value + 'static,
    ) -> Result<Samples, Error> {
        let peer = self.peer;
        let view = |tables: &Tables| {
            let mut request = HistoryRequest::new(tables.chat_location(peer, None), anchor, count);
            edit(&mut request);
            HistoryView::new(tables, request)
        };
        sample(&mut self.postbox, view, shown).map(|(_, samples)| samples)
    }

    fn watch_kept(&mut self, anchor: HistoryAnchor, kept: IdRange) -> Result<Samples, Error> {
        let kept = kept.map(|id| self.id(id)).collect();
        self.watch(anchor, 20, |request| request.kept_ids = kept, |view| fields(&view.snapshot()))
    }

    fn wants(&self, id: i32) -> bool {
        self.postbox.wanted_holes().history.iter().any(|wanted| {
            let is_here = wanted.hole.peer == self.peer && wanted.space == HoleSpace::Everywhere;
            is_here
                && match wanted.hole.direction {
                    HoleDirection::Around(around) => around == id,
                    HoleDirection::Range { start, end } => (start.min(end)..=start.max(end)).contains(&id),
                }
        })
    }

    fn watch_around(&mut self, id: i32) -> Result<Samples, Error> {
        let anchor = HistoryAnchor::Message(self.id(id));
        self.watch(anchor, 10, |request| request.shows_anchor_while_loading = true, |view| fields(&view.snapshot()))
    }

    fn put_joined(&mut self, album: Option<i64>) -> Result<(), Error> {
        let messages = [(3, "older"), (5, "a"), (6, "b"), (7, "c")].map(|(id, text)| {
            let mut message = message(self.peer, id, id * 10, text);
            message.data.grouping_key = album.filter(|_| matches!(id, 5 | 6));
            message
        });
        self.put(messages.into())?;
        self.close(5..=i32::MAX - 1)
    }
}

fn anchor_loading(postbox: Postbox, name: &str) -> Result<Vec<Value>, Error> {
    let mut room = Room::new(postbox, 700)?;
    let peer = room.peer;
    if name == "album-siblings" {
        let messages = [(5, "a"), (6, "b")].map(|(id, text)| {
            let mut message = message(peer, id, 50, text);
            message.data.grouping_key = Some(1);
            message
        });
        room.put(messages.into())?;
        return Ok(pick(&room.watch_around(6)?.take()[0], &["anchor only", "ids", "texts"]));
    }
    if name.starts_with("copy-") || name == "loaded-hole-below" {
        room.put_joined((name == "copy-album").then_some(1))?;
        if name == "loaded-hole-below" {
            let names = ["loading", "anchor only", "hole earlier", "texts", "anchor"];
            return Ok(pick(&room.watch_around(6)?.take()[0], &names));
        }
        let anchor = HistoryAnchor::Message(room.id(6));
        let copy = |view: &HistoryView| json!(view.snapshot().anchor_only().as_ref().map(fields));
        let copy = room.watch(anchor, 10, |request| request.shows_anchor_while_loading = true, copy)?.take();
        let names = ["texts", "loading", "loading earlier", "anchor only", "hole earlier", "hole later", "anchor"];
        return Ok(pick(&copy[0], if name == "copy-album" { &["ids", "texts"] } else { &names }));
    }
    if name == "no-read-claim" {
        let states = [(0, ReadState::ids(3, 0, 10, 2, false))].into();
        room.postbox.transaction(|tx| tx.reset_read_states(&[(peer, states)].into()))?;
    }
    room.put(vec![message(peer, 5, 50, "post")])?;
    let samples = room.watch_around(5)?;
    let names: &[&str] = match name {
        "inside-hole" => {
            &["loading", "anchor only", "loading earlier", "hole earlier", "hole later", "texts", "anchor"]
        }
        "no-read-claim" => &["loading", "anchor only", "texts", "read"],
        "edit-updates" => {
            let (id, edited) = (room.id(5), message(peer, 5, 50, "edited"));
            room.postbox.transaction(|tx| tx.update_message(id, |_| Some(edited)))?;
            &["loading", "texts"]
        }
        "remove-hole" => {
            room.close(ALL)?;
            &["loading", "anchor only", "texts", "ids", "anchor"]
        }
        name => unsupported(&format!("anchor-loading-{name}")),
    };
    let samples = samples.take();
    Ok(samples.last().map(|sample| pick(sample, names)).unwrap_or_default())
}

fn joined_history(postbox: Postbox, name: &str) -> Result<Vec<Value>, Error> {
    let mut room = Room::new(postbox, 600)?;
    let (channel, group) = (room.peer, user(601));
    room.postbox.transaction(|tx| put_peer(tx, group, "group", false))?;
    let is_clipped = name == "hole-clips-group";
    let tagged = |peer, namespace, id, timestamp| {
        let mut message = message(peer, id, timestamp, "");
        message.namespace = namespace;
        message.data.tags = 1;
        message
    };
    if is_clipped {
        room.put([1, 2, 3].map(|id| tagged(group, 0, id, id * 100)).into())?;
        room.put([10, 11].map(|id| tagged(channel, 0, id, id * 100)).into())?;
        let earlier = cached_data(json!([]), Some(MessageId { peer: group, namespace: 0, id: 3 }));
        room.postbox.transaction(|tx| {
            tx.add_hole(&HolePlace::new(channel, 0, None, HoleSpace::Tag(1)), &(1..=9));
            tx.update_cached_peer_data(channel, |_| Some(earlier));
        })?;
    } else {
        room.put(vec![tagged(channel, 0, 1, 1000), tagged(channel, 0, 2, 2000)])?;
        room.put(vec![tagged(channel, 1, 1, 1500)])?;
    }
    let tag = |request: &mut HistoryRequest| {
        request.space = HoleSpace::Tag(1);
        request.has_positions = true;
    };
    let places = move |view: &HistoryView| {
        let snapshot = view.snapshot();
        let place = |entry: &SnapshotEntry| {
            let id = entry.index().id;
            let chat = if id.peer == channel { "channel" } else { "group" };
            let place = format!("{chat} {}:{}", id.namespace, id.id);
            match entry.location().filter(|_| !is_clipped) {
                Some(location) => format!("{place} {} of {}", location.index, location.count),
                None => place,
            }
        };
        snapshot.entries.iter().map(place).collect()
    };
    room.watch(HistoryAnchor::Latest, 20, tag, places).map(|samples| samples.take())
}

fn held_back(postbox: Postbox, name: &str) -> Result<Vec<Value>, Error> {
    let mut room = Room::new(postbox, 730)?;
    let shown = |samples: &Samples| samples.take().last().map_or(Value::Null, |sample| sample["ids"].clone());
    if name == "below-added-hole" {
        room.put([2, 4].map(|id| post(room.peer, id)).into())?;
        room.close(5..=i32::MAX - 1)?;
        let samples = room.watch(HistoryAnchor::Latest, 20, |_| {}, |view| fields(&view.snapshot()))?;
        let mut reads = vec![shown(&samples)];
        room.put_under_hole(14, 7..=13)?;
        reads.push(shown(&samples));
        room.put(vec![post(room.peer, 7)])?;
        reads.push(shown(&samples));
        room.fill(8..=13, 7..=13)?;
        reads.push(shown(&samples));
        return Ok(reads);
    }
    room.fill(1..=5, ALL)?;
    match name {
        "new-view-reports-hole" => {
            room.put_under_hole(9, 6..=8)?;
            room.fill(8..=8, 8..=8)?;
            let samples = room.watch_kept(HistoryAnchor::Latest, 1..=5)?;
            Ok(vec![shown(&samples), json!(room.wants(7))])
        }
        "clipped-holds-newer" => {
            room.put_under_hole(7, 1..=6)?;
            let samples = room.watch_kept(HistoryAnchor::Latest, 1..=5)?;
            let mut reads = vec![shown(&samples)];
            room.put(vec![post(room.peer, 6)])?;
            reads.push(shown(&samples));
            room.close(1..=6)?;
            reads.push(shown(&samples));
            Ok(reads)
        }
        name => unsupported(&format!("holdback-{name}")),
    }
}

fn kept_messages(postbox: Postbox) -> Result<Vec<Value>, Error> {
    let mut room = Room::new(postbox, 720)?;
    room.fill(1..=9, ALL)?;
    let place = HolePlace::everywhere(room.peer, 0, None);
    room.postbox.transaction(|tx| tx.add_hole(&place, &(1..=8)))?;
    let anchor = HistoryAnchor::Index(MessageIndex { id: room.id(5), timestamp: 50 });
    let samples = room.watch_kept(anchor, 1..=9)?.take();
    let mut reads = pick(&samples[0], &["loading", "ids"]);
    reads.push(json!(room.wants(5)));
    Ok(reads)
}

fn late_target(postbox: Postbox) -> Result<Vec<Value>, Error> {
    let mut room = Room::new(postbox, 600)?;
    room.postbox.transaction(|tx| put_peer(tx, user(601), "other", false))?;
    room.close(ALL)?;
    let target = MessageId { peer: user(601), namespace: 0, id: 7 };
    let answered = move |view: &HistoryView| {
        let snapshot = view.snapshot();
        let reply = snapshot.entries.first().map(|entry| &entry.entry.message);
        json!(reply.and_then(|reply| reply.associated_messages.get(&target)).map(|message| &message.stored.text))
    };
    let samples = room.watch(HistoryAnchor::Latest, 10, |_| {}, answered)?;
    let mut reply = message(room.peer, 2, 20, "m2");
    reply.data.attributes = vec![REFERENCE.object(&json!([target.peer.to_i64(), 0, target.id]))];
    room.put(vec![reply.clone()])?;
    room.postbox.transaction(|tx| {
        tx.add_messages(vec![message(target.peer, 7, 5, "m7")]);
        tx.add_messages(vec![reply]);
    })?;
    Ok(samples.take().split_off(1))
}

fn cached_peers(postbox: Postbox, is_updated: bool) -> Result<Vec<Value>, Error> {
    let mut room = Room::new(postbox, 500)?;
    let chat = room.peer;
    room.postbox.transaction(|tx| {
        for (id, title) in [(499, "container"), (501, "bot"), (502, "user")] {
            put_peer(tx, user(id), title, false);
        }
        tx.update_peer(chat, |_| Some(PEER.object(&json!([500, "chat", 499]))));
        tx.update_cached_peer_data(chat, |_| Some(cached_data(json!([501]), None)));
    })?;
    let peers = move |view: &HistoryView| match view.companions() {
        [CombinedPart::Peer(view)] => {
            let others = view.peers.iter().filter(|(id, _)| **id != chat);
            others.map(|(id, peer)| json!([id.id, value(peer)[0]])).collect()
        }
        _ => unreachable!("only the requested part"),
    };
    let samples =
        room.watch(HistoryAnchor::Latest, 10, |request| request.companions = vec![ViewKey::Peer(chat)], peers)?;
    if is_updated {
        room.postbox.transaction(|tx| tx.update_cached_peer_data(chat, |_| Some(cached_data(json!([502]), None))))?;
    }
    Ok(samples.take())
}

fn hole_in_transaction(postbox: Postbox) -> Result<Vec<Value>, Error> {
    let mut room = Room::new(postbox, 910)?;
    room.close(ALL)?;
    let place = HolePlace::everywhere(room.peer, 0, None);
    room.postbox.transaction(|tx| tx.add_hole(&place, &(1..=100)))?;
    let anchor = HistoryAnchor::Message(room.id(50));
    let request = |tables: &Tables| HistoryRequest {
        wants_holes_filled: false,
        ..HistoryRequest::new(tables.chat_location(place.peer, None), anchor, 40)
    };
    let request = room.postbox.read(request)?;
    let shown = Samples::default();
    let wanted = shown.clone();
    room.postbox.watch_wanted_holes(|holes| holes.history.len(), move |count| wanted.push(json!(count)));
    let is_loading = room.postbox.transaction(|tx| HistoryView::new(tx.tables(), request).snapshot().is_loading)?;
    let shown: u64 = shown.take().iter().filter_map(Value::as_u64).sum();
    Ok(vec![json!(is_loading), json!(shown)])
}

fn embedded(label: String) -> Object {
    MEDIA.object(&json!([null, label]))
}

fn referenced(id: i64, label: String) -> Object {
    MEDIA.object(&json!([id, label]))
}

fn interest_message(peer: PeerId, id: i32, content: usize, version: usize) -> StoreMessage {
    let own = |number| i64::from(id) * 100 + number;
    let embedded = |number| embedded(format!("e{id}.{number}.{version}"));
    let numbered = |number| referenced(own(number), format!("r{id}.{number}.{version}"));
    let mut message = message(peer, id, 1000 + id, &format!("m{id}"));
    message.media = match content {
        2 => vec![embedded(0)],
        3 => vec![embedded(0), embedded(1)],
        4 => vec![numbered(0)],
        5 => vec![numbered(0), numbered(1)],
        6 => vec![self::embedded(format!("e{id}.{version}")), referenced(own(50), format!("r{id}.{version}"))],
        7 => vec![referenced(SHARED, format!("s.{version}"))],
        _ => Vec::new(),
    };
    message
}

fn label(media: &Object) -> Value {
    value(media)[1].clone()
}

impl Room {
    fn read_up_to(&mut self, id: i32, count: i32) -> Result<(), Error> {
        let state = [(0, ReadState::ids(id, id, 1000, count, false))].into();
        let states = [(self.peer, state)].into();
        self.postbox.transaction(|tx| tx.reset_read_states(&states))
    }

    fn watch_interest(
        &mut self,
        contents: &[(i32, usize)],
        (read, unread): (i32, i32),
        shown: impl Fn(&InterestView) -> Value + 'static,
    ) -> Result<Samples, Error> {
        self.put(contents.iter().map(|(id, content)| interest_message(self.peer, *id, *content, 0)).collect())?;
        self.close(ALL)?;
        self.read_up_to(read, unread)?;
        let key = InterestKey { peer: self.peer, thread: None, namespace: 0, count: 20 };
        let (_, samples) = sample(&mut self.postbox, |tables| InterestView::new(tables, key), shown)?;
        Ok(samples)
    }

    fn update_content(&mut self, id: i32, content: usize, version: usize) -> Result<(), Error> {
        let (id, message) = (self.id(id), interest_message(self.peer, id, content, version));
        self.postbox.transaction(|tx| tx.update_message(id, |_| Some(message)))
    }

    fn stored_media(&mut self) -> Result<[Value; 2], Error> {
        let peer = self.peer;
        self.postbox.read(|tables| {
            let states = tables.history.read_states.get(peer).unwrap_or_default();
            let incoming = states.get(&0).and_then(|state| match state.position {
                ReadPosition::Ids { incoming, .. } => Some(incoming),
                _ => None,
            });
            let messages = (1..=60).filter_map(|id| tables.message(MessageId { peer, namespace: 0, id }));
            let row = |message: Message| {
                let media: Vec<_> = message.media.iter().map(label).collect();
                json!([message.id().id, message.stored.index.timestamp, media])
            };
            [json!([incoming, unread_count(&states)]), messages.map(row).collect()]
        })
    }
}

fn interest(view: &InterestView) -> Value {
    let row = |item: &InterestMedia| format!("{}:{}", item.index.id.id, text(&label(&item.media)));
    let hole = view.hole().map(|hole| format!("{hole:?}"));
    json!([view.media().iter().map(row).collect::<Vec<_>>(), hole])
}

struct Random(u64);

impl Random {
    fn next(&mut self, bound: usize) -> usize {
        self.0 = self.0.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        ((self.0 >> 33) % bound as u64) as usize
    }

    fn pick(&mut self, ids: &[i32]) -> Option<i32> {
        if ids.is_empty() {
            None
        } else {
            Some(ids[self.next(ids.len())])
        }
    }
}

fn random_interest(postbox: Postbox, seed: &Value) -> Result<Vec<Value>, Error> {
    let mut room = Room::new(postbox, 410)?;
    let mut random = Random(text(seed).parse().expect("seed"));
    let mut contents = Vec::new();
    for id in 1..=10 {
        if random.next(3) != 0 || id == 5 {
            contents.push((id, random.next(8)));
        }
    }
    let mut present: Vec<i32> = contents.iter().map(|(id, _)| *id).collect();
    let mut read = 5;
    let events = room.watch_interest(&contents, (read, 3), interest)?;
    let mut shown = Value::Null;
    let mut samples = Vec::new();
    for step in 0..=300_usize {
        let mut action = Vec::new();
        if let Some(version) = step.checked_sub(1) {
            action.push(random.next(6));
            match action[0] {
                0 => {
                    let id = 1 + random.next(10);
                    action.push(id);
                    let id = id as i32;
                    if let Err(place) = present.binary_search(&id) {
                        present.insert(place, id);
                        let content = random.next(8);
                        action.push(content);
                        room.put(vec![interest_message(room.peer, id, content, version)])?;
                    }
                }
                1 => {
                    let others: Vec<_> = present.iter().copied().filter(|id| *id != read).collect();
                    if let Some(id) = random.pick(&others) {
                        action.push(id as usize);
                        present.retain(|other| *other != id);
                        let id = room.id(id);
                        room.postbox.transaction(|tx| tx.delete_messages(&[id], |_| {}))?;
                    }
                }
                2 | 3 => {
                    if let Some(id) = random.pick(&present) {
                        let content = random.next(8);
                        action.extend([id as usize, content]);
                        room.update_content(id, content, version)?;
                    }
                }
                4 => {
                    let media = referenced(SHARED, format!("s.u{version}"));
                    let id = media_id(SHARED);
                    room.postbox.transaction(|tx| tx.update_media(id, Some(&media)))?;
                }
                _ => {
                    if let Some(id) = random.pick(&present) {
                        action.push(id as usize);
                        read = id;
                        let unread = present.iter().filter(|other| **other > read).count() as i32;
                        room.read_up_to(read, unread.max(1))?;
                    }
                }
            }
        }
        shown = events.take().pop().unwrap_or(shown);
        let [state, stored] = room.stored_media()?;
        samples.push(json!([action, read, state, stored, shown[0], shown[1]]));
    }
    Ok(vec![seed.clone(), json!(samples), shown[0].clone()])
}

fn interest_media(postbox: Postbox, name: &str) -> Result<Vec<Value>, Error> {
    let mut room = Room::new(postbox, 410)?;
    let media = |samples: &Samples| samples.take().last().map_or(Value::Null, |sample| sample[0].clone());
    match name {
        "after-anchor" => {
            let contents = [(1, 2), (2, 0), (3, 0), (4, 4), (5, 0), (6, 3), (7, 4)];
            let samples = room.watch_interest(&contents, (3, 4), interest)?;
            Ok(vec![media(&samples)])
        }
        "in-anchor" => {
            let samples = room.watch_interest(&[(1, 0), (2, 6), (3, 0)], (2, 1), interest)?;
            Ok(vec![media(&samples)])
        }
        "edit-remove-replace" => {
            let samples = room.watch_interest(&[(1, 0), (2, 2), (3, 4)], (1, 2), interest)?;
            let mut reads = vec![media(&samples)];
            room.update_content(2, 0, 0)?;
            reads.push(media(&samples));
            room.update_content(3, 2, 1)?;
            reads.push(media(&samples));
            Ok(reads)
        }
        "rename-chat" => {
            let peer = room.peer;
            room.postbox.transaction(|tx| put_peer(tx, peer, "Chat", false))?;
            let chat = |view: &InterestView| json!(title(view.media().first().map(|item| &item.peer)));
            let samples = room.watch_interest(&[(1, 0), (2, 2)], (1, 1), chat)?;
            room.postbox.transaction(|tx| put_peer(tx, peer, "Renamed", false))?;
            Ok(samples.take())
        }
        name => unsupported(&format!("interest-media-{name}")),
    }
}

pub fn run(postbox: Postbox, op: &[Value]) -> Result<Vec<Value>, Error> {
    let name = text(&op[1]);
    match name {
        "kept-messages-report-hole" => kept_messages(postbox),
        "late-associated-cross-peer-readd" => late_target(postbox),
        "additional-data-initial-cached-peers" => cached_peers(postbox, false),
        "additional-data-updated-cached-peers" => cached_peers(postbox, true),
        "tx-view-state-no-hole" => hole_in_transaction(postbox),
        "interest-media-random" => random_interest(postbox, &op[2]),
        name => {
            if let Some(name) = name.strip_prefix("anchor-loading-") {
                anchor_loading(postbox, name)
            } else if let Some(name) = name.strip_prefix("combined-location-") {
                joined_history(postbox, name)
            } else if let Some(name) = name.strip_prefix("holdback-") {
                held_back(postbox, name)
            } else if let Some(name) = name.strip_prefix("interest-media-") {
                interest_media(postbox, name)
            } else {
                table_checks::run(postbox, name)
            }
        }
    }
}

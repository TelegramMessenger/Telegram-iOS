use std::collections::{BTreeMap, BTreeSet};

use postbox_core::chat_list::ChatInclusion;
use postbox_core::chat_list_view::{ChatListItem, ChatListRequest, ChatListView};
use postbox_core::chat_rows::ChatThread;
use postbox_core::counters::{CounterKey, MENTION};
use postbox_core::holes::{HolePlace, HoleSpace, ALL_IDS};
use postbox_core::ids::{IdRange, MessageId, MessageIndex, PeerId};
use postbox_core::message::{flags, StoreMessage};
use postbox_core::postbox::{Error, Postbox, Tables, Transaction};
use postbox_core::read_states::{unread_count, ReadPosition, ReadState, ReadSync, ReadSyncView, UnreadStateView};
use postbox_core::seed::Seed;
use postbox_core::thread_views::{ThreadHolesView, ThreadListKind, ThreadListView};
use postbox_core::threads::{ThreadInfo, ThreadListState, ThreadPosition};
use serde_json::{json, Value};

use crate::convert::ranges;
use crate::fixtures::text_message;
use crate::objects::PEER;
use crate::{bytes, hex, list, open_own, recent_checks, sample, text, unsupported, window_checks, Fixtures, Probe};

pub const ALL: IdRange = 1..=i32::MAX - 1;

pub fn user(id: i64) -> PeerId {
    PeerId { namespace: 0, id }
}

pub fn message(peer: PeerId, id: i32, timestamp: i32, text: &str) -> StoreMessage {
    let mut message = text_message(MessageId { peer, namespace: 0, id }, timestamp, text);
    message.data.flags = flags::INCOMING;
    message
}

pub fn put_peer(tx: &mut Transaction, peer: PeerId, title: &str, is_forum: bool) {
    let value = PEER.object(&json!([peer.to_i64(), title, null, null, false, is_forum]));
    tx.update_peer(peer, |_| Some(value));
}

fn seed(has_thread_holes: bool) -> Seed {
    Seed {
        chat_namespaces: [0].into(),
        holes: BTreeMap::from([(0, BTreeMap::from([(0, BTreeSet::new())]))]),
        thread_holes: Box::new(move |_, _| if has_thread_holes { vec![0] } else { Vec::new() }),
        ..Seed::default()
    }
}

fn utf16(text: &str) -> Value {
    json!([text.encode_utf16().collect::<Vec<_>>(), hex(text.as_bytes())])
}

fn stored_texts(mut postbox: Postbox, texts: &[Value]) -> Result<Vec<Value>, Error> {
    let store = |(text, id): (&Value, i32)| {
        let text = String::from_utf8(bytes(text)).expect("text");
        let message = message(user(260), id, 1000 + id, &text);
        postbox.transaction(|tx| tx.add_messages(vec![message]))?;
        let id = MessageId { peer: user(260), namespace: 0, id };
        postbox.read(|tables| tables.history.message(id).map_or(Value::Null, |message| utf16(&message.text)))
    };
    texts.iter().zip(1..).map(store).collect()
}

fn topic(tx: &mut Transaction, thread: i64, title: &str, max_outgoing_read: i32) {
    let info = ThreadInfo { data: title.as_bytes().to_vec(), max_outgoing_read, ..ThreadInfo::default() };
    tx.set_thread_info(user(900), thread, Some(info));
}

fn put_forum(tx: &mut Transaction) {
    put_peer(tx, user(900), "Forum", true);
    tx.set_chat_inclusion(user(900), ChatInclusion::Included { group: 0, pin: None, minimum: None });
    let topics = [1, 2].map(|id| {
        let mut message = message(user(900), id, 1000 + id, &format!("m{id}"));
        message.data.thread = Some(id.into());
        message
    });
    tx.add_messages(topics.into());
}

fn chat_topics(mut postbox: Postbox, title: &str, max_outgoing_read: i32) -> Result<Vec<Value>, Error> {
    postbox.transaction(|tx| {
        put_forum(tx);
        put_peer(tx, user(901), "Chat", false);
        tx.set_chat_inclusion(user(901), ChatInclusion::Included { group: 0, pin: None, minimum: None });
        tx.add_messages(vec![message(user(901), 1, 1001, "m1")]);
        topic(tx, 1, "General", 0);
        topic(tx, 2, "Old", 0);
    })?;
    let row = |view: &ChatListView| {
        let title = |thread: &ChatThread| String::from_utf8_lossy(&thread.info.data).into_owned();
        let forum = view.items().into_iter().find_map(|item| match item {
            ChatListItem::Chat(row) if row.id() == user(900) => Some(row),
            _ => None,
        });
        json!(forum.map(|row| {
            let titles: Vec<_> = row.first_threads.iter().map(title).collect();
            let top = row.top_thread.as_ref();
            (top.map(title), titles, top.map(|thread| thread.info.max_outgoing_read))
        }))
    };
    let (_, samples) = sample(&mut postbox, |tables| ChatListView::new(tables, ChatListRequest::top(0, 10)), row)?;
    postbox.transaction(|tx| topic(tx, 2, title, max_outgoing_read))?;
    Ok(samples.take())
}

fn topic_counters(mut postbox: Postbox) -> Result<Vec<Value>, Error> {
    let key = |thread| CounterKey { peer: user(900), thread, kind: MENTION };
    postbox.transaction(|tx| {
        put_forum(tx);
        topic(tx, 1, "t1", 0);
        topic(tx, 2, "t2", 0);
        let boundary = ThreadPosition { timestamp: 0, thread: 1, message: 1 };
        let state = ThreadListState { data: Vec::new(), valid_boundary: Some(boundary) };
        tx.set_thread_list_state(user(900), Some(&state));
        tx.reset_counter(&key(None), 2, (9, true), &[]);
        tx.reset_counter(&key(Some(1)), 2, (4, true), &[]);
    })?;
    let counts = |view: &ThreadListView| {
        let count = |thread| {
            let row = view.rows().iter().find(|row| row.thread == thread)?;
            row.counters.get(&MENTION).map(|stats| stats.count)
        };
        json!([count(1), count(2)])
    };
    let kind = ThreadListKind::Topics { counter_kinds: MENTION };
    let (_, samples) = sample(&mut postbox, |tables| ThreadListView::new(tables, user(900), kind), counts)?;
    postbox.transaction(|tx| tx.set_unstored_counter_member(&key(Some(1)), 20, true))?;
    let samples = samples.take();
    Ok(vec![samples[0][0].clone(), samples[0][1].clone(), samples[1][0].clone()])
}

fn chat_read_state(mut postbox: Postbox) -> Result<Vec<Value>, Error> {
    let peer = user(701);
    let reset = |tx: &mut Transaction, incoming, count| {
        tx.reset_read_states(&[(peer, [(0, ReadState::ids(incoming, 1, 5, count, false))].into())].into());
    };
    postbox.transaction(|tx| {
        put_peer(tx, peer, "Chat", false);
        reset(tx, 1, 4);
    })?;
    let count = |view: &UnreadStateView| json!(view.states().map(unread_count));
    let (_, samples) = sample(&mut postbox, |tables| UnreadStateView::new(tables, peer, true), count)?;
    postbox.transaction(|tx| reset(tx, 5, 0))?;
    Ok(samples.take())
}

fn holes_above(mut postbox: Postbox) -> Result<Vec<Value>, Error> {
    postbox.transaction(|tx| {
        let answers = |tx: &Transaction, thread| {
            let answer = |id| {
                let holes = tx.tables().history.holes.containing(user(900), 0, thread, id);
                let name = |space| if space == HoleSpace::Everywhere { "everywhere" } else { "tag" };
                let fields = holes.into_iter().map(|(space, range)| (name(space), [*range.start(), *range.end()]));
                json!(fields.collect::<BTreeMap<_, _>>())
            };
            json!([10, 100].map(answer))
        };
        let place = |thread| HolePlace::everywhere(user(900), 0, thread);
        tx.close_history_range(&place(None), &ALL);
        tx.add_hole(&place(None), &(50..=100));
        tx.add_hole(&place(Some(7)), &(50..=100));
        vec![answers(tx, None), answers(tx, Some(7))]
    })
}

fn extent(view: &ThreadHolesView) -> Value {
    json!([view.holes().map(ranges), view.newest()])
}

fn followed_topic(mut postbox: Postbox) -> Result<Vec<Value>, Error> {
    let place = |thread| HolePlace::everywhere(user(1), 0, Some(thread));
    let put = |tx: &mut Transaction, id: i32, thread| {
        let mut message = message(user(1), id, id, "");
        message.data.thread = Some(thread);
        tx.add_messages(vec![message]);
    };
    postbox.transaction(|tx| tx.close_history_range(&place(5), &ALL))?;
    let (_, samples) = sample(&mut postbox, |tables| ThreadHolesView::new(tables, user(1), 5, 0), extent)?;
    postbox.transaction(|tx| put(tx, 7, 5))?;
    postbox.transaction(|tx| tx.add_hole(&place(5), &(3..=6)))?;
    postbox.transaction(|tx| put(tx, 9, 6))?;
    postbox.transaction(|tx| tx.add_hole(&place(6), &(1..=8)))?;
    postbox.transaction(|tx| put(tx, 8, 5))?;
    let samples = samples.take();
    let field = |sample: usize, field: usize| samples[sample][field].clone();
    Ok(vec![field(0, 0), field(0, 1), field(1, 1), field(2, 0), field(3, 1), field(3, 0)])
}

fn unopened_topic(mut postbox: Postbox) -> Result<Vec<Value>, Error> {
    let (_, samples) = sample(&mut postbox, |tables| ThreadHolesView::new(tables, user(1), 5, 0), extent)?;
    let place = HolePlace::everywhere(user(1), 0, Some(5));
    let holes = postbox.transaction(|tx| ranges(&tx.holes(&place, &ALL_IDS)))?;
    Ok(vec![json!(samples.take()[0][0].is_null()), holes])
}

fn secret_read(mut postbox: Postbox, name: &str) -> Result<Vec<Value>, Error> {
    let peer = user(900);
    let index = |namespace, timestamp| MessageIndex { id: MessageId { peer, namespace, id: 1 }, timestamp };
    let is_marked = name == "mark-unread";
    postbox.transaction(|tx| {
        put_peer(tx, peer, "Secret", false);
        if !is_marked {
            tx.add_messages(vec![message(peer, 1, 1_700_000_001, "m1")]);
        }
        let start = MessageIndex::lowest_in(peer, 0);
        let position = ReadPosition::Indices { incoming: start, outgoing: start };
        let state = ReadState { position, count: i32::from(!is_marked), is_marked_unread: false };
        tx.reset_read_states(&[(peer, [(0, state)].into())].into());
    })?;
    let operation = move |view: &ReadSyncView| match view.operations().get(&peer) {
        None => Value::Null,
        Some(ReadSync::Validate) => json!("validate"),
        Some(ReadSync::Push { .. }) => json!("push"),
    };
    let view = |tables: &Tables| ReadSyncView::new(&tables.history.read_sync, &tables.history.read_states);
    let (_, samples) = sample(&mut postbox, view, operation)?;
    postbox.transaction(|tx| match name {
        "id-only" => drop(tx.read_interactively(index(0, 0))),
        "full-index" => drop(tx.read_interactively(index(0, 1_700_000_001))),
        "unknown-ns" => drop(tx.read_interactively(index(1, 0))),
        "mark-unread" => tx.mark_unread(peer, 0, true, true),
        name => unsupported(&format!("secret-read-{name}")),
    })?;
    let states = postbox.read(|tables| tables.history.read_states.get(peer))?.unwrap_or_default();
    let mut reads = samples.take();
    reads.push(match states.get(&0).map(|state| state.position) {
        Some(ReadPosition::Indices { incoming, .. }) => json!(incoming.timestamp),
        _ => Value::Null,
    });
    if name == "unknown-ns" {
        reads.push(json!(unread_count(&states)));
    }
    Ok(reads)
}

impl Probe {
    pub fn own(&mut self, seed: Seed) -> Result<Postbox, Error> {
        self.own_databases += 1;
        open_own(&self.directory, &format!("own-{}", self.own_databases), Fixtures::default(), seed)
    }

    pub fn history_checks(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let name = text(&op[1]);
        match name {
            "bench-space-newest-id" => return self.newest_ids_in_long_history(),
            "bench-thread-tag-spaces" => return self.holes_of_many_topics(),
            _ => {}
        }
        let mut postbox = self.own(seed(name.starts_with("thread-holes-view-")))?;
        match name {
            "chatlist-rename-top-topic" => {
                let rows = chat_topics(postbox, "New", 0)?;
                Ok(rows.iter().flat_map(|row| [row[0].clone(), row[1].clone()]).collect())
            }
            "chatlist-outgoing-topic-read" => {
                let rows = chat_topics(postbox, "Old", 2)?;
                Ok(vec![rows[1][2].clone(), rows[1][0].clone()])
            }
            "thread-index-topic-counters" => topic_counters(postbox),
            "forum-regular-chat-read-state" => chat_read_state(postbox),
            "hole-containing-strictly-above" => holes_above(postbox),
            "bom-message-keeps-leading" => Ok(list(&stored_texts(postbox, &op[2..])?[0]).to_vec()),
            "bom-message-otherwise-unchanged" => stored_texts(postbox, list(&op[2])),
            "thread-holes-view-follows" => followed_topic(postbox),
            "thread-holes-view-lazy-init" => unopened_topic(postbox),
            name => {
                if let Some(name) = name.strip_prefix("secret-read-") {
                    secret_read(postbox, name)
                } else if let Some(name) = name.strip_prefix("recent-") {
                    recent_checks::run(&mut postbox, name)
                } else {
                    window_checks::run(postbox, op)
                }
            }
        }
    }
}

use std::collections::BTreeMap;
use std::rc::Rc;

use postbox_core::chat_list::ChatInclusion;
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::key::Key;
use postbox_core::message::{flags, StoreMessage};
use postbox_core::postbox::{Error, Postbox, Transaction};
use postbox_core::read_states::{unread_count, ReadPosition, ReadState, ReadSync};
use postbox_core::seed::Seed;
use postbox_core::threads::ThreadInfo;
use postbox_core::unread_counters::{unread_sum, UnreadCount, UnreadTotals};
use postbox_core::unread_views::{UnreadCountsView, UnreadItem, UnreadValue};
use postbox_core::value_box::Options;
use postbox_core::view::{CombinedPart, CombinedView, ViewKey};
use serde_json::{json, Value};

use crate::fixtures::object;
use crate::{bytes, hex, int, list, long, main_options, text, unsupported, Fixtures, Probe, Watch};

const TAG: i32 = 1;
const PREFERENCE: &[u8] = b"unread-preference";

pub struct Unread {
    postbox: Postbox,
    watch: Watch,
    held: Option<UnreadCountsView>,
}

fn peer(value: &Value) -> PeerId {
    PeerId::from_i64(long(value))
}

pub fn flag(value: &Value) -> bool {
    value.as_bool().unwrap_or_else(|| value.as_i64().is_some_and(|value| value != 0))
}

fn items(peer: PeerId, handles_threads: bool) -> Vec<UnreadItem> {
    let preference = Some(Key::from(PREFERENCE));
    vec![UnreadItem::Group(1), UnreadItem::Total { preference }, UnreadItem::Peer { peer, handles_threads }]
}

fn fields(view: &UnreadCountsView, peer: PeerId) -> Vec<Value> {
    let totals = |totals: &UnreadTotals| {
        let [all, unmuted] = [&totals.all, &totals.unmuted].map(|counts| unread_sum(counts, |tag| tag & TAG != 0));
        json!([all.messages, unmuted.chats])
    };
    let (preference, root) = view.total().expect("total entry");
    let UnreadValue::Group(group) = &view.values()[0] else { panic!("missing group") };
    let (count, is_marked) = view.peer(peer).unzip();
    vec![json!(count), json!(is_marked), json!(preference.map(hex)), totals(root), totals(group)]
}

fn sample(view: &CombinedView, peer: PeerId) -> Value {
    let [CombinedPart::UnreadCounts(counts), CombinedPart::UnreadState(state)] = view.parts() else {
        panic!("unread parts")
    };
    let mut sample = fields(counts, peer);
    sample.push(json!(state.states().map(unread_count)));
    Value::Array(sample)
}

pub fn state_fields(namespace: i32, state: &ReadState) -> Value {
    let (count, mark) = (state.count, state.is_marked_unread);
    match state.position {
        ReadPosition::Ids { incoming, outgoing, known } => json!([namespace, incoming, outgoing, known, count, mark]),
        ReadPosition::Indices { incoming, outgoing } => {
            json!([namespace, incoming.id.id, incoming.timestamp, outgoing.id.id, outgoing.timestamp, count, mark])
        }
    }
}

fn state(tx: &Transaction, peer: PeerId) -> Value {
    let states = tx.tables().history.read_states.get(peer).unwrap_or_default();
    let sync = tx.read_sync(peer).map(|sync| match sync {
        ReadSync::Validate => "validate",
        ReadSync::Push { then_validate: true, .. } => "push-sync",
        ReadSync::Push { then_validate: false, .. } => "push",
    });
    json!([states.iter().map(|(namespace, state)| state_fields(*namespace, state)).collect::<Vec<_>>(), sync])
}

fn delta(tx: &Transaction, peer: PeerId) -> Value {
    let states = &tx.tables().history.read_states;
    let previous = states.altered().get(&peer).map(unread_count);
    let current = states.get(peer).as_ref().map_or(0, unread_count);
    json!(previous.map(|previous| current - previous).filter(|delta| *delta != 0))
}

fn message(id: MessageId, row: &Value) -> StoreMessage {
    let mut message = StoreMessage::new(id, int(&row[1]));
    message.data.text = "chat".to_owned();
    message.data.thread = row.get(3).map(long);
    message.data.flags = if flag(&row[2]) { flags::INCOMING } else { 0 };
    message
}

fn step(tx: &mut Transaction, held: &mut Option<UnreadCountsView>, a: &Value) -> Option<Value> {
    let target = peer(&a[1]);
    let id = |id: &Value, namespace| MessageId { peer: target, namespace, id: int(id) };
    let index = |id: MessageId, timestamp: &Value| MessageIndex { id, timestamp: int(timestamp) };
    let ids = |ids: Vec<MessageId>| Some(ids.iter().map(|id| id.id).collect());
    match text(&a[0]) {
        "peer" => {
            let fixture = object(&json!([a[1], "chat", a.get(3), null, false, null, flag(&a[2])]));
            tx.update_peer(target, |_| Some(fixture));
        }
        "include" => {
            tx.set_chat_inclusion(target, ChatInclusion::Included { group: int(&a[2]), pin: None, minimum: None })
        }
        "messages" => {
            let messages = list(&a[2])
                .iter()
                .map(|row| message(MessageId { peer: target, namespace: 0, id: int(&row[0]) }, row))
                .collect();
            tx.add_messages(messages);
        }
        "topic" => {
            let muted_until = flag(&a[4]).then_some(i32::MAX);
            let info = ThreadInfo { unread: int(&a[3]), muted_until, ..ThreadInfo::default() };
            tx.set_thread_info(target, long(&a[2]), Some(info));
        }
        "ids" => {
            let position = ReadPosition::Ids { incoming: int(&a[3]), outgoing: 0, known: int(&a[4]) };
            let state = ReadState { position, count: int(&a[5]), is_marked_unread: flag(&a[6]) };
            tx.reset_read_states(&BTreeMap::from([(target, BTreeMap::from([(int(&a[2]), state)]))]));
        }
        "indices" => {
            let incoming = index(id(&a[2], 0), &a[3]);
            let outgoing = MessageIndex::lowest_in(target, 0);
            let position = ReadPosition::Indices { incoming, outgoing };
            let state = ReadState { position, count: int(&a[4]), is_marked_unread: flag(&a[5]) };
            tx.reset_read_states(&BTreeMap::from([(target, BTreeMap::from([(0, state)]))]));
        }
        "read" => return ids(tx.read_interactively(index(id(&a[3], int(&a[2])), &a[4]))),
        "out" => return ids(tx.read_outgoing_index(index(id(&a[2], 0), &a[3]))),
        "outId" => tx.read_outgoing(id(&a[2], 0)),
        "ack" => tx.set_read_sync(target, None),
        "mark" => tx.mark_unread(target, 0, flag(&a[2]), true),
        "state" => return Some(state(tx, target)),
        "delta" => return Some(delta(tx, target)),
        "preference" => tx.set_preferences_entry(Key::from(PREFERENCE), Some(bytes(&a[2]))),
        "hold" => *held = Some(UnreadCountsView::new(tx.tables(), items(target, true))),
        "refresh" => {
            let view = held.as_mut().expect("held view");
            let is_changed = view.refresh(tx.tables());
            return Some(json!([is_changed, fields(view, target)]));
        }
        "absent" => {
            let items = vec![UnreadItem::Group(0), UnreadItem::Peer { peer: target, handles_threads: true }];
            let view = UnreadCountsView::new(tx.tables(), items);
            let other = view.peer(peer(&a[2]));
            return Some(json!([view.total().is_none(), other.map(|(count, _)| count), other.is_none()]));
        }
        name => unsupported(&format!("unread {name}")),
    }
    None
}

impl Unread {
    fn open(directory: &str) -> Result<Self, Error> {
        let seed = Seed { chat_namespaces: [0].into(), ..Seed::default() };
        let host = Fixtures { counter_tags: TAG, counts_associated_threads: true, ..Fixtures::default() };
        let options = Options { encryption: None, is_temporary: true, ..main_options(true) };
        let postbox = Postbox::open(&format!("{directory}/unread"), options, Rc::new(host), seed)?;
        Ok(Self { postbox, watch: Watch::default(), held: None })
    }

    fn run(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let Some(mode) = op[1].as_str() else {
            let held = &mut self.held;
            return self.postbox.transaction(|tx| op[1..].iter().filter_map(|a| step(tx, held, a)).collect());
        };
        if matches!(mode, "watch" | "stop") {
            if let Some(id) = self.watch.id.take() {
                self.postbox.unwatch(id);
            }
        }
        if mode == "watch" {
            let (peer, handles_threads) = (peer(&op[2]), flag(&op[3]));
            let keys =
                [ViewKey::UnreadCounts(items(peer, handles_threads)), ViewKey::UnreadState((peer, handles_threads))];
            let samples = self.watch.samples.clone();
            let view = |tables: &_| CombinedView::new(tables, &keys);
            self.watch.id = Some(self.postbox.watch(view, move |view| samples.push(sample(view, peer)))?);
        }
        Ok(self.watch.samples.take())
    }
}

impl Probe {
    pub fn unread(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        if self.unread.is_none() {
            self.unread = Some(Unread::open(&self.directory)?);
        }
        self.unread.as_mut().expect("the database is open").run(op)
    }

    pub fn group_summaries(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let (group, is_stored) = match text(&op[1]) {
            "stored" => (4, true),
            "summary" => (5, false),
            name => unsupported(&format!("badgegaps {name}")),
        };
        if let Some(rows) = op[2].as_array() {
            let count = |row: &Value| (int(&row[0]), UnreadCount { messages: int(&row[1]), chats: int(&row[2]) });
            let summary = rows.iter().map(count).collect();
            self.postbox.transaction(|tx| tx.replace_group_summary(group, summary))?;
        }
        let summary = self.postbox.read(|tables| tables.unread.summary(group))?;
        let sum = unread_sum(&summary, |_| true);
        let rows = summary.iter().map(|(namespace, count)| json!([namespace, count.messages, count.chats]));
        let shown = (!is_stored).then(|| rows.collect());
        Ok(shown.into_iter().chain([json!(sum.messages), json!(sum.chats)]).collect())
    }
}

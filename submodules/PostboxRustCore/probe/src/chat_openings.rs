use postbox_core::chat_list::ChatInclusion;
use postbox_core::complete_history::CompleteHistory;
use postbox_core::counters::{CounterKey, REACTION};
use postbox_core::history_entries::Anchor;
use postbox_core::history_input::Namespaces;
use postbox_core::history_pages::Scan;
use postbox_core::history_view::{HistoryRequest, HistoryView};
use postbox_core::holes::{HolePlace, ALL_IDS};
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::interface_states::InterfaceState;
use postbox_core::message::StoredMessage;
use postbox_core::postbox::{Error, Transaction};
use postbox_core::read_states::{unread_count, ReadState};
use postbox_core::view::{CombinedPart, ViewKey};
use serde_json::{json, Value};

use crate::fixtures::{cached_data, text_message};
use crate::objects::{value, DATED_SETTINGS, PEER, TAG};
use crate::{bytes, hex, int, list, long, text, unsupported, Probe};

fn peer(value: &Value) -> PeerId {
    PeerId::from_i64(text(value).parse().expect("peer id"))
}

fn message_id(value: &Value) -> MessageId {
    MessageId { peer: peer(&value[0]), namespace: int(&value[1]), id: int(&value[2]) }
}

fn message_index(id: &Value, timestamp: &Value) -> MessageIndex {
    MessageIndex { id: message_id(id), timestamp: int(timestamp) }
}

fn id_fields(id: MessageId) -> Vec<Value> {
    vec![json!(id.peer.to_i64().to_string()), json!(id.namespace), json!(id.id)]
}

fn settings_part(part: &CombinedPart) -> Value {
    let CombinedPart::NotificationSettings(view) = part else { unreachable!() };
    json!(view.settings().values().next().map(|settings| value(settings)))
}

fn step(tx: &mut Transaction, a: &[Value], reads: &mut Vec<Value>) {
    match text(&a[0]) {
        "peers" => {
            for row in &a[1..] {
                let id = peer(&row[0]);
                let associated = row[1].as_str().map(|_| peer(&row[1]).to_i64());
                let fields = json!([id.to_i64(), row[0], null, associated, associated.is_some(), false]);
                tx.update_peer(id, |_| Some(PEER.object(&fields)));
            }
        }
        "put" => {
            let mut message = text_message(message_id(&a[1]), int(&a[2]), "history fixture");
            message.data.thread = a[3].as_i64();
            message.data.flags = long(&a[4]) as u32;
            message.data.attributes = list(&a[5]).iter().map(|tag| TAG.object(tag)).collect();
            tx.add_messages(vec![message]);
        }
        "delete" => tx.delete_messages(&a[1..].iter().map(message_id).collect::<Vec<_>>(), |_| {}),
        "settings" => tx.set_notification_settings(peer(&a[1]), DATED_SETTINGS.object(&json!([a[2], a[3]]))),
        "pending" => {
            let settings = a[2].as_i64().map(|_| DATED_SETTINGS.object(&json!([a[2], a[3]])));
            tx.set_pending_notification_settings(peer(&a[1]), settings);
        }
        "get-settings" => {
            let settings = tx.tables().peers.notifications.get(peer(&a[1]));
            reads.push(json!([
                settings.effective().map(|object| value(object)),
                settings.pending.as_deref().map(value)
            ]));
        }
        "due-settings" => {
            let due = tx.tables().peers.notifications.due(int(&a[1]));
            reads.push(due.iter().map(|(peer, object)| json!([peer.to_i64().to_string(), value(object)])).collect());
        }
        "interface" => {
            let state = InterfaceState {
                override_timestamp: None,
                scroll_index: None,
                associated_messages: list(&a[3]).iter().map(message_id).collect(),
                data: Some(bytes(&a[4])),
            };
            tx.set_interface_state(peer(&a[1]), a[2].as_i64(), Some(&state));
        }
        "include" => {
            let inclusion = ChatInclusion::Included { group: 0, pin: None, minimum: None };
            tx.set_chat_inclusion(peer(&a[1]), inclusion);
        }
        "related" => {
            let data = cached_data(json!([]), Some(message_id(&a[2])));
            tx.update_cached_peer_data(peer(&a[1]), |_| Some(data));
        }
        "index-read" => {
            let read = message_index(&a[1], &a[2]);
            let state = ReadState::indices(read, read, int(&a[3]), false);
            tx.reset_read_states(&[(read.id.peer, [(read.id.namespace, state)].into())].into());
        }
        "interactive" => {
            tx.read_interactively(message_index(&a[1], &a[2]));
        }
        "unread" => reads.push(json!(tx.tables().history.read_states.get(peer(&a[1])).as_ref().map(unread_count))),
        "scan" => {
            let history = &tx.tables().history;
            let messages = history.list(peer(&a[1]), int(&a[2]), None, None);
            let (mut ids, mut attributes) = (Vec::new(), Vec::new());
            history.scan(&messages, Scan { from_newest: true, batch: 16, limit: long(&a[3]) as usize }, |message| {
                let StoredMessage { index, attributes: tags, .. } = message;
                ids.push(index.id.id);
                attributes.push(json!([index.id.id, tags.iter().map(|tag| value(tag)).collect::<Vec<_>>()]));
                true
            });
            reads.push(json!([ids, attributes]));
        }
        name => unsupported(&format!("postgaps tx {name}")),
    }
}

fn audited_step(tx: &mut Transaction, a: &[Value], reads: &mut Vec<Value>) {
    let chat = PeerId::from_i64(long(&a[1]));
    let id = |id: &Value| MessageId { peer: chat, namespace: 0, id: int(id) };
    let index = || MessageIndex { id: id(&a[2]), timestamp: int(&a[3]) };
    let place = HolePlace::everywhere(chat, 0, None);
    match text(&a[0]) {
        "close" => tx.close_history_range(&place, &ALL_IDS),
        "holes" => tx.add_hole(&place, &(1..=3)),
        "read-holes" => {
            let holes = tx.holes(&place, &(1..=3));
            reads.push(holes.iter().flatten().collect());
        }
        "mark-start" => tx.mark_history_start(id(&a[2]), None),
        "anchor" => {
            tx.set_complete_history(chat, 0, CompleteHistory::Through(int(&a[2])));
            tx.message_sent_in_place(id(&a[2]), false);
            reads.push(json!(tx.complete_history(chat, 0).is_none()));
        }
        "put" => {
            let mut message = text_message(id(&a[2]), int(&a[3]), "operation fixture");
            message.data.thread = a[4].as_i64();
            tx.add_messages(vec![message]);
        }
        "global-fill" => {
            let other = MessageIndex { id: MessageId { peer: chat, namespace: 0, id: 99 }, timestamp: 999 };
            let hole = if a[4] == true { MessageIndex::HIGHEST } else { other };
            let mut message = text_message(id(&a[2]), int(&a[3]), "operation fixture");
            message.data.thread = Some(8);
            tx.replace_global_tag_hole(1, hole, None, vec![message]);
            reads.push(json!(tx.message_exists(id(&a[2]))));
        }
        "counter-reset" => {
            let key = CounterKey { peer: chat, thread: Some(7), kind: REACTION };
            tx.reset_counter(&key, 10, (5, true), &[7, 88]);
            let stats = tx.tables().history.counters.stats(&key).expect("counter");
            reads.push(json!([stats.count, stats.known_members]));
        }
        "peer" => {
            let name = chat.to_i64().to_string();
            tx.update_peer(chat, |_| Some(PEER.object(&json!([chat.to_i64(), name, null, null, false, false]))));
        }
        "include" => {
            tx.set_chat_inclusion(chat, ChatInclusion::Included { group: 0, pin: None, minimum: None });
        }
        "related" => {
            let earlier = MessageId { peer: PeerId::from_i64(long(&a[2])), namespace: 0, id: int(&a[3]) };
            tx.update_cached_peer_data(chat, |_| Some(cached_data(json!([]), Some(earlier))));
        }
        "read" => {
            let (read, count) = (index(), int(&a[4]));
            let state = match a[5] == true {
                true => ReadState::indices(read, read, count, false),
                false => ReadState::ids(read.id.id, read.id.id, read.id.id, count, false),
            };
            tx.reset_read_states(&[(chat, [(0, state)].into())].into());
        }
        "scroll" => {
            let state = InterfaceState { scroll_index: Some(index()), ..InterfaceState::default() };
            tx.set_interface_state(chat, None, Some(&state));
        }
        "story-top" => tx.set_inexact_top_story(chat, int(&a[2]), true),
        "story-stats" => {
            let stats = tx.tables().stories.stats(chat);
            reads.push(json!(stats.map(|stats| json!([stats.total, stats.unseen, stats.has_live_items]))));
        }
        name => unsupported(&format!("opaudit tx {name}")),
    }
}

impl Probe {
    fn open_chat(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let (peer, thread) = (peer(&op[2]), op[3].as_i64());
        self.postbox.read(|tables| {
            let location = tables.chat_location(peer, thread);
            let anchor = tables.interest_anchor(&location, None);
            let request = HistoryRequest {
                namespaces: Namespaces::Only([0].into()),
                newest_indexed: [0].into(),
                wants_holes_filled: false,
                companions: vec![ViewKey::NotificationSettings([peer].into())],
                ..HistoryRequest::new(location, anchor, 10)
            };
            let view = HistoryView::new(tables, request);
            let anchor = match view.snapshot().anchor {
                Anchor::Latest => json!("upper"),
                Anchor::Earliest => json!("lower"),
                Anchor::Index(index) => id_fields(index.id).into_iter().chain([json!(index.timestamp)]).collect(),
            };
            let state = tables.interface_states.get(peer, thread.filter(|_| op[4] != true));
            let (data, associated) = state.map(|state| (state.data, state.associated_messages)).unwrap_or_default();
            let associated = associated.into_iter().filter(|id| tables.message(*id).is_some()).map(id_fields);
            vec![
                anchor,
                view.newest_indexed().map(|message| id_fields(message.id())).collect(),
                json!(data.as_deref().map(hex)),
                associated.collect(),
                view.companions().iter().map(settings_part).collect(),
            ]
        })
    }

    fn run_steps(
        &mut self,
        steps: &[Value],
        step: fn(&mut Transaction, &[Value], &mut Vec<Value>),
    ) -> Result<Vec<Value>, Error> {
        self.postbox.transaction(|tx| {
            let mut reads = Vec::new();
            steps.iter().for_each(|a| step(tx, list(a), &mut reads));
            reads
        })
    }

    pub fn audited_operations(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        match text(&op[1]) {
            "tx" => self.run_steps(&op[2..], audited_step),
            "pending" => self.run_steps(&op[2..], step),
            "history" => {
                let mut opened = self.open_chat(&[json!(""), json!(""), op[2].clone(), json!(null), json!(false)])?;
                opened.truncate(1);
                Ok(opened)
            }
            name => unsupported(&format!("opaudit {name}")),
        }
    }

    pub fn chat_openings(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        match text(&op[1]) {
            "tx" => self.run_steps(&op[2..], step),
            "history" => self.open_chat(op),
            name => unsupported(&format!("postgaps {name}")),
        }
    }
}

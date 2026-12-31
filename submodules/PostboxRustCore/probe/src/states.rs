use postbox_core::entry_table::{ChatStateView, NoticeView};
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::interface_states::{InterfaceState, InterfaceStateView};
use postbox_core::key::Key;
use postbox_core::message::flags;
use postbox_core::postbox::{Error, Transaction, ViewId};
use postbox_core::rendered_message::Message;
use postbox_core::threads::{ThreadListState, ThreadPosition};
use postbox_core::typing_drafts::{DraftPlace, TypedPlacesView, TypingDraft, TypingDraftView};
use serde_json::{json, Value};

use crate::objects::{value, CHAT_STATE, PEER};
use crate::unread::flag;
use crate::{bytes, hex, int, list, long, text, Probe, Samples};

fn peer(value: &Value) -> PeerId {
    PeerId::from_i64(long(value))
}

fn message_id(value: &Value) -> MessageId {
    MessageId { peer: peer(&value[0]), namespace: int(&value[1]), id: int(&value[2]) }
}

fn id_fields(id: MessageId) -> Value {
    json!([id.peer.to_i64(), id.namespace, id.id])
}

fn interface_state(value: &Value) -> InterfaceState {
    let index = |value: &Value| MessageIndex { id: message_id(value), timestamp: int(&value[3]) };
    InterfaceState {
        override_timestamp: value[0].as_i64().map(|_| int(&value[0])),
        scroll_index: value[1].as_array().map(|_| index(&value[1])),
        associated_messages: list(&value[2]).iter().map(message_id).collect(),
        data: value[3].as_str().map(|_| bytes(&value[3])),
    }
}

fn interface_fields(state: Option<&InterfaceState>) -> Value {
    let Some(state) = state else { return Value::Null };
    let scroll = state
        .scroll_index
        .map(|MessageIndex { id, timestamp }| json!([id.peer.to_i64(), id.namespace, id.id, timestamp]));
    let associated: Vec<_> = state.associated_messages.iter().copied().map(id_fields).collect();
    json!([state.override_timestamp, scroll, associated, state.data.as_deref().map(hex)])
}

pub fn notice_key(value: &[Value]) -> Key {
    Key::from([bytes(&value[0]), bytes(&value[1])].concat())
}

fn step(tx: &mut Transaction, a: &[Value], reads: &mut Vec<Value>) {
    match text(&a[0]) {
        "setInterface" => {
            let state = a[3].as_array().map(|_| interface_state(&a[3]));
            tx.set_interface_state(peer(&a[1]), a[2].as_i64(), state.as_ref());
        }
        "interface" => {
            let state = tx.tables().interface_states.get(peer(&a[1]), a[2].as_i64());
            reads.push(interface_fields(state.as_ref()));
        }
        "setChat" => {
            tx.set_chat_state(peer(&a[1]), &CHAT_STATE.object(&json!([a[2], a[3]])));
        }
        "peer" => tx.update_peer(peer(&a[1]), |_| Some(PEER.object(&json!([a[1], a[2]])))),
        "setDraft" => {
            let place = place(&a[1..]);
            let draft = a[3].as_i64().map(|id| TypingDraft {
                id,
                namespace: 0,
                thread: place.1,
                author: peer(&a[4]),
                timestamp: int(&a[5]),
                text: text(&a[6]).to_owned(),
                attributes: Vec::new(),
                is_stopped: flag(&a[7]),
            });
            tx.update_typing_draft(place, |_| draft);
        }
        "draft" => {
            let shown = tx.tables().typing_drafts.get(place(&a[1..]));
            reads.push(shown.map_or(Value::Null, |shown| {
                let draft = shown.draft;
                json!([draft.id, shown.stable_id, draft.author.to_i64(), draft.timestamp, draft.text, draft.is_stopped])
            }));
        }
        "finishDraft" => tx.finish_typing_draft(place(&a[1..]), long(&a[3]), int(&a[4])),
        "draftFinished" => {
            reads.push(json!(tx.tables().typing_drafts.is_finished(place(&a[1..]), long(&a[3]), int(&a[4]))));
        }
        "chat" => reads.push(json!(tx.tables().chat_state(peer(&a[1])).as_deref().map(value))),
        "setNotice" => {
            tx.set_notice(notice_key(&a[1..]), a[3].as_str().map(|_| bytes(&a[3])));
        }
        "notice" => reads.push(json!(tx.tables().notices.get(&notice_key(&a[1..])).as_deref().map(hex))),
        "allNotices" => {
            let notices = tx.tables().notices.stored();
            reads.push(notices.iter().map(|(key, value)| (hex(key), json!(hex(value)))).collect());
        }
        "clearNotices" => tx.clear_notices(),
        "setKeychain" => tx.set_keychain_entry(text(&a[1]), Some(&bytes(&a[2]))),
        "keychain" => reads.push(json!(tx.tables().keychain_entry(text(&a[1])).as_deref().map(hex))),
        "setThreadPins" => {
            tx.set_pinned_threads(peer(&a[1]), &list(&a[2]).iter().map(long).collect::<Vec<_>>());
        }
        "threadPins" => reads.push(json!(tx.tables().threads.pinned(peer(&a[1])))),
        "setThreadState" => {
            let boundary = a[3].as_array().map(|boundary| ThreadPosition {
                timestamp: int(&boundary[0]),
                thread: long(&boundary[1]),
                message: int(&boundary[2]),
            });
            let state = a[2].as_str().map(|_| ThreadListState { data: bytes(&a[2]), valid_boundary: boundary });
            tx.set_thread_list_state(peer(&a[1]), state.as_ref());
        }
        "threadState" => {
            let state = tx.tables().threads.list_state(peer(&a[1]));
            reads.push(state.map_or(Value::Null, |state| {
                let boundary = state.valid_boundary;
                let boundary = boundary.map(|boundary| json!([boundary.timestamp, boundary.thread, boundary.message]));
                json!([hex(&state.data), boundary])
            }));
        }
        name => crate::unsupported(&format!("states {name}")),
    }
}

fn place(fields: &[Value]) -> DraftPlace {
    (peer(&fields[0]), fields[1].as_i64())
}

fn draft_fields(message: Option<&Message>) -> Value {
    let Some(Message { stored, .. }) = message else { return Value::Null };
    json!([
        id_fields(stored.index.id),
        stored.stable_id,
        stored.stable_version,
        stored.thread,
        stored.author.map(PeerId::to_i64),
        stored.index.timestamp,
        stored.text,
        flags::is_incoming(stored.flags)
    ])
}

fn transact(tx: &mut Transaction, actions: &[Value]) -> Vec<Value> {
    let mut reads = Vec::new();
    actions.iter().for_each(|a| step(tx, list(a), &mut reads));
    reads
}

impl Probe {
    fn sample_state(&mut self, selector: &[Value]) -> Result<(ViewId, Samples), Error> {
        match text(&selector[0]) {
            "interface" => self.sample(
                |tables| InterfaceStateView::new(tables, peer(&selector[1])),
                |view| interface_fields(view.state()),
            ),
            "chat" => self
                .sample(|tables| ChatStateView::new(tables, peer(&selector[1])), |view| json!(view.state().map(value))),
            "notice" => self.sample(
                |tables| NoticeView::new(tables, notice_key(&selector[1..])),
                |view| json!(view.value().map(hex)),
            ),
            "draft" => self.sample(
                |tables| TypingDraftView::new(tables, place(&selector[1..])),
                |view| draft_fields(view.message()),
            ),
            "allDrafts" => self.sample(TypedPlacesView::new, |view| {
                view.places().iter().map(|(peer, thread)| json!([peer.to_i64(), thread])).collect()
            }),
            name => crate::unsupported(&format!("states {name}")),
        }
    }

    pub fn states(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        match text(&op[1]) {
            "tx" => self.postbox.transaction(|tx| transact(tx, &op[2..])),
            "getKeychain" => {
                Ok(vec![json!(self.postbox.read(|tables| tables.keychain_entry(text(&op[2])))?.as_deref().map(hex))])
            }
            name @ ("setKeychain" | "removeKeychain") => {
                let value = (name == "setKeychain").then(|| bytes(&op[3]));
                self.postbox.transaction(|tx| tx.set_keychain_entry(text(&op[2]), value.as_deref()))?;
                Ok(Vec::new())
            }
            "watch" => {
                let (id, samples) = self.sample_state(list(&op[2]))?;
                let mut output = vec![Value::from(samples.take())];
                for actions in &op[3..] {
                    let reads = self.postbox.transaction(|tx| transact(tx, list(actions)))?;
                    output.push(json!([reads, samples.take()]));
                }
                self.postbox.unwatch(id);
                Ok(output)
            }
            name => crate::unsupported(&format!("states {name}")),
        }
    }
}

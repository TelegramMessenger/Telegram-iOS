use std::collections::BTreeMap;
use std::time::Instant;

use postbox_core::history_input::{HistoryLocation, Namespaces};
use postbox_core::history_view::{HistoryAnchor, HistoryRequest, HistoryView, SnapshotEntry};
use postbox_core::holes::HoleSpace;
use postbox_core::ids::PeerId;
use postbox_core::message::flags;
use postbox_core::postbox::{Error, Transaction};
use postbox_core::rendered_message::Message;
use postbox_core::typing_drafts::{DraftPlace, TypedPlacesView, TypingDraft, TypingDraftView};
use serde_json::{json, Value};

use crate::objects::{value, PEER, TAG};
use crate::unread::flag;
use crate::{int, list, text, unsupported, Probe, Sampled, Watch};

fn number(value: &Value) -> i64 {
    text(value).parse().expect("number text")
}

fn peer(value: &Value) -> PeerId {
    PeerId::from_i64(number(value))
}

fn thread(value: &Value) -> Option<i64> {
    value.as_str().map(|_| number(value))
}

fn place(value: &Value) -> DraftPlace {
    (peer(&value[0]), thread(&value[1]))
}

fn place_fields((peer, thread): DraftPlace) -> Value {
    json!([peer.to_i64().to_string(), thread.map(|thread| thread.to_string())])
}

fn attributes(tags: &Value) -> Vec<Vec<u8>> {
    list(tags).iter().map(|tag| TAG.object(tag)).collect()
}

fn attribute_fields(attributes: &[Vec<u8>]) -> Vec<Value> {
    attributes.iter().map(|attribute| value(attribute)).collect()
}

fn draft(value: &Value) -> TypingDraft {
    TypingDraft {
        id: number(&value[0]),
        namespace: int(&value[1]),
        thread: thread(&value[2]),
        author: peer(&value[3]),
        timestamp: int(&value[4]),
        text: text(&value[5]).to_owned(),
        attributes: attributes(&value[6]),
        is_stopped: flag(&value[7]),
    }
}

fn draft_fields(draft: &TypingDraft) -> Value {
    json!([
        draft.id.to_string(),
        draft.namespace,
        draft.thread.map(|thread| thread.to_string()),
        draft.author.to_i64().to_string(),
        draft.timestamp,
        draft.text,
        attribute_fields(&draft.attributes),
        draft.is_stopped
    ])
}

fn message_fields(message: &Message) -> Value {
    let (stored, id) = (&message.stored, message.id());
    let author = stored.author.filter(|_| message.author.is_some());
    json!([
        id.peer.to_i64().to_string(),
        id.namespace,
        id.id,
        stored.stable_id,
        stored.stable_version,
        stored.thread.map(|thread| thread.to_string()),
        author.map(|author| author.to_i64().to_string()),
        stored.index.timestamp,
        stored.text,
        attribute_fields(&stored.attributes),
        stored.flags & flags::INCOMING != 0
    ])
}

fn history_fields(view: &HistoryView) -> Value {
    let snapshot = view.snapshot();
    let row = |entry: &SnapshotEntry| json!([message_fields(&entry.entry.message), entry.is_read]);
    json!([snapshot.has_hole_above, snapshot.entries.iter().map(row).collect::<Vec<_>>()])
}

fn history_request(selector: &Value) -> HistoryRequest {
    let (peer, thread) = place(&selector[1]);
    HistoryRequest {
        space: HoleSpace::tag(selector[3].as_u64().map(|tag| tag as u32)),
        namespaces: Namespaces::Only(list(&selector[2]).iter().map(int).collect()),
        wants_holes_filled: false,
        ..HistoryRequest::new(HistoryLocation::Chat { peer, thread }, HistoryAnchor::Latest, 10)
    }
}

fn places(view: &TypedPlacesView) -> Value {
    view.places().iter().map(|place| place_fields(*place)).collect()
}

fn merge(tx: &mut Transaction, actions: &[Value]) -> Value {
    let actions: BTreeMap<_, _> = actions.iter().map(|action| (place(&action[0]), action)).collect();
    let mut rows = Vec::new();
    for (place, action) in actions {
        tx.update_typing_draft(place, |current| {
            rows.push(json!([place_fields(place), current.map(draft_fields)]));
            match text(&action[1]) {
                "replace" => Some(draft(&action[2])),
                "echo" => current.cloned(),
                "extend" => {
                    let mut draft = current?.clone();
                    draft.text += text(&action[2]);
                    draft.attributes.extend(attributes(&action[3]));
                    Some(draft)
                }
                "remove" => None,
                name => unsupported(&format!("drafts {name}")),
            }
        });
    }
    json!(rows)
}

fn perform(tx: &mut Transaction, a: &Value) -> Option<Value> {
    match text(&a[0]) {
        "peers" => {
            for id in &list(a)[1..] {
                tx.update_peer(peer(id), |_| Some(PEER.object(&json!([number(id), id]))));
            }
            None
        }
        "merge" => Some(merge(tx, &list(a)[1..])),
        "get" => Some(tx.tables().typing_drafts.get(place(&a[1])).map_or(Value::Null, |shown| {
            let draft = &shown.draft;
            json!([
                draft.id.to_string(),
                shown.stable_id,
                draft.author.to_i64().to_string(),
                draft.timestamp,
                draft.text,
                attribute_fields(&draft.attributes),
                draft.is_stopped
            ])
        })),
        "history" => Some(history_fields(&HistoryView::new(tx.tables(), history_request(a)))),
        name => unsupported(&format!("drafts {name}")),
    }
}

impl Probe {
    fn sample_drafts(&mut self, selector: &Value) -> Result<Sampled, Error> {
        match text(&selector[0]) {
            "active" => self.sample(TypedPlacesView::new, places),
            "typing" => {
                let message = |view: &TypingDraftView| view.message().map_or(Value::Null, message_fields);
                self.sample(|tables| TypingDraftView::new(tables, place(&selector[1])), message)
            }
            "history" => self.sample(|tables| HistoryView::new(tables, history_request(selector)), history_fields),
            name => unsupported(&format!("drafts {name}")),
        }
    }

    pub fn drafts(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        match text(&op[1]) {
            "tx" => self.postbox.transaction(|tx| op[2..].iter().filter_map(|a| perform(tx, a)).collect()),
            "watch" => {
                let watch = Watch::from(self.sample_drafts(&op[3])?);
                let samples = watch.samples.take();
                if let Some(mut previous) = self.drafts.insert(text(&op[2]).to_owned(), watch) {
                    previous.stop(&mut self.postbox);
                }
                Ok(samples)
            }
            "snapshot" => {
                let (id, samples) = self.sample_drafts(&op[2])?;
                self.postbox.unwatch(id);
                Ok(samples.take())
            }
            "drain" => Ok(op[2..].iter().map(|label| json!(self.drafts[text(label)].samples.take())).collect()),
            "unwatch" => {
                for label in &op[2..] {
                    if let Some(mut watch) = self.drafts.remove(text(label)) {
                        watch.stop(&mut self.postbox);
                    }
                }
                Ok(Vec::new())
            }
            "await-expiry" => {
                let (id, samples) = self.sample(TypedPlacesView::new, places)?;
                let expiration = self.postbox.read(|tables| tables.typing_drafts.next_expiration())?;
                let expiration = expiration.expect("an active draft");
                std::thread::sleep(expiration.saturating_duration_since(Instant::now()));
                self.postbox.transaction(|tx| tx.expire_typing_drafts())?;
                self.postbox.unwatch(id);
                Ok(samples.take())
            }
            name => unsupported(&format!("drafts {name}")),
        }
    }
}

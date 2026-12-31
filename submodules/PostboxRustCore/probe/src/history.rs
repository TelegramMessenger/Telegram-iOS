use postbox_core::history_entries::Anchor;
use postbox_core::history_input::{HistoryLocation, Namespaces};
use postbox_core::history_view::{HistoryAnchor, HistoryRequest, HistorySnapshot, HistoryUpdate, HistoryView};
use postbox_core::holes::HolePlace;
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::message::StoreMessage;
use postbox_core::postbox::{Error, Tables, Transaction};
use postbox_core::view::View;
use serde_json::{json, Value};

use crate::unread::flag;
use crate::{int, list, long, text, unsupported, Probe};

pub fn update_name(view: &HistoryView) -> &'static str {
    match view.last_update() {
        HistoryUpdate::Initial => "Initial",
        HistoryUpdate::Generic => "Generic",
        HistoryUpdate::HoleFilled => "FillHole",
        HistoryUpdate::LocationChanged => "UpdateVisible",
    }
}

pub fn anchor_value(anchor: Anchor, index: impl Fn(MessageIndex) -> Value) -> Value {
    match anchor {
        Anchor::Earliest => json!("lower"),
        Anchor::Latest => json!("upper"),
        Anchor::Index(anchor) => index(anchor),
    }
}

pub fn ids(snapshot: &HistorySnapshot) -> Vec<i32> {
    snapshot.entries.iter().map(|entry| entry.index().id.id).collect()
}

pub fn change_holes(tx: &mut Transaction, peer: PeerId, a: &Value) {
    let place = HolePlace::everywhere(peer, 0, None);
    let range = || int(&a[1])..=int(&a[2]);
    match text(&a[0]) {
        "hole" => tx.add_hole(&place, &range()),
        "close" => tx.close_history_range(&place, &range()),
        name => unsupported(&format!("history {name}")),
    }
}

fn snapshot_value(snapshot: &HistorySnapshot, has_namespaces: bool) -> Value {
    let index = |index: MessageIndex| {
        let (id, timestamp) = (index.id, index.timestamp);
        if has_namespaces {
            json!([id.namespace, id.id, timestamp])
        } else {
            json!([id.id, timestamp])
        }
    };
    json!([
        anchor_value(snapshot.anchor, index),
        snapshot.entries.iter().map(|entry| index(entry.index())).collect::<Vec<_>>(),
        snapshot.earlier.map(index),
        snapshot.later.map(index),
        snapshot.has_hole_below,
        snapshot.has_hole_above,
        snapshot.is_loading,
        snapshot.is_loading_earlier,
        snapshot.is_anchor_only
    ])
}

fn change(tx: &mut Transaction, peer: PeerId, a: &Value) {
    match text(&a[0]) {
        "insert" => {
            let messages = list(&a[1]).iter().map(|fields| {
                let id = MessageId { peer, namespace: fields.get(2).map_or(0, int), id: int(&fields[0]) };
                let mut message = StoreMessage::new(id, int(&fields[1]));
                message.data.text = id.id.to_string();
                message
            });
            tx.add_messages(messages.collect());
        }
        "delete" => {
            let ids: Vec<_> = list(&a[1]).iter().map(|id| MessageId { peer, namespace: 0, id: int(id) }).collect();
            tx.delete_messages(&ids, |_| {});
        }
        _ => change_holes(tx, peer, a),
    }
}

impl Probe {
    pub fn observe<V: View>(
        &mut self,
        view: impl FnOnce(&Tables) -> V,
        snapshot: impl Fn(&V) -> Value + 'static,
        batches: &[Value],
        change: impl Fn(&mut Transaction, &Value),
    ) -> Result<Vec<Value>, Error> {
        let (id, samples) = self.sample(view, snapshot)?;
        let mut result = vec![json!(samples.take())];
        for batch in batches {
            self.postbox.transaction(|tx| list(batch).iter().for_each(|action| change(tx, action)))?;
            result.push(json!(samples.take()));
        }
        self.postbox.unwatch(id);
        Ok(result)
    }

    pub fn history(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let peer = PeerId { namespace: int(&op[1]), id: 7001 };
        let id = |value: &Value| MessageId { peer, namespace: 0, id: int(value) };
        let mode = text(&op[2]);
        if !matches!(mode, "view" | "watch") {
            self.postbox.transaction(|tx| change(tx, peer, &json!(op[2..])))?;
            return Ok(Vec::new());
        }
        let anchor = match &op[3] {
            Value::Array(pair) => HistoryAnchor::Index(MessageIndex { id: id(&pair[0]), timestamp: int(&pair[1]) }),
            Value::Number(_) => HistoryAnchor::Message(id(&op[3])),
            name if mode == "view" && text(name) == "lower" => HistoryAnchor::Earliest,
            _ => HistoryAnchor::Latest,
        };
        let count = long(&op[4]) as usize;
        if mode == "view" {
            let ignored = list(&op[7]);
            let spaces = op.get(8).map_or([0].into(), |spaces| list(spaces).iter().map(int).collect());
            let request = HistoryRequest {
                clips_holes: flag(&op[5]),
                ignored_ids: list(&op[6]).iter().map(id).collect(),
                ignored_timestamps: (!ignored.is_empty()).then(|| int(&ignored[0])..=int(&ignored[1])),
                namespaces: Namespaces::Only(spaces),
                ..HistoryRequest::new(HistoryLocation::Chat { peer, thread: None }, anchor, count)
            };
            let snapshot = self.postbox.read(|tables| HistoryView::new(tables, request).snapshot())?;
            return Ok(list(&snapshot_value(&snapshot, op.len() > 8)).to_vec());
        }
        let view = |tables: &Tables| {
            let request = HistoryRequest {
                shows_anchor_while_loading: true,
                namespaces: Namespaces::Only([0].into()),
                ..HistoryRequest::new(tables.chat_location(peer, None), anchor, count)
            };
            HistoryView::new(tables, request)
        };
        let batches: Vec<_> = op[5..].iter().map(|change| json!([change])).collect();
        let snapshot = |view: &HistoryView| json!([update_name(view), snapshot_value(&view.snapshot(), false)]);
        self.observe(view, snapshot, &batches, |tx, a| change(tx, peer, a))
    }
}

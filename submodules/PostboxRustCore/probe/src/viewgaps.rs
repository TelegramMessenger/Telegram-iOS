use std::collections::BTreeMap;

use postbox_core::chat_list::ChatInclusion;
use postbox_core::chat_list_view::{ChatListItem, ChatListRequest, ChatListView};
use postbox_core::ids::{MessageId, PeerId};
use postbox_core::peer_views::PeerView;
use postbox_core::postbox::{Error, Postbox, Transaction, ViewId};
use postbox_core::preferences::PreferencesSelection;
use postbox_core::read_states::{unread_count, ReadSync, ReadSyncView};
use postbox_core::view::{CombinedPart, CombinedView, View, ViewKey};
use serde_json::{json, Value};

use crate::external::{preference_values, selection};
use crate::fixtures::{object, text_message, title};
use crate::{bytes, int, key, list, long, text, unsupported, Probe, Samples};

#[derive(Default)]
pub struct ViewGaps {
    writer: Option<Postbox>,
    watches: BTreeMap<String, ViewId>,
    samples: BTreeMap<String, Samples>,
    held: BTreeMap<String, CombinedView>,
}

fn peer(value: &Value) -> PeerId {
    PeerId::from_i64(long(value))
}

fn view_key(spec: &Value) -> ViewKey {
    match text(&spec[0]) {
        "prefix" => ViewKey::Preferences(PreferencesSelection::Prefix(key(&spec[1]))),
        "exact" => ViewKey::Preferences(selection(&spec[1])),
        name => unsupported(&format!("viewgaps {name}")),
    }
}

fn parts(view: &CombinedView) -> Value {
    let part = |part: &CombinedPart| match part {
        CombinedPart::Preferences(view) => preference_values(view),
        _ => unreachable!("only requested parts"),
    };
    view.parts().iter().map(part).collect()
}

fn sync(view: &ReadSyncView) -> Value {
    let row = |(peer, operation): (&PeerId, &ReadSync)| match operation {
        ReadSync::Validate => json!([peer.to_i64(), "validate"]),
        ReadSync::Push { states, then_validate } => {
            json!([peer.to_i64(), "push", states.as_ref().map(unread_count), then_validate])
        }
    };
    view.operations().iter().map(row).collect()
}

fn chats(view: &ChatListView) -> Value {
    let row = |item: ChatListItem| match item {
        ChatListItem::Chat(row) => {
            Some(json!([row.id().to_i64(), row.messages.first().map(|message| &message.stored.text)]))
        }
        ChatListItem::Hole(_) => None,
    };
    let rows: Vec<_> = view.items().into_iter().filter_map(row).collect();
    json!(["generic", rows])
}

fn write(tx: &mut Transaction, a: &Value) {
    let subject = || peer(&a[1]);
    match text(&a[0]) {
        "pref" => tx.set_preferences_entry(key(&a[1]), a[2].as_str().map(|_| bytes(&a[2]))),
        "peer" => {
            tx.update_peer(subject(), |_| Some(object(&json!([a[1], a[2], null, null, false]))));
        }
        "include" => tx.set_chat_inclusion(subject(), ChatInclusion::Included { group: 0, pin: None, minimum: None }),
        "message" => {
            let message =
                text_message(MessageId { peer: subject(), namespace: 0, id: int(&a[2]) }, int(&a[3]), text(&a[4]));
            tx.add_messages(vec![message]);
        }
        "validate" => tx.set_read_sync(subject(), Some(ReadSync::Validate)),
        "push" => {
            let states = tx.tables().history.read_states.get(subject());
            tx.set_read_sync(subject(), Some(ReadSync::Push { states, then_validate: a[2] == true }));
        }
        "synced" => tx.set_read_sync(subject(), None),
        name => unsupported(&format!("viewgaps {name}")),
    }
}

fn watch(postbox: &mut Postbox, spec: &Value, samples: Samples) -> Result<ViewId, Error> {
    match text(&spec[0]) {
        "combined" => {
            let keys: Vec<_> = list(&spec[1]).iter().map(view_key).collect();
            postbox.watch(|tables| CombinedView::new(tables, &keys), move |view| samples.push(parts(view)))
        }
        "chat" => postbox.watch(
            |tables| ChatListView::new(tables, ChatListRequest::top(0, 15)),
            move |view| samples.push(chats(view)),
        ),
        "peer" => {
            let peer = peer(&spec[1]);
            postbox.watch(
                |tables| PeerView::new(tables, peer),
                move |view| samples.push(json!(title(view.peers.get(&peer)))),
            )
        }
        "sync" => postbox.watch(
            |tables| ReadSyncView::new(&tables.history.read_sync, &tables.history.read_states),
            move |view| samples.push(sync(view)),
        ),
        name => unsupported(&format!("viewgaps {name}")),
    }
}

impl Probe {
    pub fn viewgaps(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let gaps = &mut self.view_gaps;
        let label = || text(&op[2]).to_owned();
        let mut reads = json!([]);
        match text(&op[1]) {
            "writer" => self.view_gaps.writer = Some(self.open_client("")?),
            name @ ("watch" | "stop") => {
                if let Some(id) = gaps.watches.remove(&label()) {
                    self.postbox.unwatch(id);
                }
                if name == "watch" {
                    let samples = gaps.samples.entry(label()).or_default().clone();
                    gaps.watches.insert(label(), watch(&mut self.postbox, &op[3], samples)?);
                }
            }
            "tx" => {
                let writer = gaps.writer.as_mut().filter(|_| op[2] == "writer");
                writer.unwrap_or(&mut self.postbox).transaction(|tx| op[3..].iter().for_each(|a| write(tx, a)))?;
            }
            "hold" => {
                let keys: Vec<_> = list(&op[3]).iter().map(view_key).collect();
                let view = self.postbox.read(|tables| CombinedView::new(tables, &keys))?;
                reads = parts(&view);
                gaps.held.insert(label(), view);
            }
            "refresh" => {
                let view = gaps.held.get_mut(text(&op[2])).expect("held view");
                let is_updated = self.postbox.read(|tables| view.refresh(tables))?;
                reads = json!([is_updated, parts(view)]);
            }
            name => unsupported(&format!("viewgaps {name}")),
        }
        self.postbox.read(|_| {})?;
        let events = self.view_gaps.samples.iter().map(|(label, samples)| (label.clone(), Value::from(samples.take())));
        Ok(vec![reads, Value::Object(events.filter(|(_, samples)| *samples != json!([])).collect())])
    }
}

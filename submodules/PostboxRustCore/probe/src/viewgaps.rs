use std::collections::BTreeMap;

use postbox_core::chat_list::ChatInclusion;
use postbox_core::chat_list_view::{ChatListItem, ChatListRequest, ChatListView};
use postbox_core::history_entries::HoleDirection;
use postbox_core::history_input::{HistoryLocation, Namespaces};
use postbox_core::history_view::{HistoryAnchor, HistoryRequest, HistoryUpdate, HistoryView, SnapshotEntry};
use postbox_core::holes::{HolePlace, HoleSpace};
use postbox_core::ids::{MessageId, PeerId};
use postbox_core::peer_views::PeerView;
use postbox_core::postbox::{Error, Postbox, Transaction, ViewId};
use postbox_core::preferences::PreferencesSelection;
use postbox_core::read_states::{unread_count, ReadSync, ReadSyncView};
use postbox_core::view::{CombinedPart, CombinedView, ViewKey};
use postbox_core::wanted_holes::WantedHistory;
use serde_json::{json, Value};

use crate::external::{preference_values, selection};
use crate::fixtures::{cached_data, text_message, title};
use crate::objects::PEER;
use crate::watchers::{sorted, space_fields};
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

fn space(value: &Value) -> HoleSpace {
    match value {
        Value::Null => HoleSpace::Everywhere,
        Value::String(_) => HoleSpace::Custom(bytes(value), None),
        _ => HoleSpace::Tag(long(value) as u32),
    }
}

fn request(location: HistoryLocation, space: HoleSpace) -> HistoryRequest {
    HistoryRequest {
        space,
        clips_holes: false,
        namespaces: Namespaces::Only([0].into()),
        ..HistoryRequest::new(location, HistoryAnchor::Latest, 15)
    }
}

fn view_key(spec: &Value) -> ViewKey {
    match text(&spec[0]) {
        "prefix" => ViewKey::Preferences(PreferencesSelection::Prefix(key(&spec[1]))),
        "exact" => ViewKey::Preferences(selection(&spec[1])),
        "history" => {
            let location = HistoryLocation::Chat { peer: peer(&spec[1]), thread: spec[2].as_i64() };
            ViewKey::History(Box::new(request(location, space(&spec[3]))))
        }
        name => unsupported(&format!("viewgaps {name}")),
    }
}

fn update_name(view: &HistoryView) -> &'static str {
    match view.last_update() {
        HistoryUpdate::Initial => "initial",
        HistoryUpdate::Generic => "generic",
        HistoryUpdate::HoleFilled => "fill",
        HistoryUpdate::LocationChanged => "visible",
    }
}

fn messages(view: &HistoryView) -> Value {
    let row = |entry: &SnapshotEntry| {
        let id = entry.index().id;
        json!([id.peer.to_i64(), id.id, entry.entry.message.stored.text])
    };
    view.snapshot().entries.iter().map(row).collect()
}

fn hole(WantedHistory { hole, space }: &WantedHistory) -> Value {
    let range = match hole.direction {
        HoleDirection::Range { start, end } => json!([start, end]),
        HoleDirection::Around(id) => json!([id]),
    };
    json!([hole.peer.to_i64(), hole.thread, range, space_fields(space)])
}

fn parts(view: &CombinedView) -> Value {
    let part = |part: &CombinedPart| match part {
        CombinedPart::Preferences(view) => preference_values(view),
        CombinedPart::History(view) => messages(view),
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
            tx.update_peer(subject(), |_| Some(PEER.object(&json!([a[1], a[2]]))));
        }
        "include" => tx.set_chat_inclusion(subject(), ChatInclusion::Included { group: 0, pin: None, minimum: None }),
        "message" => {
            let message =
                text_message(MessageId { peer: subject(), namespace: 0, id: int(&a[2]) }, int(&a[3]), text(&a[4]));
            tx.add_messages(vec![message]);
        }
        "migrate" => {
            let earlier = |peer| MessageId { peer: PeerId::from_i64(peer), namespace: 0, id: 1 };
            tx.update_cached_peer_data(subject(), |_| Some(cached_data(json!([]), a[2].as_i64().map(earlier))));
        }
        name @ ("hole" | "close") => {
            let place = HolePlace::new(subject(), 0, a[2].as_i64(), space(&a[3]));
            let range = int(&a[4])..=int(&a[5]);
            if name == "hole" {
                tx.add_hole(&place, &range);
            } else {
                tx.close_history_range(&place, &range);
            }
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
        "holes" => Ok(postbox.watch_wanted_holes(
            |holes| sorted(holes.history.iter().map(hole).collect()),
            move |rows| samples.push(rows.clone()),
        )),
        "history" => {
            let peer = peer(&spec[1]);
            postbox.watch(
                |tables| HistoryView::new(tables, request(tables.chat_location(peer, None), HoleSpace::Everywhere)),
                move |view| samples.push(json!([update_name(view), messages(view)])),
            )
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
                let is_updated = self.postbox.read(|tables| view.reset_histories(tables))?;
                reads = json!([is_updated, parts(view)]);
            }
            name => unsupported(&format!("viewgaps {name}")),
        }
        self.postbox.read(|_| {})?;
        let events = self.view_gaps.samples.iter().map(|(label, samples)| (label.clone(), Value::from(samples.take())));
        Ok(vec![reads, Value::Object(events.filter(|(_, samples)| *samples != json!([])).collect())])
    }
}

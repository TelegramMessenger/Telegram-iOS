use postbox_core::holes::{HolePlace, HoleSpace, ALL_IDS};
use postbox_core::host::PeerName;
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::message::StoreMessage;
use postbox_core::postbox::{Error, Transaction};
use postbox_core::read_states::{unread_count, UnreadStateView};
use postbox_core::thread_views::{ThreadHolesView, ThreadInfoView, ThreadListKind, ThreadListView, ThreadRow};
use postbox_core::threads::{ThreadInfo, ThreadItem, ThreadListState, ThreadPosition};
use serde_json::{json, Value};

use crate::convert::ranges;
use crate::fixtures::{object, value};
use crate::unread::flag;
use crate::{bytes, hex, int, list, long, text, unsupported, Probe};

const OWNER: i64 = 9500;

fn store_peer(tx: &mut Transaction, id: PeerId, title: &str, is_forum: bool) {
    let peer = object(&json!([id.to_i64(), title, null, null, false, null, is_forum]));
    tx.update_peer(id, |_| Some(peer));
}

fn topic_rows(view: &ThreadListView) -> Value {
    let row = |row: &ThreadRow| {
        let message = row.top_message.as_ref().map(|message| &message.stored.text);
        json!([row.thread, row.index.id.id, row.pin, message, hex(&row.info.data)])
    };
    json!([view.is_loading(), view.rows().iter().map(row).collect::<Vec<_>>()])
}

fn saved_rows(view: &ThreadListView) -> Value {
    let row = |row: &ThreadRow| {
        let message = row.top_message.as_ref().map(|message| &message.stored.text);
        let title = row.peer.as_ref().map(|peer| value(peer)[1].clone());
        json!([row.thread, row.index.id.id, row.pin, message, row.info.unread, row.info.is_marked_unread, title])
    };
    json!([view.is_loading(), view.rows().iter().map(row).collect::<Vec<_>>()])
}

fn step(tx: &mut Transaction, peer: PeerId, a: &Value, reads: &mut Vec<Value>) {
    let id = |id: i32| MessageId { peer, namespace: 0, id };
    let index = |number: i32| MessageIndex { id: id(number), timestamp: 1000 + number };
    let thread = a[1].as_i64().unwrap_or(0);
    let place = HolePlace::everywhere(peer, 0, Some(thread));
    let numbers = |value: &Value| list(value).iter().map(long).collect::<Vec<_>>();
    match text(&a[0]) {
        "peers" => {
            store_peer(tx, peer, "owner", flag(&a[1]));
            for source in numbers(&a[2]) {
                store_peer(tx, PeerId::from_i64(source), &format!("source-{source}"), false);
            }
        }
        name @ ("put" | "edit") => {
            let index = index(int(&a[2]));
            let mut message = StoreMessage::new(index.id, index.timestamp);
            message.data.thread = Some(thread);
            message.data.author = Some(peer);
            message.data.text = text(&a[3]).to_owned();
            if name == "put" {
                tx.add_messages(vec![message]);
            } else {
                tx.update_message(index.id, |_| Some(message));
            }
        }
        "delete" => tx.delete_messages(&list(&a[1]).iter().map(|value| id(int(value))).collect::<Vec<_>>(), |_| {}),
        "topic" => {
            let info = a[2].as_i64().map(|_| ThreadInfo {
                data: bytes(&a[4]),
                unread: int(&a[2]),
                is_marked_unread: flag(&a[3]),
                ..ThreadInfo::default()
            });
            tx.set_thread_info(peer, thread, info);
        }
        "pin" => tx.set_pinned_threads(peer, &numbers(&a[1])),
        "boundary" => {
            let boundary = a[2].as_i64().map(|_| ThreadPosition { timestamp: 0, thread, message: int(&a[2]) });
            let state = boundary.map(|_| ThreadListState { data: Vec::new(), valid_boundary: boundary });
            tx.set_thread_list_state(peer, state.as_ref());
        }
        "index" => {
            let threads = &tx.tables().threads;
            let items = threads.items(peer, long(&a[1]) as usize);
            let row = |item: &ThreadItem| {
                json!([
                    item.thread,
                    item.index.id.id,
                    item.info.unread,
                    item.info.is_marked_unread,
                    hex(&item.info.data)
                ])
            };
            reads.push(items.iter().map(row).collect());
            reads.push(json!(threads.pinned(peer)));
            let boundary = threads.list_state(peer).and_then(|state| state.valid_boundary);
            reads.push(json!(boundary.map(|boundary| boundary.message)));
        }
        "range" => {
            let history = &tx.tables().history;
            let (low, high) = (int(&a[2]), int(&a[3]));
            let list = history.list(peer, 0, Some(thread), None);
            let found = history.list_in_id_range(&list, &(low..=high), flag(&a[5]), long(&a[4]) as usize);
            reads.push(found.iter().map(|index| index.id.id).collect());
            reads.push(json!(list.latest().map(|index| index.id.id)));
            reads.push(json!(tx.thread_message_count((peer, 0), thread, low, index(high))));
        }
        "open" => tx.add_hole(&place, &(int(&a[2])..=int(&a[3]))),
        "close" => tx.close_history_range(&place, &(int(&a[2])..=int(&a[3]))),
        "holes" => {
            let holes = &tx.tables().history.holes;
            reads.push(ranges(&holes.closest(&place, &ALL_IDS)));
            let hole = holes.containing(peer, 0, Some(thread), int(&a[2])).remove(&HoleSpace::Everywhere);
            reads.push(json!(hole.map(|hole| [*hole.start(), *hole.end()])));
            reads.push(json!(tx.thread_start_above_holes(&place)));
        }
        name => unsupported(&format!("threads {name}")),
    }
}

impl Probe {
    pub fn threads(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let peer = PeerId { namespace: int(&op[1]), id: OWNER };
        let transact = |tx: &mut Transaction, actions: &[Value]| {
            let mut reads = Vec::new();
            actions.iter().for_each(|a| step(tx, peer, a, &mut reads));
            reads
        };
        let mode = text(&op[2]);
        let list_view = |kind| move |tables: &_| ThreadListView::new(tables, peer, kind);
        let (id, samples) = match mode {
            "tx" => return self.postbox.transaction(|tx| transact(tx, &op[3..])),
            "forum" => self.sample(list_view(ThreadListKind::Topics { counter_kinds: 0 }), topic_rows)?,
            "saved" => self.sample(list_view(ThreadListKind::SavedChats), saved_rows)?,
            "unread" => self.sample(
                |tables| UnreadStateView::new(tables, peer, true),
                |view| json!(view.states().map(unread_count)),
            )?,
            "holes" => self.sample(
                |tables| ThreadHolesView::new(tables, peer, long(&op[3]), 0),
                |view| json!([view.holes().map(ranges), view.newest()]),
            )?,
            "info" => self.sample(
                |tables| ThreadInfoView::new(tables, peer, long(&op[3])),
                |view| json!(view.info().map(|info| json!([hex(&info.data), info.unread, info.is_marked_unread]))),
            )?,
            name => unsupported(&format!("threads {name}")),
        };
        let mut batches = vec![Value::from(samples.take())];
        for actions in &op[if matches!(mode, "holes" | "info") { 4 } else { 3 }..] {
            self.postbox.transaction(|tx| transact(tx, list(actions)))?;
            batches.push(samples.take().into());
        }
        self.postbox.unwatch(id);
        Ok(batches)
    }
}

fn change_topics(tx: &mut Transaction, a: &[Value]) -> Option<Value> {
    match text(&a[0]) {
        "peer" => store_peer(tx, peer_id(&a[1]["id"]), text(&a[1]["title"]), false),
        "topic" => tx.set_thread_info(peer_id(&a[1]), long(&a[2]), Some(ThreadInfo::default())),
        "message" => {
            let id = MessageId { peer: peer_id(&a[1]), namespace: 0, id: int(&a[2]) };
            let mut message = StoreMessage::new(id, 100 + id.id);
            message.data.text = text(&a[3]).to_owned();
            message.data.thread = a.get(4).map(long);
            tx.add_messages(vec![message]);
        }
        "searchSub" => {
            let name = |title: &Value| PeerName::Title { title: text(title).to_owned(), address_names: Vec::new() };
            let names = a[3].as_object().expect("names").iter().map(|(id, titles)| {
                (PeerId::from_i64(id.parse().expect("peer")), list(titles).iter().map(name).collect())
            });
            let found = tx.tables().search_thread_peers(peer_id(&a[1]), text(&a[2]), &names.collect());
            return Some(found.into_iter().map(PeerId::to_i64).collect());
        }
        name => unsupported(&format!("identity {name}")),
    }
    None
}

fn peer_id(value: &Value) -> PeerId {
    PeerId::from_i64(long(value))
}

impl Probe {
    pub fn thread_gaps(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        match op[1].as_str() {
            Some("info") => {
                let mut request = vec![op[0].clone(), json!(0)];
                request.extend_from_slice(&op[1..]);
                self.threads(&request)
            }
            _ => unsupported("threadgaps"),
        }
    }

    pub fn identity(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        match text(&op[1]) {
            "tx" => self.postbox.transaction(|tx| op[2..].iter().filter_map(|a| change_topics(tx, list(a))).collect()),
            name => unsupported(&format!("identity {name}")),
        }
    }
}

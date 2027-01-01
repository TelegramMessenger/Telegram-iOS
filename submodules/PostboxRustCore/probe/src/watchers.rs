use std::collections::BTreeMap;
use std::rc::Rc;

use postbox_core::chat_filter::ChatFilter;
use postbox_core::chat_list_view::{ChatListItem, ChatListRequest, ChatListView};
use postbox_core::ids::PeerId;
use postbox_core::postbox::{Error, ViewId};
use postbox_core::thread_views::{ThreadListKind, ThreadListView};
use postbox_core::threads::{ThreadListState, ThreadPosition};
use postbox_core::wanted_holes::WantedHoles;
use serde_json::{json, Value};

use crate::unread::flag;
use crate::{int, list, long, text, unsupported, Probe, Samples};

pub enum Watcher {
    View(ViewId),
    HiddenChats(Vec<PeerId>),
}

#[derive(Default)]
pub struct Watchers {
    held: BTreeMap<String, Watcher>,
    samples: BTreeMap<String, Samples>,
}

fn sorted(mut rows: Vec<Value>) -> Value {
    rows.sort_by_key(Value::to_string);
    Value::Array(rows)
}

fn hole_fields(holes: &WantedHoles, mode: &str) -> Value {
    match mode {
        "chatHoles" => {
            let row = |(group, index): &(i32, postbox_core::ids::MessageIndex)| {
                json!([group, index.id.peer.to_i64(), index.id.namespace, index.id.id, index.timestamp])
            };
            holes.chats.iter().map(row).collect()
        }
        _ => {
            let below = |below: ThreadPosition| json!([below.timestamp, below.thread, below.message]);
            sorted(holes.threads.iter().map(|hole| json!([hole.peer.to_i64(), hole.below.map(below)])).collect())
        }
    }
}

fn chat_ids(view: &ChatListView) -> Value {
    let id = |item: ChatListItem| if let ChatListItem::Chat(row) = item { Some(row.id().to_i64()) } else { None };
    let mut ids: Vec<_> = view.items().into_iter().filter_map(id).collect();
    ids.sort_unstable();
    json!(ids)
}

fn everything() -> ChatFilter {
    ChatFilter {
        included: Default::default(),
        excluded: Default::default(),
        pinned: Vec::new(),
        groups: Vec::new(),
        counter_kind: None,
        includes: Rc::new(|_| true),
    }
}

impl Probe {
    fn open_watcher(&mut self, op: &[Value], samples: Samples) -> Result<ViewId, Error> {
        let postbox = &mut self.postbox;
        Ok(match text(&op[2]) {
            mode @ ("chatHoles" | "topicHoles") => {
                let mode = mode.to_owned();
                postbox
                    .watch_wanted_holes(move |holes| hole_fields(holes, &mode), move |rows| samples.push(rows.clone()))
            }
            mode @ ("chat" | "chatRows") => {
                let lists_rows = mode == "chatRows";
                let mut request = ChatListRequest::top(int(&op[4]), 12);
                request.filter = (lists_rows && flag(&op[5])).then(everything);
                let record = move |view: &ChatListView| {
                    if lists_rows {
                        samples.push(chat_ids(view))
                    }
                };
                postbox.watch(|tables| ChatListView::new(tables, request), record)?
            }
            mode @ ("forum" | "saved") => {
                let topics = ThreadListKind::Topics { counter_kinds: 0 };
                let kind = if mode == "forum" { topics } else { ThreadListKind::SavedChats };
                let peer = PeerId::from_i64(long(&op[4]));
                postbox.watch(|tables| ThreadListView::new(tables, peer, kind), |_| {})?
            }
            mode => unsupported(&format!("watchers {mode}")),
        })
    }

    fn close_watcher(&mut self, label: &str) -> Result<(), Error> {
        match self.watchers.held.remove(label) {
            Some(Watcher::View(id)) => self.postbox.unwatch(id),
            Some(Watcher::HiddenChats(peers)) => self.postbox.transaction(|tx| tx.show_chats(&peers))?,
            None => {}
        }
        Ok(())
    }

    pub fn watchers(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        match text(&op[1]) {
            "watch" => {
                let label = text(&op[3]);
                self.close_watcher(label)?;
                let samples = self.watchers.samples.entry(label.to_owned()).or_default().clone();
                let id = self.open_watcher(op, samples)?;
                self.watchers.held.insert(label.to_owned(), Watcher::View(id));
            }
            "hide" => {
                self.close_watcher(text(&op[2]))?;
                let peers: Vec<_> = list(&op[3]).iter().map(|peer| PeerId::from_i64(long(peer))).collect();
                self.postbox.transaction(|tx| tx.hide_chats(&peers))?;
                self.watchers.held.insert(text(&op[2]).to_owned(), Watcher::HiddenChats(peers));
            }
            "stop" => self.close_watcher(text(&op[2]))?,
            "chatTx" => {
                self.chats(&[&[Value::Null, json!("tx")], &op[2..]].concat())?;
            }
            "boundary" => {
                let state = op[5].as_i64().map(|_| ThreadListState {
                    data: Vec::new(),
                    valid_boundary: Some(ThreadPosition {
                        timestamp: int(&op[3]),
                        thread: long(&op[4]),
                        message: int(&op[5]),
                    }),
                });
                let peer = PeerId::from_i64(long(&op[2]));
                self.postbox.transaction(|tx| tx.set_thread_list_state(peer, state.as_ref()))?;
            }
            name => unsupported(&format!("watchers {name}")),
        }
        let samples = self.watchers.samples.iter().map(|(label, samples)| (label.clone(), json!(samples.take())));
        Ok(vec![Value::Object(samples.filter(|(_, samples)| *samples != json!([])).collect())])
    }
}

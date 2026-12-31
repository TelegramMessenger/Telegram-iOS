use std::collections::BTreeMap;
use std::rc::Rc;

use postbox_core::additional_chats::{AdditionalChat, AdditionalChatRow, AdditionalChatsView};
use postbox_core::chat_filter::{ChatFacts, ChatFilter};
use postbox_core::chat_list_view::{ChatListItem, ChatListRequest, ChatListView};
use postbox_core::chat_rows::{ChatRow, ChatThread};
use postbox_core::chat_views::LatestChatHoleView;
use postbox_core::counters::{CounterKey, MENTION, POLL_VOTE, REACTION};
use postbox_core::host::Object;
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::postbox::{Error, Transaction};
use postbox_core::read_states::{unread_count, ReadPosition, ReadState};
use serde_json::{json, Value};

use crate::fixtures::{object, value};
use crate::unread::flag;
use crate::{hex, int, list, long, text, unsupported, Probe};

fn item(value: &Value) -> Object {
    object(&json!({"peer": value[0], "includesEmpty": flag(&value[1])}))
}

pub fn additional_chat(item: &[u8]) -> AdditionalChat {
    let item = value(item);
    AdditionalChat { peer: PeerId::from_i64(long(&item["peer"])), includes_empty: item["includesEmpty"] == true }
}

fn items(items: &[Object]) -> Value {
    let row = |item: &Object| {
        let AdditionalChat { peer, includes_empty } = additional_chat(item);
        json!([peer.to_i64(), includes_empty])
    };
    items.iter().map(row).collect()
}

fn peers(value: &Value) -> Vec<PeerId> {
    list(value).iter().map(|peer| PeerId::from_i64(long(peer))).collect()
}

fn filter(mode: &Value, options: &Value) -> Option<ChatFilter> {
    let includes: fn(&ChatFacts) -> bool = match text(mode) {
        "all" => return None,
        "contacts" => |facts| facts.is_contact,
        "attention" => |facts| facts.is_unread || facts.has_counted_messages == Some(true),
        "unread" => |facts| facts.is_unread,
        "manual" => |_| false,
        name => unsupported(&format!("folder filter {name}")),
    };
    Some(ChatFilter {
        included: peers(&options[0]).into_iter().collect(),
        excluded: peers(&options[1]).into_iter().collect(),
        pinned: peers(&options[2]),
        groups: list(&options[3]).iter().map(int).collect(),
        counter_kind: (text(mode) == "attention").then_some(MENTION),
        includes: Rc::new(includes),
    })
}

fn row(row: &ChatRow, mode: &str) -> Value {
    let id = row.id().to_i64();
    let topic = |thread: &ChatThread| hex(&thread.info.data);
    let count = |kind| row.counters.get(&kind).map(|stats| stats.count);
    match mode {
        "forum" => json!([
            id,
            row.read_state.as_ref().map(|state| unread_count(&state.states)),
            row.top_thread.as_ref().map(topic),
            row.first_threads.iter().map(topic).collect::<Vec<_>>()
        ]),
        "counters" => json!([id, count(MENTION), count(REACTION), count(POLL_VOTE)]),
        "rows" => json!([id, row.index.pin]),
        name => unsupported(&format!("folder rows {name}")),
    }
}

fn rows(view: &ChatListView, mode: &str) -> Value {
    if mode == "extras" {
        let extra = |extra: &AdditionalChatRow| {
            let AdditionalChat { peer, includes_empty } = additional_chat(&extra.item);
            json!([peer.to_i64(), includes_empty, extra.row.messages.first().map(|message| message.id().id)])
        };
        return view.additional().iter().map(extra).collect();
    }
    let items = view.items().into_iter();
    items.filter_map(|item| if let ChatListItem::Chat(chat) = item { Some(row(chat, mode)) } else { None }).collect()
}

fn step(tx: &mut Transaction, a: &Value, reads: &mut Vec<Value>) {
    let hole = |value: &Value| MessageIndex {
        id: MessageId { peer: PeerId::from_i64(7), namespace: 0, id: int(value) },
        timestamp: int(value),
    };
    let peer = || PeerId::from_i64(long(&a[1]));
    let key = || {
        let kind = match text(&a[2]) {
            "m" => MENTION,
            "r" => REACTION,
            _ => POLL_VOTE,
        };
        CounterKey::of_chat(peer(), kind)
    };
    match text(&a[0]) {
        "hole" => tx.add_chat_list_hole(int(&a[1]), hole(&a[2])),
        "move" => tx.replace_chat_list_hole(int(&a[1]), hole(&a[2]), a[3].as_i64().map(|_| hole(&a[3]))),
        "holes" => {
            let holes = tx.tables().chat_list.holes(int(&a[1]));
            reads.push(holes.iter().map(|hole| hole.timestamp).collect());
        }
        "replace" => tx.replace_additional_chats(list(&a[1]).iter().map(item).collect()),
        "items" => reads.push(items(&tx.tables().additional_chats.all())),
        "contacts" => tx.replace_contacts(peers(&a[1]).into_iter().collect()),
        "read" => {
            let position = ReadPosition::Ids { incoming: 10 - int(&a[2]), outgoing: 0, known: 10 };
            let state = ReadState { position, count: int(&a[2]), is_marked_unread: flag(&a[3]) };
            tx.reset_read_states(&BTreeMap::from([(peer(), BTreeMap::from([(0, state)]))]));
        }
        "counter" => tx.reset_counter(&key(), 3, (int(&a[3]), true), &[]),
        "member" => tx.set_unstored_counter_member(&key(), int(&a[3]), flag(&a[4])),
        "query" => {
            let (filter, skipped, tables) = (filter(&a[2], &a[3]), peers(&a[4]), tx.tables());
            let query = |limit, only_unread: bool| {
                let found = tables.matching_chats(int(&a[1]), filter.as_ref(), limit, |id, _| {
                    !skipped.contains(&id) && (!only_unread || tables.is_unread(id))
                });
                found.into_iter().map(PeerId::to_i64).collect()
            };
            reads.extend([query(0, false), query(0, true), query(1, true)]);
        }
        name => unsupported(&format!("folders {name}")),
    }
}

impl Probe {
    fn watch_folder(&mut self, op: &[Value]) -> Result<(), Error> {
        let (mode, group, samples) = (text(&op[2]).to_owned(), int(&op[3]), self.folders.samples.clone());
        let postbox = &mut self.postbox;
        self.folders.id = Some(match mode.as_str() {
            "holes" => postbox.watch(
                |tables| LatestChatHoleView::new(tables, group),
                move |view| samples.push(json!(view.hole().map(|hole| hole.timestamp))),
            )?,
            "items" => postbox.watch(
                |tables| AdditionalChatsView::new(&tables.additional_chats),
                move |view| samples.push(items(view.items())),
            )?,
            _ => {
                let mut request = ChatListRequest::top(group, 20);
                request.filter = filter(&op[4], &op[5]);
                request.parts.counter_kinds = if mode == "counters" { MENTION | REACTION } else { 0 };
                postbox
                    .watch(|tables| ChatListView::new(tables, request), move |view| samples.push(rows(view, &mode)))?
            }
        });
        Ok(())
    }

    pub fn folders(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let action = text(&op[1]);
        if action == "tx" {
            return self.postbox.transaction(|tx| {
                let mut reads = Vec::new();
                op[2..].iter().for_each(|a| step(tx, a, &mut reads));
                reads
            });
        }
        if matches!(action, "watch" | "stop") {
            self.folders.stop(&mut self.postbox);
        }
        if action == "watch" {
            self.folders.samples.take();
            self.watch_folder(op)?;
        }
        Ok(self.folders.samples.take())
    }
}

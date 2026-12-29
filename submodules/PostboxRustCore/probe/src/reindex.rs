use std::rc::Rc;

use postbox_core::chat_filter::ChatFilter;
use postbox_core::chat_list::{ChatInclusion, GroupId, ROOT_GROUP};
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::message::StoreMessage;
use postbox_core::postbox::{Error, Tables, Transaction};
use postbox_core::read_states::{ReadPosition, ReadState};
use postbox_core::seed::Seed;
use postbox_core::unread_counters::{unread_sum, UnreadCount};
use serde_json::{json, Value};

use crate::objects::PEER;
use crate::unread::flag;
use crate::{int, list, long, open_own, text, unsupported, Fixtures, Probe};

fn included(group: GroupId) -> ChatInclusion {
    ChatInclusion::Included { group, pin: None, minimum: None }
}

fn stats(tables: &Tables, group: GroupId) -> Value {
    let (totals, summary) = (tables.unread.totals(group), tables.unread.summary(group));
    let counted = (1..=3).map(|tags| {
        let [all, unmuted] = [&totals.all, &totals.unmuted].map(|counts| unread_sum(counts, |tag| tag & tags != 0));
        json!([all.messages, all.chats, unmuted.messages, unmuted.chats])
    });
    let namespaces = (0..=1).map(|namespace| {
        let UnreadCount { messages, chats } = summary.get(&namespace).copied().unwrap_or_default();
        json!([messages, chats])
    });
    counted.chain(namespaces).collect()
}

fn step(tx: &mut Transaction, a: &Value, reads: &mut Vec<Value>) {
    let peer = || PeerId::from_i64(long(&a[1]));
    match text(&a[0]) {
        "seed" => {
            tx.update_peer(peer(), |_| Some(PEER.object(&json!([a[1], "item"]))));
            tx.set_chat_inclusion(peer(), included(int(&a[2])));
            tx.add_messages(vec![StoreMessage::new(MessageId { peer: peer(), namespace: 0, id: 1 }, int(&a[3]))]);
        }
        "move" => {
            let inclusion = a[2].as_i64().map_or(ChatInclusion::Excluded, |_| included(int(&a[2])));
            tx.set_chat_inclusion(peer(), inclusion);
        }
        "contacts" => tx.replace_contacts(list(&a[1]).iter().map(|peer| PeerId::from_i64(long(peer))).collect()),
        "read" => {
            let count = int(&a[3]);
            let position = ReadPosition::Ids { incoming: 30 - count, outgoing: 0, known: 30 };
            let state = ReadState { position, count, is_marked_unread: flag(&a[4]) };
            tx.reset_read_states(&[(peer(), [(int(&a[2]), state)].into())].into());
        }
        "hole" => {
            let id = MessageId { peer: PeerId::from_i64(long(&a[2])), namespace: 0, id: 1 };
            tx.add_chat_list_hole(int(&a[1]), MessageIndex { id, timestamp: int(&a[3]) });
        }
        "reset" => {
            tx.set_group_summary(int(&a[1]), int(&a[2]), UnreadCount { messages: int(&a[3]), chats: int(&a[4]) });
        }
        "rebuild" => tx.reindex_unread_counters(),
        "recalculate" => tx.recalculate_group_summary(int(&a[1])),
        "matching" => {
            let group = int(&a[1]);
            let peers = |peers: &Value| list(peers).iter().map(|peer| PeerId::from_i64(long(peer))).collect();
            let filter = ChatFilter {
                included: peers(&a[2]),
                excluded: peers(&a[3]),
                pinned: Vec::new(),
                groups: [group].into_iter().filter(|group| *group != ROOT_GROUP).collect(),
                counter_kind: None,
                includes: Rc::new(|facts| facts.is_unread || facts.is_contact),
            };
            reads.push(json!(tx.tables().matching_chat_count(&filter)));
        }
        "stats" => reads.push(stats(tx.tables(), int(&a[1]))),
        name => unsupported(&format!("reindex {name}")),
    }
}

impl Probe {
    pub fn reindex(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        if op[1].is_string() {
            unsupported(&format!("reindex {}", op[1]));
        }
        if self.reindex.is_none() {
            let seed = Seed { chat_namespaces: [0].into(), ..Seed::default() };
            let uncounted = Some(PeerId::from_i64(2));
            let host = Fixtures { counter_tags: 1, contact_tags: Some(2), uncounted, ..Fixtures::default() };
            self.reindex = Some(open_own(&self.directory, "reindex", host, seed)?);
        }
        self.reindex.as_mut().expect("the database is open").transaction(|tx| {
            let mut reads = Vec::new();
            op[1..].iter().for_each(|a| step(tx, a, &mut reads));
            reads
        })
    }
}

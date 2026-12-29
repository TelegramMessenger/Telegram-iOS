use std::collections::BTreeMap;
use std::rc::Rc;

use postbox_core::chat_filter::{ChatFacts, ChatFilter};
use postbox_core::chat_list::ChatInclusion;
use postbox_core::host::{Object, PeerName};
use postbox_core::ids::{MessageId, PeerId};
use postbox_core::postbox::{Error, Transaction};
use postbox_core::read_states::{ReadPosition, ReadState};
use postbox_core::threads::ThreadInfo;
use serde_json::{json, Value};

use crate::fixtures::{object, text_message};
use crate::{int, list, long, text, unsupported, Probe};

fn peer_id(value: &Value) -> PeerId {
    PeerId::from_i64(long(value))
}

fn filter(options: &Value) -> Option<ChatFilter> {
    let fields = options.as_object()?;
    let peers =
        |name| fields.get(name).map(|peers| list(peers).iter().map(peer_id).collect::<Vec<_>>()).unwrap_or_default();
    let requires = |name| fields.get(name) == Some(&json!(true));
    let (unmuted, unread, contact) = (requires("unmuted"), requires("unread"), requires("contact"));
    Some(ChatFilter {
        included: peers("include").into_iter().collect(),
        excluded: peers("exclude").into_iter().collect(),
        pinned: peers("pinned"),
        groups: fields.get("groups").map(|groups| list(groups).iter().map(int).collect()).unwrap_or_default(),
        counter_kind: None,
        includes: Rc::new(move |facts: &ChatFacts| {
            (!unmuted || !facts.is_silenced) && (!unread || facts.is_unread) && (!contact || facts.is_contact)
        }),
    })
}

fn step(tx: &mut Transaction, a: &Value, reads: &mut Vec<Value>) {
    let peer = || peer_id(&a[1]);
    match text(&a[0]) {
        "peer" => tx.update_peer(peer_id(&a[1]["id"]), |_| Some(object(&a[1]))),
        "contacts" => tx.replace_contacts(list(a)[1..].iter().map(peer_id).collect()),
        "group" => {
            let minimum = a[3].as_i64().map(|_| int(&a[3]));
            let included = || ChatInclusion::Included { group: int(&a[2]), pin: None, minimum };
            tx.set_chat_inclusion(peer(), a[2].as_i64().map_or(ChatInclusion::Excluded, |_| included()));
        }
        "message" => {
            let id = MessageId { peer: peer(), namespace: 0, id: int(&a[2]) };
            let mut message = text_message(id, 100 + id.id, text(&a[3]));
            message.data.thread = a[4].as_i64();
            tx.add_messages(vec![message]);
        }
        "current" => tx.set_notification_settings(peer(), object(&json!([a[2]]))),
        "unread" => {
            let position = ReadPosition::Ids { incoming: 0, outgoing: 0, known: 0 };
            let state = ReadState { position, count: int(&a[2]), is_marked_unread: false };
            tx.reset_read_states(&[(peer(), [(0, state)].into())].into());
        }
        "search" => {
            let row = |(id, peers): (PeerId, BTreeMap<PeerId, Object>)| {
                json!([id.to_i64(), peers.into_keys().map(PeerId::to_i64).collect::<Vec<_>>()])
            };
            reads.push(tx.tables().search_peers(text(&a[1]), filter(&a[2]).as_ref()).into_iter().map(row).collect());
        }
        "topic" => tx.set_thread_info(peer(), long(&a[2]), Some(ThreadInfo::default())),
        "searchSub" => {
            let name = |title: &Value| PeerName::Title { title: text(title).to_owned(), address_names: Vec::new() };
            let names = a[3].as_object().expect("names").iter().map(|(id, titles)| {
                (PeerId::from_i64(id.parse().expect("peer")), list(titles).iter().map(name).collect())
            });
            let found = tx.tables().search_thread_peers(peer(), text(&a[2]), &names.collect());
            reads.push(found.into_iter().map(PeerId::to_i64).collect());
        }
        name => unsupported(&format!("identity {name}")),
    }
}

impl Probe {
    pub fn identity(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        if text(&op[1]) != "tx" {
            unsupported(&format!("identity {}", op[1]));
        }
        self.postbox.transaction(|tx| {
            let mut reads = Vec::new();
            op[2..].iter().for_each(|a| step(tx, a, &mut reads));
            reads
        })
    }
}

use std::cell::RefCell;
use std::collections::BTreeMap;
use std::rc::Rc;

use postbox_core::chat_list::ChatInclusion;
use postbox_core::history_input::{HistoryLocation, Namespaces};
use postbox_core::history_view::{HistoryAnchor, HistoryRequest, HistoryView, ReadStates};
use postbox_core::holes::HoleSpace;
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::interface_states::InterfaceState;
use postbox_core::item_cache::CacheEntryId;
use postbox_core::key::Key;
use postbox_core::message::flags;
use postbox_core::postbox::{Error, Tables, Transaction};
use postbox_core::read_states::{unread_count, PeerReadStates, ReadState};
use postbox_core::view::{CombinedPart, ViewKey};
use serde_json::{json, Value};

use crate::fixtures::{cached_data, text_message, title};
use crate::history::{anchor_value, change_holes, ids, update_name};
use crate::objects::PEER;
use crate::unread::flag;
use crate::{bytes, hex, int, list, long, text, Probe};

const OLD: PeerId = PeerId { namespace: 0, id: 601 };
const AUTHOR: PeerId = PeerId { namespace: 0, id: 603 };
const ALIAS: PeerId = PeerId { namespace: 0, id: 604 };

fn index(peer: PeerId, id: i32) -> MessageIndex {
    MessageIndex { id: MessageId { peer, namespace: 0, id }, timestamp: 1000 + id }
}

fn read_states(value: &Value) -> PeerReadStates {
    let state = ReadState::ids(int(&value[0]), int(&value[1]), int(&value[2]), int(&value[3]), false);
    PeerReadStates::from([(0, state)])
}

fn store_peers(tx: &mut Transaction, peer: PeerId) {
    let peers = [
        (peer, "chat", None, Some(602)),
        (OLD, "group", None, None),
        (PeerId { namespace: 0, id: 602 }, "container", None, None),
        (AUTHOR, "author", None, None),
        (ALIAS, "alias", Some(AUTHOR.id), None),
    ];
    for (peer, title, associated, container) in peers {
        let value = PEER.object(&json!([peer.to_i64(), title, container, associated, associated.is_some()]));
        tx.update_peer(peer, |_| Some(value));
    }
}

fn perform(tx: &mut Transaction, peer: PeerId, a: &Value) {
    let owner = |name: &str| if matches!(name, "old" | "deleteOld") { OLD } else { peer };
    match text(&a[0]) {
        "peers" => store_peers(tx, peer),
        "title" => {
            let author = PEER.object(&json!([AUTHOR.to_i64(), a[1]]));
            tx.update_peer(AUTHOR, |_| Some(author));
        }
        "contacts" => tx.replace_contacts(list(&a[1]).iter().map(|peer| PeerId::from_i64(long(peer))).collect()),
        "related" => {
            let earlier = a[2].as_i64().map(|_| MessageId { peer: OLD, namespace: 0, id: int(&a[2]) });
            tx.update_cached_peer_data(peer, |_| Some(cached_data(a[1].clone(), earlier)));
        }
        "pref" => tx.set_preferences_entry(preference(), Some(bytes(&a[1]))),
        "cache" if a[1].is_null() => tx.remove_cache_entry(cache_id()),
        "cache" => tx.put_cache_entry(cache_id(), &bytes(&a[1])),
        name @ ("put" | "old") => {
            let start = if name == "old" { 100 } else { 1000 };
            let messages = list(a)[1..].iter().map(|fields| {
                let id = int(&fields[0]);
                let mut message =
                    text_message(MessageId { peer: owner(name), namespace: 0, id }, start + id, &id.to_string());
                message.data.flags = if flag(&fields[1]) { flags::INCOMING } else { 0 };
                message.data.grouping_key = fields[2].as_i64();
                message.data.tags = long(&fields[3]) as u32;
                message.data.author = Some(AUTHOR);
                message
            });
            tx.add_messages(messages.collect());
        }
        name @ ("delete" | "deleteOld") => {
            tx.delete_messages(&[MessageId { peer: owner(name), namespace: 0, id: int(&a[1]) }], |_| {})
        }
        "include" => tx.set_chat_inclusion(peer, ChatInclusion::Included { group: 0, pin: None, minimum: None }),
        "scroll" => {
            let state = InterfaceState {
                override_timestamp: None,
                scroll_index: Some(index(peer, int(&a[1]))),
                associated_messages: list(&a[2])
                    .iter()
                    .map(|id| MessageId { peer, namespace: 0, id: int(id) })
                    .collect(),
                data: Some(vec![17]),
            };
            tx.set_interface_state(peer, None, Some(&state));
        }
        "read" => tx.reset_read_states(&BTreeMap::from([(peer, read_states(&a[1]))])),
        _ => change_holes(tx, peer, a),
    }
}

fn cache_id() -> CacheEntryId {
    CacheEntryId { collection: 7, key: Key::from(vec![0xaa]) }
}

fn preference() -> Key {
    Key::from(vec![0xba])
}

fn companion_keys(tables: &Tables, peer: PeerId) -> Vec<ViewKey> {
    vec![
        ViewKey::BasicPeer(AUTHOR),
        ViewKey::IsContact(AUTHOR),
        ViewKey::IsContact(tables.peers.peer(ALIAS).map_or(ALIAS, |peer| peer.identity())),
        ViewKey::Peer(peer),
        ViewKey::MessageGroup(MessageId { peer, namespace: 0, id: 3 }),
        ViewKey::CachedItem(cache_id()),
    ]
}

fn companion(part: &CombinedPart, chat: PeerId) -> Value {
    match part {
        CombinedPart::BasicPeer(view) => json!(title(view.peer.as_ref())),
        CombinedPart::IsContact(view) => json!(view.is_contact()),
        CombinedPart::Peer(view) => view.peers.keys().filter(|id| **id != chat).map(|id| id.to_i64()).collect(),
        CombinedPart::MessageGroup(view) => view.messages().iter().map(|message| message.id().id).collect(),
        CombinedPart::CachedItem(view) => json!(view.value().map(hex)),
        _ => unreachable!("only requested parts"),
    }
}

fn initial(tables: &Tables, peer: PeerId) -> [Value; 3] {
    let state = tables.interface_states.get(peer, None);
    let associated = state.iter().flat_map(|state| &state.associated_messages);
    let mut associated: Vec<_> =
        associated.filter(|id| tables.history.message(**id).is_some()).map(|id| id.id).collect();
    associated.sort_unstable();
    let scroll = state.as_ref().and_then(|state| state.scroll_index).map(|index| index.id.id);
    [json!(title(tables.peers.peers.get(peer).as_ref())), json!(scroll), json!(associated)]
}

fn row(view: &HistoryView, mode: &str, peer: PeerId, initial: Option<[Value; 3]>, preference: Option<&str>) -> Value {
    let snapshot = view.snapshot();
    let ids = ids(&snapshot);
    let last_read = snapshot.last_read.map(|index| index.id.id);
    let anchor = anchor_value(snapshot.anchor, |index| json!(index.id.id));
    let unread = |states: Option<&ReadStates>| states.and_then(|states| states.get(&peer)).map(unread_count);
    let entries = || snapshot.entries.iter();
    match mode {
        "interest" => {
            let [title, scroll, associated] = initial.unwrap_or_default();
            json!([update_name(view), anchor, ids, view.is_in_chat_list(), last_read, title, scroll, associated])
        }
        "read" => {
            let reads: Vec<_> = entries().map(|entry| entry.is_read).collect();
            let (fixed, current) = (unread(view.fixed_read_states()), unread(view.read_states()));
            json!([update_name(view), ids, reads, fixed, current, last_read])
        }
        "details" => {
            let mut parts: Vec<_> = view.companions().iter().map(|part| companion(part, peer)).collect();
            parts.insert(5, json!(preference));
            json!([update_name(view), parts])
        }
        "positions" => {
            let rows = entries().map(|entry| {
                let (id, location) = (entry.index().id, entry.location());
                let (index, count) = (location.map(|location| location.index), location.map(|location| location.count));
                json!([id.peer.to_i64(), id.id, index, count, entry.entry.is_author_contact])
            });
            json!([update_name(view), rows.collect::<Vec<_>>()])
        }
        "grouped" => {
            let keys: Vec<_> = entries().map(|entry| entry.entry.message.stored.grouping_key).collect();
            let groups: Vec<_> = entries().map(|entry| entry.entry.message.stored.group_stable_id.is_some()).collect();
            json!([update_name(view), ids, keys, groups])
        }
        _ => json!([update_name(view), anchor, ids, snapshot.is_loading, snapshot.is_anchor_only, last_read]),
    }
}

impl Probe {
    pub fn windows(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let peer = PeerId { namespace: int(&op[1]), id: 600 };
        let mode = text(&op[2]).to_owned();
        if mode == "tx" {
            self.postbox.transaction(|tx| op[3..].iter().for_each(|a| perform(tx, peer, a)))?;
            return Ok(Vec::new());
        }
        let options = &op[3];
        let id = |value: &Value| value.as_i64().map(|_| MessageId { peer, namespace: 0, id: int(value) });
        let preference = self.postbox.read(|tables| tables.preferences.get(&preference()).map(|value| hex(&value)))?;
        let known = Rc::new(RefCell::new(None));
        let (read, view_mode) = (known.clone(), mode.clone());
        let view = |tables: &Tables| {
            let location = if options["single"].as_bool() == Some(true) {
                HistoryLocation::Chat { peer, thread: None }
            } else {
                tables.chat_location(peer, None)
            };
            let anchor = match (view_mode.as_str(), id(&options["id"])) {
                ("interest", _) => tables.interest_anchor(&location, id(&options["custom"])),
                ("anchor", Some(id)) => HistoryAnchor::Message(id),
                (_, Some(id)) => HistoryAnchor::Index(index(peer, id.id)),
                _ => HistoryAnchor::Latest,
            };
            read.replace(Some(initial(tables, peer)));
            let is_tagged = matches!(view_mode.as_str(), "grouped" | "positions");
            let request = HistoryRequest {
                space: if is_tagged { HoleSpace::Tag(1) } else { HoleSpace::Everywhere },
                namespaces: Namespaces::Only([0].into()),
                completes_groups: options["expand"].as_bool().unwrap_or(false),
                has_positions: view_mode == "positions",
                kept_ids: options["keep"].as_array().into_iter().flatten().filter_map(id).collect(),
                shows_anchor_while_loading: view_mode == "anchor",
                read_states: options["fixed"].as_array().map(|_| [(peer, read_states(&options["fixed"]))].into()),
                companions: if view_mode == "details" { companion_keys(tables, peer) } else { Vec::new() },
                ..HistoryRequest::new(location, anchor, options["count"].as_u64().unwrap_or(20) as usize)
            };
            HistoryView::new(tables, request)
        };
        let snapshot = move |view: &HistoryView| row(view, &mode, peer, known.take(), preference.as_deref());
        self.observe(view, snapshot, &op[4..], |tx, a| perform(tx, peer, a))
    }
}

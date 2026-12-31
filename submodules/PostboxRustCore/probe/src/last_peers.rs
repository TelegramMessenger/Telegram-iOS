use postbox_core::chat_list::ChatInclusion;
use postbox_core::ids::{MessageId, PeerId};
use postbox_core::interface_states::InterfaceState;
use postbox_core::message::flags;
use postbox_core::postbox::{Error, Transaction};
use postbox_core::view::{CombinedPart, CombinedView, ContactSelection, ViewKey};
use serde_json::{json, Value};

use crate::fixtures::text_message;
use crate::objects::{value, PEER, PRESENCE};
use crate::{bytes, hex, int, list, long, text, unsupported, Probe};

fn step(tx: &mut Transaction, a: &[Value]) -> Option<Value> {
    let peer = PeerId::from_i64(long(&a[1]));
    let message = |namespace: &Value, id: i32| MessageId { peer, namespace: int(namespace), id };
    match text(&a[0]) {
        "peer" => tx.update_peer(peer, |_| Some(PEER.object(&json!([a[1], a[2]])))),
        "contacts" => tx.replace_contacts((a[2] == true).then_some(peer).into_iter().collect()),
        "presence" => tx.set_presence(peer, PRESENCE.object(&a[2])),
        "group" => {
            let group = a[2].as_i64().map(|_| int(&a[2]));
            let included = |group| ChatInclusion::Included { group, pin: None, minimum: Some(10) };
            tx.set_chat_inclusion(peer, group.map_or(ChatInclusion::Excluded, included));
        }
        "inclusion" => {
            return Some(match tx.chat_inclusion(peer) {
                ChatInclusion::Excluded => Value::Null,
                ChatInclusion::Included { group, .. } => json!(group),
            });
        }
        "pinIndexMessage" => {
            let id = message(&a[3], int(&a[4]));
            let mut message = text_message(id, id.id + 100, "top tagged");
            message.data.thread = a[2].as_i64();
            message.data.flags = flags::TOP_INDEXABLE;
            tx.add_messages(vec![message]);
        }
        "topTagged" => {
            let newest = tx.tables().history.newest_indexed.get(peer, int(&a[3]), a[2].as_i64());
            return Some(json!(newest.map(|id| id.id)));
        }
        "setThreadInterface" => {
            let state = InterfaceState {
                override_timestamp: None,
                scroll_index: None,
                associated_messages: list(&a[3]).iter().map(|id| message(&json!(0), int(id))).collect(),
                data: Some(bytes(&a[4])),
            };
            tx.set_interface_state(peer, a[2].as_i64(), Some(&state));
        }
        "threadInterface" => {
            let state = tx.tables().interface_states.get(peer, a[2].as_i64());
            return Some(json!(state.map(|state| {
                let ids: Vec<_> = state.associated_messages.iter().map(|id| id.id).collect();
                json!([ids, state.data.as_deref().map(hex)])
            })));
        }
        name => unsupported(&format!("peerlast {name}")),
    }
    None
}

fn shown(view: &CombinedView) -> Value {
    match &view.parts()[0] {
        CombinedPart::BasicPeer(view) => {
            json!([view.peer.as_ref().map(|peer| value(peer)[1].clone()), view.is_contact, view.group])
        }
        CombinedPart::Contacts(view) => {
            let peers: Vec<_> = view.peers().map(|(id, _)| id.to_i64()).collect();
            let presences = view.presences.iter().map(|(id, presence)| (id.to_i64().to_string(), value(presence)));
            json!([peers, presences.collect::<Value>()])
        }
        _ => unreachable!("only requested parts"),
    }
}

impl Probe {
    fn last_peer_steps(&mut self, actions: &[Value]) -> Result<Vec<Value>, Error> {
        self.postbox.transaction(|tx| actions.iter().filter_map(|a| step(tx, list(a))).collect())
    }

    fn watch_last_peer(&mut self, key: ViewKey, groups: &[Value]) -> Result<Vec<Value>, Error> {
        let (id, samples) = self.sample(|tables| CombinedView::new(tables, &[key]), shown)?;
        let mut output = vec![json!(samples.take())];
        for group in groups {
            let reads = self.last_peer_steps(list(group))?;
            output.push(json!([reads, samples.take()]));
        }
        self.postbox.unwatch(id);
        Ok(output)
    }

    pub fn last_peers(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        match text(&op[1]) {
            "tx" => self.last_peer_steps(&op[2..]),
            "basic" => self.watch_last_peer(ViewKey::BasicPeer(PeerId::from_i64(long(&op[2]))), &op[3..]),
            "contactWatch" => {
                let contacts = ContactSelection { account: None, includes_presences: true };
                self.watch_last_peer(ViewKey::Contacts(contacts), &op[2..])
            }
            name => unsupported(&format!("peerlast {name}")),
        }
    }
}

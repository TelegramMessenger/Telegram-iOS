use std::collections::{BTreeMap, BTreeSet};

use postbox_core::host::Object;
use postbox_core::ids::PeerId;
use postbox_core::peer_views::{ContactIdsView, MultiplePeersView};
use postbox_core::postbox::{Error, Tables, Transaction};
use postbox_core::view::{CombinedPart, CombinedView, ContactSelection, View, ViewKey};
use serde_json::{json, Value};

use crate::fixtures::cached_peer_data;
use crate::objects::{value, CACHED_DATA, PEER, PRESENCE, SETTINGS};
use crate::{int, list, long, text, Probe};

fn peer(raw: &Value) -> PeerId {
    PeerId::from_i64(long(raw))
}

fn ids<'a>(ids: impl IntoIterator<Item = &'a PeerId>) -> Value {
    let mut ids: Vec<i64> = ids.into_iter().map(|id| id.to_i64()).collect();
    ids.sort_unstable();
    json!(ids)
}

fn map<T>(values: &BTreeMap<PeerId, T>, project: impl Fn(&T) -> Value) -> Value {
    Value::Object(values.iter().map(|(id, value)| (id.to_i64().to_string(), project(value))).collect())
}

fn observed(object: Option<&Object>) -> Value {
    object.map_or(Value::Null, |object| value(object))
}

fn peer_fields(peer: Option<&Object>) -> Value {
    let Some(peer) = peer else { return Value::Null };
    let fields = value(peer);
    json!([fields[0], fields[1], fields[3], fields[2], fields[4]])
}

fn cached_fields(data: Option<&Object>) -> Value {
    let Some(data) = data.map(|data| cached_peer_data(data)) else { return Value::Null };
    let history = data.associated_history.map(|id| json!([id.peer.to_i64(), id.namespace, id.id]));
    json!([ids(&data.peers), history])
}

fn titles(peers: &BTreeMap<PeerId, Object>) -> Value {
    map(peers, |peer| value(peer)[1].clone())
}

fn presences(values: &BTreeMap<PeerId, Object>) -> Value {
    map(values, |presence| value(presence))
}

fn part_result(part: &CombinedPart) -> Value {
    match part {
        CombinedPart::AssociatedPeers(view) => map(view.associated(), |peers| ids(peers)),
        CombinedPart::CachedPeerData(view) => cached_fields(view.data()),
        CombinedPart::BasicPeer(view) => {
            json!([peer_fields(view.peer.as_ref()), view.is_contact, observed(view.notification_settings.as_ref())])
        }
        CombinedPart::Peer(view) => json!({
            "peers": titles(&view.peers),
            "presences": presences(&view.presences),
            "contact": view.is_contact,
            "cached": cached_fields(view.cached_data.as_ref()),
            "associatedCached": map(&view.associated_cached_data, |data| cached_fields(Some(data))),
        }),
        CombinedPart::Contacts(view) => {
            json!([ids(view.peers().map(|(id, _)| id)), presences(&view.presences), peer_fields(view.account())])
        }
        CombinedPart::IsContact(view) => json!(view.is_contact()),
        CombinedPart::Presences(view) => presences(view.presences()),
        CombinedPart::NotificationSettings(view) => map(view.settings(), |value| observed(Some(value))),
        CombinedPart::PendingNotificationSettings(view) => map(view.settings(), |value| observed(Some(value))),
        CombinedPart::NotificationTimestamp(view) => json!(view.earliest()),
        _ => panic!("unknown peer view"),
    }
}

fn view_key(name: &str, arguments: &[Value]) -> ViewKey {
    let peers = || arguments.iter().map(peer).collect::<BTreeSet<_>>();
    match name {
        "associated" => ViewKey::AssociatedPeers(peers()),
        "cached" => ViewKey::CachedPeerData((peer(&arguments[0]), false)),
        "basic" => ViewKey::BasicPeer(peer(&arguments[0])),
        "peer" => ViewKey::Peer(peer(&arguments[0])),
        "contacts" => ViewKey::Contacts(ContactSelection {
            account: arguments[0].as_i64().map(PeerId::from_i64),
            includes_presences: arguments[1].as_bool().expect("flag"),
        }),
        "isContact" => ViewKey::IsContact(peer(&arguments[0])),
        "presence" => ViewKey::Presences(peers()),
        "settings" => ViewKey::NotificationSettings(peers()),
        "pending" => ViewKey::PendingNotificationSettings,
        "behavior" => ViewKey::NotificationTimestamp,
        name => panic!("unknown peer view {name}"),
    }
}

impl Probe {
    fn stop_peers(&mut self) {
        if let Some(id) = self.peers.id.take() {
            self.postbox.unwatch(id);
        }
    }

    fn watch_peers<V: View>(
        &mut self,
        new: impl FnOnce(&Tables) -> V,
        project: impl Fn(&V) -> Value + 'static,
    ) -> Result<(), Error> {
        let samples = self.peers.samples.clone();
        self.peers.id = Some(self.postbox.watch(new, move |view| samples.push(project(view)))?);
        Ok(())
    }

    pub fn peers(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        match text(&op[1]) {
            "watch" => {
                self.stop_peers();
                self.peers.samples.take();
                let arguments = &op[3..];
                match text(&op[2]) {
                    "multiple" => {
                        let ids = arguments.iter().map(peer).collect();
                        let project =
                            |view: &MultiplePeersView| json!([titles(&view.peers), presences(&view.presences)]);
                        self.watch_peers(|tables| MultiplePeersView::new(tables, ids), project)?;
                    }
                    "contactIds" => {
                        let project = |view: &ContactIdsView| json!([view.remote_count, ids(&view.peers)]);
                        self.watch_peers(ContactIdsView::new, project)?;
                    }
                    name => {
                        let key = view_key(name, arguments);
                        let project = |view: &CombinedView| part_result(&view.parts()[0]);
                        self.watch_peers(|tables| CombinedView::new(tables, &[key]), project)?;
                    }
                }
            }
            "events" => {}
            "unwatch" => self.stop_peers(),
            "tx" => {
                return self.postbox.transaction(|transaction| {
                    let mut reads = Vec::new();
                    op[2..].iter().for_each(|action| perform(action, transaction, &mut reads));
                    reads
                });
            }
            "searchContacts" => {
                return self.postbox.read(|tables| {
                    let found = tables.peers.search_contacts(text(&op[2]));
                    let presence = |id| Some((id, tables.peers.presences.get(id)?));
                    let found_presences = found.iter().filter_map(|(id, _)| presence(*id)).collect();
                    let peers: Vec<i64> = found.iter().map(|(id, _)| id.to_i64()).collect();
                    vec![json!(peers), presences(&found_presences)]
                });
            }
            name => panic!("unknown peer operation {name}"),
        }
        Ok(self.peers.samples.take())
    }
}

fn perform(a: &Value, tx: &mut Transaction, reads: &mut Vec<Value>) {
    let peers = &tx.tables().peers;
    match text(&a[0]) {
        name @ ("put" | "reject") => {
            tx.update_peer(peer(&a[1]), |_| {
                (name == "put").then(|| PEER.object(&json!([a[1], a[2], a[4], a[3], a[5]])))
            });
        }
        "get" => reads.push(peer_fields(peers.peers.get(peer(&a[1])).as_ref())),
        "associated" => reads.push(ids(&peers.associated(peer(&a[1])))),
        "cache" => {
            let related = |raw: &Vec<Value>| ids(&raw.iter().map(peer).collect::<BTreeSet<_>>());
            let data = a[2].as_array().map(|raw| CACHED_DATA.object(&json!([related(raw), a[3][0], a[3][1], a[3][2]])));
            tx.update_cached_peer_data(peer(&a[1]), |_| data);
        }
        "cached" => reads.push(cached_fields(peers.cached_data.get(peer(&a[1])).as_ref())),
        "contacts" => tx.replace_contacts(list(a)[1..].iter().map(peer).collect()),
        "contactCount" => tx.set_remote_contact_count(int(&a[1])),
        "contactIds" => reads.push(json!([tx.tables().metadata.remote_contact_count(), ids(&peers.contacts())])),
        "isContact" => reads.push(json!(peers.is_contact(peer(&a[1])))),
        "presence" => {
            let existing = peers.presences.get(peer(&a[1]));
            let maximum = existing.filter(|_| a[3] == true).map_or(i32::MIN, |existing| int(&value(&existing)));
            tx.set_presence(peer(&a[1]), PRESENCE.object(&json!(int(&a[2]).max(maximum))));
        }
        "adjustPresence" => {
            if let Some(existing) = peers.presences.get(peer(&a[1])) {
                tx.set_presence(peer(&a[1]), PRESENCE.object(&json!(int(&value(&existing)) + int(&a[2]))));
            }
        }
        "readPresence" => reads.push(observed(peers.presences.get(peer(&a[1])).as_ref())),
        "currentSettings" => {
            tx.set_notification_settings(peer(&a[1]), SETTINGS.object(&json!([a[2], a[3]])));
        }
        "pendingSettings" => {
            tx.set_pending_notification_settings(peer(&a[1]), a[2].as_i64().map(|_| SETTINGS.object(&json!([a[2]]))));
        }
        "readSettings" => {
            let entry = peers.notifications.get(peer(&a[1]));
            reads.push(json!([observed(entry.effective()), observed(entry.pending.as_ref())]));
        }
        "resetSettings" => tx.reset_notification_settings(&SETTINGS.object(&json!([a[1]]))),
        "allSettings" => reads.push(map(&peers.notifications.all(), |value| observed(Some(value)))),
        "dueSettings" => {
            let due = peers.notifications.due(int(&a[1])).into_iter().collect();
            reads.push(map(&due, |value| observed(Some(value))));
        }
        name => panic!("unknown peer action {name}"),
    }
}

use std::collections::{BTreeMap, BTreeSet};

use postbox_core::counters::CounterKey;
use postbox_core::entry_table::NoticeView;
use postbox_core::ids::{MessageId, PeerId};
use postbox_core::message::flags;
use postbox_core::message_ids::UnsentView;
use postbox_core::postbox::{Error, Postbox, Transaction};
use postbox_core::preferences::{PreferencesSelection, PreferencesView};
use postbox_core::view::{CombinedPart, CombinedView, ViewKey};
use serde_json::{json, Value};

use crate::fixtures::{object, text_message};
use crate::states::notice_key;
use crate::unread::flag;
use crate::{bytes, hex, int, key, list, long, sample, text, unsupported, Probe, Sampled, Watch};

#[derive(Default)]
pub struct Clients {
    open: BTreeMap<String, Postbox>,
    watches: BTreeMap<String, (String, Watch)>,
}

fn message_id(fields: &Value) -> MessageId {
    MessageId { peer: peer(&fields[0]), namespace: int(&fields[1]), id: int(&fields[2]) }
}

fn peer(value: &Value) -> PeerId {
    PeerId::from_i64(text(value).parse().expect("peer id"))
}

fn id_fields<'a>(ids: impl IntoIterator<Item = &'a MessageId>) -> Value {
    ids.into_iter().map(|id| json!([id.peer.to_i64().to_string(), id.namespace, id.id])).collect()
}

fn counter(value: &Value) -> CounterKey {
    CounterKey { peer: PeerId::from_i64(long(value)), thread: None, kind: 1 }
}

pub fn preference_values(view: &PreferencesView) -> Value {
    Value::Object(view.values().iter().map(|(key, value)| (hex(key), json!(hex(value)))).collect())
}

pub fn selection(keys: &Value) -> PreferencesSelection {
    PreferencesSelection::Keys(list(keys).iter().map(key).collect())
}

fn part(part: &CombinedPart) -> Value {
    match part {
        CombinedPart::Preferences(view) => preference_values(view),
        CombinedPart::Notice(view) => json!(NoticeView::value(view).map(hex)),
        CombinedPart::CounterStats(view) => {
            let stats = view.stats().values().next();
            stats.map_or(Value::Null, |stats| json!([stats.count, stats.known_members, stats.is_confirmed]))
        }
        CombinedPart::PeerTimeout(view) => json!(view.earliest().map(|(peer, at)| (peer.to_i64().to_string(), at))),
        _ => unreachable!("only requested parts"),
    }
}

fn watch(postbox: &mut Postbox, config: &Value) -> Result<Sampled, Error> {
    let keys = match text(&config[0]) {
        "counter" => vec![ViewKey::CounterStats(BTreeSet::from([counter(&config[1])]))],
        "timeout" => vec![ViewKey::PeerTimeout],
        "unsent" => {
            return sample(postbox, |tables| UnsentView::new(&tables.history.unsent), |view| id_fields(view.ids()));
        }
        "preferences" => vec![ViewKey::Preferences(selection(&config[1]))],
        _ => vec![ViewKey::Preferences(selection(&config[1])), ViewKey::Notice(notice_key(&list(config)[2..]))],
    };
    let is_single = keys.len() == 1;
    let snapshot = move |view: &CombinedView| match view.parts() {
        [only] if is_single => part(only),
        parts => parts.iter().map(part).collect(),
    };
    sample(postbox, |tables| CombinedView::new(tables, &keys), snapshot)
}

fn step(tx: &mut Transaction, a: &Value, reads: &mut Vec<Value>) {
    let value = |place: usize| a[place].as_str().map(|_| bytes(&a[place]));
    match text(&a[0]) {
        "counter" => tx.reset_counter(&counter(&a[1]), 50, (int(&a[2]), flag(&a[3])), &[]),
        "timeout" => {
            let peer = object(&json!([a[1], "", null, null, false, null, false, a[2]]));
            tx.update_peer(PeerId::from_i64(long(&a[1])), |_| Some(peer));
        }
        "sequence" => reads.push(json!(tx.external_commits().to_string())),
        "put" => tx.set_preferences_entry(key(&a[1]), value(2)),
        "get" => reads.push(json!(tx.preferences_entry(&key(&a[1])).as_deref().map(hex))),
        "keychain" => reads.push(json!(tx.tables().keychain_entry(text(&a[1])).as_deref().map(hex))),
        "putKeychain" => tx.set_keychain_entry(text(&a[1]), Some(&bytes(&a[2]))),
        "putNotice" => tx.set_notice(notice_key(&list(a)[1..]), value(3)),
        "notices" => {
            let notices = tx.tables().notices.stored();
            reads.push(notices.iter().map(|(key, value)| (hex(key), json!(hex(value)))).collect());
        }
        "addMessage" => {
            let id = message_id(&a[1]);
            let mut message = text_message(id, 1000 + id.id, "external fixture");
            message.data.flags = if flag(&a[2]) { flags::UNSENT } else { 0 };
            tx.add_messages(vec![message]);
        }
        "deleteMessage" => tx.delete_messages(&[message_id(&a[1])], |_| {}),
        "messageExists" => reads.push(json!(tx.message_exists(message_id(&a[1])))),
        "recentlyDeleted" => reads.push(json!(tx.was_message_deleted_recently(message_id(&a[1])))),
        "outbox" => reads.push(id_fields(&tx.unsent_and_failed_messages())),
        name => unsupported(&format!("external {name}")),
    }
}

impl Clients {
    fn client(&mut self, handle: &str) -> &mut Postbox {
        self.open.get_mut(handle).expect("open client")
    }

    fn stop(&mut self, name: &str) {
        let Some((handle, watch)) = self.watches.get_mut(name) else { return };
        watch.stop(self.open.get_mut(handle).expect("open client"));
    }
}

impl Probe {
    pub fn external(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let clients = &mut self.clients;
        let name = op[2].as_str().unwrap_or_default();
        match text(&op[1]) {
            "open" => {
                let client = self.open_client("external")?;
                self.clients.open.insert(name.to_owned(), client);
            }
            "close" => {
                clients.open.remove(name);
                for (handle, watch) in clients.watches.values_mut() {
                    watch.id.take_if(|_| handle == name);
                }
            }
            "watch" => {
                clients.stop(name);
                let handle = text(&op[3]);
                let sampled = watch(clients.client(handle), &op[4])?;
                clients.watches.insert(name.to_owned(), (handle.to_owned(), sampled.into()));
            }
            "unwatch" => clients.stop(name),
            "drain" => {
                return Ok(op[2..].iter().map(|name| clients.watches[text(name)].1.samples.take().into()).collect())
            }
            _ => {
                return clients.client(name).transaction(|tx| {
                    let mut reads = Vec::new();
                    op[3..].iter().for_each(|a| step(tx, a, &mut reads));
                    reads
                });
            }
        }
        Ok(Vec::new())
    }
}

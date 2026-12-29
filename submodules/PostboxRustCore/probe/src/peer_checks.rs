use std::collections::{BTreeMap, BTreeSet};
use std::rc::Rc;

use postbox_core::host::{Object, PeerName};
use postbox_core::ids::{MessageId, PeerId};
use postbox_core::key::Key;
use postbox_core::message::flags;
use postbox_core::peer_views::PeerView;
use postbox_core::postbox::{Error, Postbox, Tables};
use postbox_core::read_states::{unread_count, ReadPosition, ReadState};
use postbox_core::rendered_message::Message;
use postbox_core::value_box::Options;
use postbox_core::view::{CombinedPart, CombinedView, ViewKey};
use serde_json::{json, Value};

use crate::fixtures::{cached_data, text_message};
use crate::objects::{value, EXTRA_PEER, IDENTITY_CACHE, PEER, PRESENCE, SETTINGS};
use crate::{list, long, main_options, text, Fixtures, Probe, Samples};

fn peer(raw: &Value) -> PeerId {
    PeerId::from_i64(long(raw))
}

fn name(fields: &Value) -> PeerName {
    let texts = |value: &Value| list(value).iter().map(|value| text(value).to_owned()).collect();
    let part = |index: usize| text(&fields[index]).to_owned();
    match text(&fields[0]) {
        "title" => PeerName::Title { title: part(1), address_names: texts(&fields[2]) },
        _ => PeerName::Person {
            first: part(1),
            last: part(2),
            address_names: texts(&fields[3]),
            phone_number: fields[4].as_str().map(str::to_owned),
        },
    }
}

fn name_sample(sample: &Value) -> Value {
    let (name, query) = (name(&sample[0]), text(&sample[1]));
    let found = name.matches(&Fixtures::default(), query);
    json!([name.is_empty(), name.first_name_first(), name.last_name_first(), found, found, found])
}

fn change(postbox: &mut Postbox, actions: &Value) -> Result<Vec<Value>, Error> {
    let observed = |object: Option<&Object>| object.map(|object| value(object));
    postbox.transaction(|tx| {
        let mut reads = Vec::new();
        for a in list(actions) {
            let id = a.get(1).map(peer);
            let peer = || id.expect("peer");
            match text(&a[0]) {
                "peer" => {
                    let fields = json!([a[1], a[2], null, a[3], !a[3].is_null()]);
                    tx.update_peer(peer(), |_| Some(PEER.object(&fields)));
                }
                "current" => tx.set_notification_settings(peer(), SETTINGS.object(&json!([a[2], a[3]]))),
                "pending" => {
                    let settings = a[2].as_i64().map(|value| SETTINGS.object(&json!([value])));
                    tx.set_pending_notification_settings(peer(), settings);
                }
                "presence" => tx.set_presence(peer(), PRESENCE.object(&a[2])),
                "seq" => reads.push(json!(tx.external_commits())),
                "read" => {
                    let peers = &tx.tables().peers;
                    let settings = peers.notifications.get(peer());
                    let presence = peers.presences.get(peer());
                    let shown = [settings.effective(), settings.pending.as_ref(), presence.as_ref()];
                    reads.push(json!(shown.map(observed)));
                }
                name => crate::unsupported(&format!("peergaps {name}")),
            }
        }
        reads
    })
}

fn values(objects: &BTreeMap<PeerId, Object>) -> Value {
    objects.iter().map(|(id, object)| (id.to_i64().to_string(), value(object))).collect()
}

fn shared_view(tables: &Tables, peers: &BTreeSet<PeerId>) -> CombinedView {
    let keys = [
        ViewKey::NotificationSettings(peers.clone()),
        ViewKey::Presences(peers.clone()),
        ViewKey::PendingNotificationSettings,
        ViewKey::NotificationTimestamp,
    ];
    CombinedView::new(tables, &keys)
}

fn shared_fields(peers: &BTreeSet<PeerId>, view: &CombinedView) -> Value {
    let part = |part: &CombinedPart| match part {
        CombinedPart::NotificationSettings(view) => values(view.settings()),
        CombinedPart::Presences(view) => values(view.presences()),
        CombinedPart::PendingNotificationSettings(view) => values(view.settings()),
        CombinedPart::NotificationTimestamp(view) => json!(view.earliest()),
        _ => panic!("unknown shared view"),
    };
    let ids = json!(peers.iter().map(|peer| peer.to_i64()).collect::<Vec<_>>());
    std::iter::once(ids).chain(view.parts().iter().map(part)).collect()
}

fn shared(directory: &str, op: &[Value]) -> Result<Vec<Value>, Error> {
    let path = format!("{directory}/peer-gap-shared");
    let mut writer = Postbox::open(&path, main_options(true), Rc::<Fixtures>::default(), crate::fixtures::seed())?;
    change(&mut writer, &op[0])?;
    let options = Options { is_temporary: true, ..main_options(false) };
    let mut reader = Postbox::open(&path, options, Rc::<Fixtures>::default(), crate::fixtures::seed())?;
    let peers: BTreeSet<_> = list(&op[1]).iter().map(peer).collect();
    let samples = Samples::default();
    let (taken, shown) = (samples.clone(), peers.clone());
    reader.watch(|tables| shared_view(tables, &peers), move |view| taken.push(shared_fields(&shown, view)))?;
    let mut output = vec![json!(samples.take())];
    for step in &op[2..] {
        output.push(match text(&step[0]) {
            "writer" => json!(change(&mut writer, &step[1])?),
            "reader" => json!([change(&mut reader, &step[1])?, samples.take()]),
            "refresh" => {
                reader.read(|_| ())?;
                let is_refreshed = !samples.take().is_empty();
                Value::from(vec![is_refreshed; 4])
            }
            _ => reader.read(|tables| shared_fields(&peers, &shared_view(tables, &peers)))?,
        });
    }
    Ok(output)
}

fn fixture(id: i64, title: &str, additional: Option<i64>) -> Object {
    match additional {
        Some(additional) => EXTRA_PEER.object(&json!([id, additional])),
        None => PEER.object(&json!([id, title])),
    }
}

impl Probe {
    fn watch_peer(&mut self, id: PeerId, extra: impl Fn(&PeerView) -> Value + 'static) -> Result<Samples, Error> {
        let samples = Samples::default();
        let taken = samples.clone();
        self.postbox.watch(
            |tables| PeerView::new(tables, id),
            move |view| {
                let peers: Vec<_> = view.peers.keys().map(|peer| peer.to_i64()).collect();
                taken.push(json!([peers, extra(view)]));
            },
        )?;
        Ok(samples)
    }

    fn replace_cached_peers(&mut self) -> Result<Vec<Value>, Error> {
        let owner = PeerId::from_i64(1);
        self.postbox.transaction(|tx| {
            for (id, title, additional) in
                [(1, "Owner", Some(2)), (2, "Linked", None), (3, "Old", None), (4, "New", None)]
            {
                tx.update_peer(PeerId::from_i64(id), |_| Some(fixture(id, title, additional)));
            }
        })?;
        let cached = |view: &PeerView| view.cached_data.as_deref().map_or(Value::Null, |data| value(data)[0].clone());
        let samples = self.watch_peer(owner, cached)?;
        self.postbox.transaction(|tx| {
            for member in [3, 4] {
                tx.update_cached_peer_data(owner, |_| Some(cached_data(json!([member]), None)));
            }
        })?;
        Ok(samples.take())
    }

    fn settings_before_peer(&mut self) -> Result<Vec<Value>, Error> {
        let id = PeerId::from_i64(91);
        self.postbox.transaction(|tx| tx.set_notification_settings(id, SETTINGS.object(&json!([7]))))?;
        let settings =
            |view: &PeerView| view.notification_settings.as_deref().map_or(Value::Null, |data| value(data)[0].clone());
        let samples = self.watch_peer(id, settings)?;
        let mut output = vec![json!(samples.take())];
        for byte in [1, 2] {
            let stored = self.postbox.transaction(|tx| {
                tx.set_preferences_entry(Key::from(b"audit-preference".to_vec()), Some(vec![byte]));
                tx.tables().peers.notifications.effective(id).map(|settings| value(&settings)[0].clone())
            })?;
            output.push(json!([stored, samples.take()]));
        }
        self.postbox.transaction(|tx| {
            tx.update_peer(id, |_| Some(fixture(91, "Arrived", None)));
            tx.set_notification_settings(id, SETTINGS.object(&json!([8])));
        })?;
        output.push(json!(samples.take()));
        Ok(output)
    }

    fn replay_cached_messages(&mut self) -> Result<Vec<Value>, Error> {
        let owner = PeerId::from_i64(21);
        let [cached, unrelated] = [1, 2].map(|id| MessageId { peer: owner, namespace: 0, id });
        let message = |id: MessageId| {
            let mut message = text_message(id, id.id + 40, "fixture message");
            message.data.author = Some(owner);
            message.data.flags = flags::INCOMING;
            message
        };
        self.postbox.transaction(|tx| {
            tx.update_peer(owner, |_| Some(fixture(21, "Owner", None)));
            tx.add_messages([cached, unrelated].map(message).to_vec());
            tx.update_cached_peer_data(owner, |_| Some(IDENTITY_CACHE.object(&json!([[], [21, cached.id]]))));
        })?;
        let ids = |messages: &BTreeMap<MessageId, Message>| messages.keys().map(|id| id.id).collect::<Vec<_>>();
        let shown = move |part: &CombinedPart| match part {
            CombinedPart::Peer(view) => ids(&view.messages),
            CombinedPart::CachedPeerData(view) => ids(view.messages()),
            _ => unreachable!("only requested parts"),
        };
        let keys = [ViewKey::Peer(owner), ViewKey::CachedPeerData((owner, true))];
        let fields = move |view: &CombinedView| view.parts().iter().map(shown).collect();
        let (_, samples) = self.sample(|tables| CombinedView::new(tables, &keys), fields)?;
        let mut output = vec![json!(samples.take())];
        let count = self.postbox.transaction(|tx| {
            let position = ReadPosition::Ids { incoming: 0, outgoing: 0, known: 2 };
            let state = ReadState { position, count: 2, is_marked_unread: false };
            tx.reset_read_states(&[(owner, [(0, state)].into())].into());
            tx.tables().history.read_states.get(owner).as_ref().map(unread_count)
        })?;
        output.push(json!([count, samples.take()]));
        for id in [unrelated, cached] {
            let exists = self.postbox.transaction(|tx| {
                tx.delete_messages(&[id], |_| {});
                [cached, unrelated].map(|id| tx.tables().message(id).is_some())
            })?;
            output.push(json!([exists, samples.take()]));
        }
        Ok(output)
    }

    pub fn peer_audit(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        match text(&op[1]) {
            "cacheReplay" => self.replace_cached_peers(),
            "messageReplay" => self.replay_cached_messages(),
            "absentPeer" => self.settings_before_peer(),
            name => crate::unsupported(&format!("peeraudit {name}")),
        }
    }

    pub fn peer_gaps(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        match text(&op[1]) {
            "names" => Ok(op[2..].iter().map(name_sample).collect()),
            "shared" => shared(&self.directory, &op[2..]),
            name => crate::unsupported(&format!("peergaps {name}")),
        }
    }
}

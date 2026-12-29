use std::collections::{BTreeMap, BTreeSet};
use std::rc::Rc;

use postbox_core::chat_filter::{ChatFacts, ChatFilter};
use postbox_core::chat_list::ChatInclusion;
use postbox_core::host::{Object, PeerName};
use postbox_core::ids::{MessageId, PeerId};
use postbox_core::postbox::{Error, Transaction};
use postbox_core::read_states::{ReadPosition, ReadState};
use postbox_core::rendered_message::Message;
use postbox_core::stories::PeerStoryState;
use postbox_core::threads::ThreadInfo;
use postbox_core::view::{CombinedPart, CombinedView, ViewKey};
use serde_json::{json, Value};

use crate::fixtures::{cached_peer_data, text_message};
use crate::objects::{value, IDENTITY_CACHE, IDENTITY_PEER, IDENTITY_PRESENCE, IDENTITY_SETTINGS};
use crate::stories::stats_row;
use crate::{int, list, long, text, unsupported, Probe};

fn peer_id(value: &Value) -> PeerId {
    PeerId::from_i64(long(value))
}

fn message_id(fields: &[Value]) -> MessageId {
    MessageId { peer: peer_id(&fields[0]), namespace: 0, id: int(&fields[1]) }
}

fn settings_value(settings: Option<&Object>) -> Option<Value> {
    Some(value(settings?))
}

fn peer_object(fields: &Value) -> Object {
    let aliases = fields["aliases"].as_array().map_or(&[][..], Vec::as_slice);
    IDENTITY_PEER.object(&json!([
        fields["id"],
        fields["title"],
        aliases,
        fields["overrides"],
        fields["last"],
        fields["phone"],
        fields["associated"],
        fields["additional"],
        fields["container"],
        fields["notificationPeer"]
    ]))
}

fn cached_value(object: Option<&Object>) -> Value {
    let Some(data) = object.map(|object| cached_peer_data(object)) else { return Value::Null };
    let peers: Vec<_> = data.peers.into_iter().map(PeerId::to_i64).collect();
    let messages: Vec<_> = data.messages.into_iter().map(|id| [id.peer.to_i64(), id.id.into()]).collect();
    json!([peers, messages])
}

fn texts(messages: &BTreeMap<MessageId, Message>) -> Value {
    let row =
        |(id, message): (&MessageId, &Message)| (format!("{}:{}", id.peer.to_i64(), id.id), json!(message.stored.text));
    Value::Object(messages.iter().map(row).collect())
}

fn by_peer<T>(values: &BTreeMap<PeerId, T>, value: impl Fn(&T) -> Value) -> Value {
    Value::Object(values.iter().map(|(id, item)| (id.to_i64().to_string(), value(item))).collect())
}

fn part_fields(part: &CombinedPart) -> Value {
    match part {
        CombinedPart::Peer(view) => json!({
            "peers": by_peer(&view.peers, |peer| value(peer)[1].clone()),
            "presence": by_peer(&view.presences, |presence| value(presence)),
            "cached": cached_value(view.cached_data.as_ref()),
            "associated": by_peer(&view.associated_cached_data, |data| cached_value(Some(data))),
            "messages": texts(&view.messages),
            "contact": view.is_contact,
            "group": view.group,
            "settings": settings_value(view.notification_settings.as_ref()),
            "stories": view.story_stats.map(stats_row),
            "memberStories": by_peer(&view.member_story_stats, |stats| stats_row(*stats)),
        }),
        CombinedPart::CachedPeerData(view) => json!([cached_value(view.data()), texts(view.messages())]),
        CombinedPart::BasicPeer(view) => {
            json!([view.is_contact, view.group, settings_value(view.notification_settings.as_ref())])
        }
        _ => unreachable!("only requested parts"),
    }
}

fn view_key(selector: &Value) -> ViewKey {
    let id = peer_id(&selector[1]);
    match text(&selector[0]) {
        "peer" => ViewKey::Peer(id),
        "cache" => ViewKey::CachedPeerData((id, false)),
        "cacheMessages" => ViewKey::CachedPeerData((id, true)),
        "basic" => ViewKey::BasicPeer(id),
        name => unsupported(&format!("identity view {name}")),
    }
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
        "peer" => tx.update_peer(peer_id(&a[1]["id"]), |_| Some(peer_object(&a[1]))),
        "contacts" => tx.replace_contacts(list(a)[1..].iter().map(peer_id).collect()),
        "group" => {
            let minimum = a[3].as_i64().map(|_| int(&a[3]));
            let included = || ChatInclusion::Included { group: int(&a[2]), pin: None, minimum };
            tx.set_chat_inclusion(peer(), a[2].as_i64().map_or(ChatInclusion::Excluded, |_| included()));
        }
        "message" => {
            let id = message_id(&list(a)[1..]);
            let mut message = text_message(id, 100 + id.id, text(&a[3]));
            message.data.thread = a[4].as_i64();
            tx.add_messages(vec![message]);
        }
        "presence" => tx.set_presence(peer(), IDENTITY_PRESENCE.object(&a[2])),
        "cached" => {
            let peers: BTreeSet<_> = list(&a[2]).iter().map(long).collect();
            let messages: BTreeSet<_> = list(&a[3]).iter().map(|id| [long(&id[0]), long(&id[1])]).collect();
            let messages: Vec<_> = messages.into_iter().flatten().collect();
            tx.update_cached_peer_data(peer(), |_| Some(IDENTITY_CACHE.object(&json!([peers, messages]))));
        }
        "delete" => tx.delete_messages(&[message_id(&list(a)[1..])], |_| {}),
        "current" => tx.set_notification_settings(peer(), IDENTITY_SETTINGS.object(&a[2])),
        "pending" => {
            let settings = a[2].as_i64().map(|_| IDENTITY_SETTINGS.object(&a[2]));
            tx.set_pending_notification_settings(peer(), settings);
        }
        "resetSettings" => tx.reset_notification_settings(&IDENTITY_SETTINGS.object(&a[1])),
        "settings" => {
            let entry = tx.tables().peers.notifications.get(peer());
            reads.push(json!([settings_value(entry.effective()), settings_value(entry.pending.as_ref())]));
        }
        "unread" => {
            let position = ReadPosition::Ids { incoming: 0, outgoing: 0, known: 0 };
            let state = ReadState { position, count: int(&a[2]), is_marked_unread: false };
            tx.reset_read_states(&[(peer(), [(0, state)].into())].into());
        }
        "inexactStory" => tx.set_inexact_top_story(peer(), int(&a[2]), a[3] == true),
        "clearStory" => tx.clear_inexact_top_story(peer()),
        "seenStory" => {
            let state = a[2].as_i64().map(|_| PeerStoryState { entry: vec![0], max_seen_id: int(&a[2]) });
            tx.set_peer_story_state(peer(), state.as_ref());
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
    fn change_identities(&mut self, actions: &[Value]) -> Result<Vec<Value>, Error> {
        self.postbox.transaction(|tx| {
            let mut reads = Vec::new();
            actions.iter().for_each(|a| step(tx, a, &mut reads));
            reads
        })
    }

    pub fn identity(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        if text(&op[1]) == "tx" {
            return self.change_identities(&op[2..]);
        }
        let keys: Vec<_> = list(&op[2]).iter().map(view_key).collect();
        let fields = |view: &CombinedView| view.parts().iter().map(part_fields).collect();
        let (id, samples) = self.sample(|tables| CombinedView::new(tables, &keys), fields)?;
        let mut output = vec![json!(samples.take())];
        for actions in &op[3..] {
            let reads = self.change_identities(list(actions))?;
            output.push(json!([reads, samples.take()]));
        }
        self.postbox.unwatch(id);
        Ok(output)
    }
}

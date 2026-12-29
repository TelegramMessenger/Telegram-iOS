use postbox_core::history_entries::HoleDirection;
use postbox_core::holes::HolePlace;
use postbox_core::host::{MediaInfo, Object};
use postbox_core::ids::{MediaId, MessageId, MessageIndex, PeerId};
use postbox_core::interest_view::{InterestKey, InterestMedia, InterestView};
use postbox_core::message::flags;
use postbox_core::postbox::{Error, Transaction};
use postbox_core::read_states::{ReadPosition, ReadState};
use serde_json::{json, Value};

use crate::fixtures::{cached_data, media, text_message};
use crate::objects::{value, PEER, SHARED_MEDIA};
use crate::{int, list, long, text, unsupported, Probe};

const CHAT: PeerId = PeerId { namespace: 0, id: 614 };
const CHANNEL: PeerId = PeerId { namespace: 3, id: 615 };
const AUTHOR: PeerId = PeerId { namespace: 0, id: 616 };
const SHARED: MediaId = MediaId { namespace: 57, id: 11 };

fn shared(label: &Value, peer: i64) -> Object {
    SHARED_MEDIA.object(&json!([label, peer]))
}

pub fn shared_info(fields: &Value) -> MediaInfo {
    let Some(peer) = fields[1].as_i64() else { return MediaInfo::default() };
    MediaInfo { id: Some(SHARED), peers: vec![PeerId::from_i64(peer)], ..MediaInfo::default() }
}

fn snapshot(view: &InterestView) -> Value {
    let hole = view.hole().map(|hole| match hole.direction {
        HoleDirection::Around(id) => vec![id],
        HoleDirection::Range { start, end } => vec![start, end],
    });
    let row = |item: &InterestMedia| {
        let label = &value(&item.media)[0];
        let peers: Vec<_> = media(&item.media).peers.iter().map(|peer| peer.to_i64()).collect();
        json!([item.index.id.id, label, peers, item.is_author_contact])
    };
    let is_ordered: Vec<_> = view.media().windows(2).map(|pair| pair[0].index < pair[1].index).collect();
    json!([hole, view.media().iter().map(row).collect::<Vec<_>>(), is_ordered])
}

fn put_media(tx: &mut Transaction, id: impl Fn(i32) -> MessageId) {
    for (peer, title) in [(CHAT, "Room"), (AUTHOR, "Sender")] {
        tx.update_peer(peer, |_| Some(PEER.object(&json!([peer.to_i64(), title]))));
    }
    tx.replace_contacts([AUTHOR].into());
    let shared = || shared(&json!("old"), 620);
    let media = [Vec::new(), vec![SHARED_MEDIA.object(&json!(["inline"])), shared()], vec![shared()]];
    let messages = (1..).zip(media).map(|(number, media)| {
        let mut message = text_message(id(number), number * 10, "media");
        message.data.flags = flags::INCOMING;
        message.data.author = Some(if number == 2 { AUTHOR } else { CHAT });
        message.media = media;
        message
    });
    tx.add_messages(messages.collect());
    let anchor = MessageIndex { id: id(2), timestamp: 20 };
    let position = ReadPosition::Indices { incoming: anchor, outgoing: anchor };
    let state = ReadState { position, count: 1, is_marked_unread: false };
    tx.reset_read_states(&[(CHAT, [(0, state)].into())].into());
}

impl Probe {
    pub fn interest(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let mode = text(&op[1]);
        let peer = if mode == "loading" { CHANNEL } else { CHAT };
        let id = |id: i32| MessageId { peer, namespace: 0, id };
        self.postbox.transaction(|tx| match mode {
            "media" => put_media(tx, id),
            "loading" => {
                let state = ReadState::ids(3, 3, 5, 2, false);
                tx.reset_read_states(&[(peer, [(0, state)].into())].into());
            }
            "associated" => {
                let earlier = MessageId { peer: CHANNEL, namespace: 0, id: 4 };
                let data = cached_data(json!([CHANNEL.to_i64()]), Some(earlier));
                tx.update_cached_peer_data(peer, |_| Some(data));
            }
            name => unsupported(&format!("interestedge {name}")),
        })?;
        let key = InterestKey { peer, thread: None, namespace: 0, count: 10 };
        let (view, samples) = self.sample(|tables| InterestView::new(tables, key), snapshot)?;
        let mut output = vec![json!(samples.take())];
        if mode == "media" {
            output.push(self.postbox.read(|tables| {
                let has_media = |number| tables.message(id(number)).is_some_and(|message| !message.media.is_empty());
                json!([1, 2, 3].map(has_media))
            })?);
        }
        for a in list(&op[2]) {
            self.postbox.transaction(|tx| match text(&a[0]) {
                "patch" => {
                    tx.replace_contacts([].into());
                    tx.update_media(SHARED, Some(&shared(&a[1], long(&a[2]))));
                }
                "close" => {
                    let range = int(&a[1])..=int(&a[2]);
                    tx.close_history_range(&HolePlace::everywhere(CHANNEL, 0, None), &range);
                }
                name => unsupported(&format!("interestedge {name}")),
            })?;
            output.push(json!(samples.take()));
        }
        self.postbox.unwatch(view);
        Ok(output)
    }
}

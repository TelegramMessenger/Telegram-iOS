use postbox_core::chat_list::ChatInclusion;
use postbox_core::holes::HolePlace;
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::postbox::{Error, Transaction};
use postbox_core::threads::ThreadInfo;
use serde_json::{json, Value};

use crate::fixtures::text_message;
use crate::objects::PEER;
use crate::{bytes, hex, int, long, text, unsupported, Probe};

fn peer(value: &Value) -> PeerId {
    PeerId::from_i64(text(value).parse().expect("peer id"))
}

fn sequence(value: &Value) -> u64 {
    text(value).parse().expect("sequence")
}

fn step(tx: &mut Transaction, a: &[Value], reads: &mut Vec<Value>) {
    let history = || (peer(&a[1]), int(&a[2]));
    let id = |id: &Value| MessageId { peer: peer(&a[1]), namespace: int(&a[2]), id: int(id) };
    let range = || int(&a[3])..=int(&a[4]);
    match text(&a[0]) {
        "peers" => {
            for name in &a[1..] {
                tx.update_peer(peer(name), |_| Some(PEER.object(&json!([peer(name).to_i64(), name]))));
            }
        }
        "put" => {
            let mut message = text_message(id(&a[3]), int(&a[4]), "transaction fixture");
            message.data.thread = a[5].as_i64();
            tx.add_messages(vec![message]);
        }
        "inclusion" => {
            let inclusion = a[2].as_i64().map_or(ChatInclusion::Excluded, |_| ChatInclusion::Included {
                group: int(&a[2]),
                pin: a[3].as_u64().map(|pin| pin as u16),
                minimum: None,
            });
            tx.set_chat_inclusion(peer(&a[1]), inclusion);
        }
        "get-inclusion" => reads.push(match tx.chat_inclusion(peer(&a[1])) {
            ChatInclusion::Excluded => Value::Null,
            ChatInclusion::Included { group, pin, .. } => json!([group, pin]),
        }),
        "pins" => {
            let pinned = tx.pinned_chats(int(&a[1]));
            reads.push(pinned.iter().map(|peer| peer.to_i64().to_string()).collect());
        }
        "hole-mark" => reads.push(json!(tx.hole_additions().to_string())),
        "hole-since" => reads.push(json!(tx.has_added_hole(history(), &range(), sequence(&a[5])))),
        "add-hole" => {
            let place = HolePlace::everywhere(peer(&a[1]), int(&a[2]), a[6].as_i64());
            (0..long(&a[5])).for_each(|_| tx.add_hole(&place, &range()));
        }
        "reset-custom" => tx.reset_custom_tag_holes(),
        "thread-count" => {
            let top = MessageIndex { id: id(&a[5]), timestamp: int(&a[6]) };
            let after = a[4].as_i64().map(|after| after as i32);
            reads.push(json!(after.and_then(|after| tx.thread_message_count(history(), long(&a[3]), after, top))));
        }
        "set-thread" => {
            let info = a[3].as_str().map(|_| ThreadInfo {
                data: bytes(&a[3]),
                unread: 0,
                is_marked_unread: false,
                muted_until: None,
                max_outgoing_read: 0,
            });
            tx.set_thread_info(peer(&a[1]), long(&a[2]), info);
        }
        "get-thread" => {
            reads.push(json!(tx.thread_info(peer(&a[1]), long(&a[2])).map(|info| hex(&info.data))));
        }
        "threads" => {
            let mut threads: Vec<_> =
                tx.tables().threads.items(peer(&a[1]), 0).iter().map(|item| item.thread).collect();
            threads.sort_unstable();
            reads.push(json!(threads));
        }
        "stored" => {
            let id = tx.tables().history.at_timestamp(peer(&a[1]), int(&a[2]), int(&a[3]));
            reads.push(json!(id.map(|id| id.id)));
        }
        "top" => {
            let top = tx.tables().history.top_by_id(peer(&a[1]));
            reads.push(json!(top.map(|top| [top.id.namespace, top.id.id, top.timestamp])));
        }
        name => unsupported(&format!("txextra {name}")),
    }
}

impl Probe {
    pub fn transactions(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        self.postbox.transaction(|tx| {
            let mut reads = Vec::new();
            op[1..].iter().for_each(|a| step(tx, crate::list(a), &mut reads));
            reads
        })
    }
}

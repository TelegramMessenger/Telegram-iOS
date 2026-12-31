use postbox_core::holes::HolePlace;
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::message_lists::{MessageList, Start};
use postbox_core::postbox::{Error, Transaction};
use serde_json::{json, Value};

use crate::fixtures::text_message;
use crate::tag_checks::location;
use crate::{int, list, long, text, unsupported, Probe};

const CHAT: PeerId = PeerId { namespace: 0, id: 9500 };
const TAG: u32 = 2;

fn index(value: &Value) -> Option<MessageIndex> {
    let index = |pair: &Vec<Value>| MessageIndex {
        id: MessageId { peer: CHAT, namespace: 0, id: int(&pair[0]) },
        timestamp: int(&pair[1]),
    };
    value.as_array().map(index)
}

fn ids(indices: Vec<MessageIndex>) -> Vec<i32> {
    indices.into_iter().map(|index| index.id.id).collect()
}

fn listed(tx: &Transaction, thread: i64, tag: Option<u32>) -> MessageList {
    tx.tables().history.list(CHAT, 0, Some(thread), tag)
}

fn perform(tx: &mut Transaction, a: &[Value]) -> Option<Value> {
    let thread = long(&a[1]);
    let place = HolePlace::everywhere(CHAT, 0, Some(thread));
    let [all, tagged] = [None, Some(TAG)].map(|tag| listed(tx, thread, tag));
    let limit = |place: usize| int(&a[place]) as usize;
    Some(match text(&a[0]) {
        "put" => {
            let id = MessageId { peer: CHAT, namespace: int(&a[3]), id: int(&a[2]) };
            let mut message = text_message(id, int(&a[4]), "row");
            message.data.thread = Some(thread);
            message.data.tags = int(&a[5]) as u32;
            tx.add_messages(vec![message]);
            return None;
        }
        "hole" => {
            tx.add_hole(&place, &(int(&a[2])..=int(&a[3])));
            return None;
        }
        "sides" => {
            let start = Start { index: index(&a[2]), is_inclusive: a[3] == true };
            let limit = limit(4);
            json!([
                ids(all.earlier(start, None, limit)),
                ids(all.later(start, limit)),
                ids(tagged.earlier(start, index(&a[5]), limit)),
                ids(tagged.later(start, limit))
            ])
        }
        "ranges" => {
            let range = int(&a[2])..=int(&a[3]);
            json!([all, tagged]
                .map(|list| { ids(list.in_id_range(&range, index(&a[4]), index(&a[5]), a[6] == true, limit(7))) }))
        }
        "location" => location(&tagged, index(&a[2])),
        "overview" => {
            let history = &tx.tables().history;
            let top = [0, 1].into_iter().filter_map(|space| history.lists.thread(CHAT, space, thread).latest()).max();
            let threads = history.lists.thread_ids(CHAT, 0);
            let mut tagged: Vec<_> =
                threads.into_iter().flat_map(|thread| ids(listed(tx, thread, Some(TAG)).all())).collect();
            tagged.sort_unstable();
            json!([all.count(None, None), top.map(|top| top.id.namespace), top.map(|top| top.id.id), tagged])
        }
        "floor" => json!(tx.thread_start_above_holes(&place)),
        name => unsupported(&format!("threadgaps {name}")),
    })
}

impl Probe {
    pub fn thread_gaps(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        if op[1] == "info" {
            return self.threads(&[&[op[0].clone(), json!(0)], &op[1..]].concat());
        }
        let mut reads = Vec::new();
        for a in op[1..].iter().map(list) {
            if a[0] == "random" {
                let indices = self.postbox.transaction(|tx| listed(tx, long(&a[1]), Some(TAG)).all())?;
                let found = self.random_message(&indices, (CHAT, 0), &a[2], &a[3])?;
                reads.push(json!(found.map(|index| index.id.id)));
            } else {
                reads.extend(self.postbox.transaction(|tx| perform(tx, a))?);
            }
        }
        Ok(reads)
    }
}

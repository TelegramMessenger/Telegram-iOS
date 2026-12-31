use postbox_core::history_holes::{HistoryPart, MessageNamespaces};
use postbox_core::ids::{MessageId, PeerId};
use postbox_core::postbox::{Error, Postbox};
use postbox_core::recent_messages::{uptime, DeletedMessages, EditedMessages};
use serde_json::{json, Value};

use crate::history_checks::{message, user};
use crate::unsupported;

const CHAT: PeerId = PeerId { namespace: 0, id: 900 };
const OTHER: PeerId = PeerId { namespace: 0, id: 901 };

fn at(peer: PeerId, id: i32) -> MessageId {
    MessageId { peer, namespace: 0, id }
}

fn chat(id: i32) -> MessageId {
    at(CHAT, id)
}

fn other(id: i32) -> MessageId {
    at(OTHER, id)
}

fn deleted(name: &str) -> Vec<Value> {
    let has = |record: &DeletedMessages, id, now| json!(record.contains(id, false, now));
    let has_global = |record: &DeletedMessages, id, now| json!(record.contains(id, true, now));
    let limited = |capacity| DeletedMessages::new(300.0, capacity, 10);
    let mut record = limited(if name == "rerecord" { 2 } else { 3 });
    let everything = || {
        let mut record = limited(100);
        record.add_messages(&[chat(5)], 0.0);
        record.add_global_ids(&[7], 0.0);
        record.add_range(CHAT, 0, 20..=30, 0.0);
        record
    };
    match name {
        "records" => {
            let record = everything();
            let next_space = MessageId { namespace: 1, ..chat(25) };
            let mut reads: Vec<_> = [chat(5), chat(6), other(5)].map(|id| has(&record, id, 0.0)).into();
            reads.push(has_global(&record, other(7), 0.0));
            let ids = [7, 20, 25, 30, 19, 31].map(chat).into_iter().chain([other(25), next_space]);
            reads.extend(ids.map(|id| has(&record, id, 0.0)));
            reads
        }
        "expire" => {
            let mut record = everything();
            let all = |now| {
                json!([has(&record, chat(5), now), has_global(&record, chat(7), now), has(&record, chat(25), now)])
            };
            let (before, after) = (all(299.0), all(300.0));
            record.add_messages(&[chat(6)], 300.0);
            vec![before, after, json!([has(&record, chat(6), 300.0), has(&record, chat(5), 300.0)])]
        }
        "capacity" => {
            record.add_messages(&[1, 2, 3].map(chat), 0.0);
            record.add_messages(&[chat(4)], 0.0);
            let first = json!([1, 2, 4].map(|id| has(&record, chat(id), 0.0)));
            record.add_global_ids(&[9], 0.0);
            let second = [has(&record, chat(2), 0.0), has(&record, chat(3), 0.0), has_global(&record, chat(9), 0.0)];
            vec![first, json!(second)]
        }
        "rerecord" => {
            [1, 2, 1].iter().for_each(|id| record.add_messages(&[chat(*id)], 0.0));
            let first = json!([1, 2].map(|id| has(&record, chat(id), 0.0)));
            record.add_messages(&[chat(3)], 0.0);
            let second = json!([2, 1, 3].map(|id| has(&record, chat(id), 0.0)));
            let mut aged = limited(100);
            for (id, now) in [(1, 0.0), (1, 200.0), (2, 301.0)] {
                aged.add_messages(&[chat(id)], now);
            }
            vec![first, second, has(&aged, chat(1), 301.0), has(&aged, chat(1), 500.0)]
        }
        "forget-chat" => {
            let mut record = everything();
            record.add_messages(&[other(5)], 0.0);
            record.add_range(OTHER, 0, 20..=30, 0.0);
            record.forget(CHAT);
            let mut left = [chat(5), chat(25), other(5), other(25)].map(|id| has(&record, id, 0.0)).to_vec();
            left.push(has_global(&record, chat(7), 0.0));
            record.add_messages(&[chat(5)], 0.0);
            vec![json!(left), has(&record, chat(5), 0.0)]
        }
        "forgotten-capacity" => {
            record.add_messages(&[chat(1)], 0.0);
            record.add_messages(&[other(1), other(2)], 0.0);
            record.forget(OTHER);
            record.add_messages(&[chat(2), chat(3)], 0.0);
            [chat(1), chat(2), chat(3), other(1)].map(|id| has(&record, id, 0.0)).into()
        }
        name => unsupported(&format!("recent-del-{name}")),
    }
}

fn edited(name: &str) -> Vec<Value> {
    let mut record = EditedMessages::new(300.0, 100);
    let text = |record: &EditedMessages, id, now| json!(record.edit(id, 0.0, now).map(|edit| &edit.data.text));
    let part = |record: &EditedMessages, id, part, since, now| {
        json!(record.part(id, part, since, now).map(|part| String::from_utf8_lossy(part).into_owned()))
    };
    match name {
        "latest" => {
            record.add(message(CHAT, 5, 1005, "first"), 0.0);
            record.add(message(CHAT, 5, 1005, "second"), 0.0);
            [chat(5), chat(6), other(5)].map(|id| text(&record, id, 0.0)).into()
        }
        "parts" => {
            record.add_part(chat(5), 0, b"a".to_vec(), 1000.0);
            record.add_part(chat(5), 1, b"poll".to_vec(), 1000.0);
            let first = json!([
                part(&record, chat(5), 0, 1000.0, 1000.0),
                part(&record, chat(5), 1, 0.0, 1000.0),
                part(&record, chat(6), 0, 0.0, 1000.0),
                part(&record, chat(5), 0, 1000.5, 1000.0),
                text(&record, chat(5), 1000.0)
            ]);
            record.add(message(CHAT, 5, 1005, "edited"), 1001.0);
            let second = json!([0, 1].map(|number| part(&record, chat(5), number, 0.0, 1001.0)));
            record.add_part(chat(5), 0, b"b".to_vec(), 1002.0);
            vec![first, second, part(&record, chat(5), 0, 0.0, 1002.0), part(&record, chat(5), 0, 0.0, 1302.0)]
        }
        name => unsupported(&format!("recent-edit-{name}")),
    }
}

fn deleted_in(postbox: &mut Postbox, forgets: bool) -> Result<Vec<Value>, Error> {
    let messages = [1, 2, 3].map(|id| message(CHAT, id, 1000 + id, &format!("m{id}")));
    postbox.transaction(|tx| tx.add_messages(messages.into()))?;
    postbox.transaction(|tx| {
        if forgets {
            let part = HistoryPart { peer: CHAT, thread: None, timestamps: None, namespaces: MessageNamespaces::All };
            tx.clear_history(&part, |_| {});
            tx.forget_deleted_messages(CHAT);
        } else {
            tx.delete_messages(&[chat(2), chat(50)], |_| {});
        }
    })?;
    postbox.transaction(|tx| {
        let mut ids = vec![1, 2, 3, 50, 51];
        ids.retain(|id| tx.was_message_deleted_recently(chat(*id)));
        vec![json!(ids)]
    })
}

fn edited_in(postbox: &mut Postbox) -> Result<Vec<Value>, Error> {
    let requested = uptime();
    postbox.transaction(|tx| tx.record_message_edit(message(user(900), 5, 1005, "edited")))?;
    let later = uptime() + 1.0;
    postbox.transaction(|tx| {
        let text = |since| json!(tx.recent_message_edit(chat(5), since).map(|edit| edit.data.text));
        vec![text(requested), text(later)]
    })
}

pub fn run(postbox: &mut Postbox, name: &str) -> Result<Vec<Value>, Error> {
    match name {
        "del-delete-messages" => deleted_in(postbox, false),
        "del-tx-forget" => deleted_in(postbox, true),
        "edit-tx" => edited_in(postbox),
        name => match name.split_once('-') {
            Some(("del", name)) => Ok(deleted(name)),
            Some(("edit", name)) => Ok(edited(name)),
            _ => unsupported(&format!("recent-{name}")),
        },
    }
}

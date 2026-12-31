use std::collections::BTreeMap;
use std::rc::Rc;

use crate::history::{MessageOperation, PeerOperations};
use crate::ids::{MessageId, PeerId};
use crate::key::Key;
use crate::message::flags;
use crate::postbox::Tables;
use crate::rendered_message::Message;
use crate::value_box::{TableSpec, ValueBox};

const WHOLE_CHAT: i64 = 0;

pub struct NewestIndexedTable {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
}

fn row_key(peer: PeerId, namespace: i32, thread: Option<i64>) -> Key {
    let key = Key::from_i64(peer.to_i64()).with_i32(namespace);
    match thread {
        Some(thread) => key.with_i64(thread),
        None => key,
    }
}

impl NewestIndexedTable {
    pub fn new(value_box: Rc<ValueBox>, id: i32) -> Self {
        Self { value_box, spec: TableSpec::compact(id) }
    }

    fn row(&self, peer: PeerId, namespace: i32, thread: Option<i64>) -> Option<MessageId> {
        let value = self.value_box.get(self.spec, &row_key(peer, namespace, thread))?;
        value.first_chunk().map(|id| MessageId { peer, namespace, id: i32::from_le_bytes(*id) })
    }

    pub fn get(&self, peer: PeerId, namespace: i32, thread: Option<i64>) -> Option<MessageId> {
        let whole_chat = || thread.is_none().then(|| self.row(peer, namespace, Some(WHOLE_CHAT))).flatten();
        self.row(peer, namespace, thread).or_else(whole_chat)
    }

    pub fn replay(&self, operations: &PeerOperations) {
        for operation in operations.values().flatten() {
            match operation {
                MessageOperation::Insert(message) if message.flags & flags::TOP_INDEXABLE != 0 => {
                    let MessageId { peer, namespace, id } = message.index.id;
                    if self.row(peer, namespace, message.thread).is_none_or(|newest| newest < message.index.id) {
                        for thread in [message.thread, Some(WHOLE_CHAT)] {
                            self.value_box.set(self.spec, &row_key(peer, namespace, thread), &id.to_le_bytes());
                        }
                    }
                }
                MessageOperation::Remove(removed) => {
                    for message in removed {
                        let MessageId { peer, namespace, .. } = message.index.id;
                        if self.row(peer, namespace, message.thread) == Some(message.index.id) {
                            for thread in [message.thread, Some(WHOLE_CHAT)] {
                                self.value_box.remove(self.spec, &row_key(peer, namespace, thread), false);
                            }
                        }
                    }
                }
                _ => {}
            }
        }
    }
}

pub(crate) type NewestIndexed = BTreeMap<i32, Option<Message>>;

impl Tables {
    pub(crate) fn newest_indexed(
        &self,
        peer: PeerId,
        thread: Option<i64>,
        namespaces: impl IntoIterator<Item = i32>,
    ) -> NewestIndexed {
        let newest = |namespace| match self.history.newest_indexed.get(peer, namespace, thread) {
            Some(id) => self.message(id).map(|message| (namespace, Some(message))),
            None => Some((namespace, None)),
        };
        namespaces.into_iter().filter_map(newest).collect()
    }

    pub(crate) fn replay_newest_indexed(&self, newest: &mut NewestIndexed, operations: &[MessageOperation]) -> bool {
        let mut has_newer = false;
        for operation in operations {
            match operation {
                MessageOperation::Insert(message) if message.flags & flags::TOP_INDEXABLE != 0 => {
                    let id = message.index.id;
                    let Some(current) = newest.get_mut(&id.namespace) else { continue };
                    if current.as_ref().is_none_or(|current| current.id() < id) {
                        *current = Some(self.render((**message).clone()));
                        has_newer = true;
                    }
                }
                MessageOperation::Remove(removed) => {
                    let is_removed = |id| removed.iter().any(|message| message.index.id == id);
                    for current in newest.values_mut() {
                        if current.as_ref().is_some_and(|current| is_removed(current.id())) {
                            *current = None;
                        }
                    }
                }
                _ => {}
            }
        }
        has_newer
    }
}

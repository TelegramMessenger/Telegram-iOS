use crate::counters::{CounterChanges, CounterKey};
use crate::history::HistoryTables;
use crate::host::Object;
use crate::ids::{MessageId, PeerId};
use crate::message::{NewMessage, StoredMessage};
use crate::seed::Seed;

pub(crate) struct CountedMessage {
    pub id: MessageId,
    pub kinds: i32,
    pub thread: Option<i64>,
    pub previous_kinds: i32,
    pub previous_thread: Option<i64>,
}

impl Seed {
    fn counts(&self, id: MessageId) -> bool {
        id.namespace == self.counter_namespace
    }
}

impl HistoryTables {
    fn counter_kinds(&self, id: MessageId, attributes: &[Object], media: &[Object]) -> i32 {
        if self.seed.counts(id) {
            self.host.counter_kinds(id, attributes, media)
        } else {
            0
        }
    }

    fn pending_read_kinds(&self, id: MessageId) -> i32 {
        let pending = self.seed.counter_pending_reads.iter();
        let is_pending = |(action, _): &(&u32, &i32)| self.pending_actions.action(id, **action).is_some();
        pending.filter(is_pending).fold(0, |kinds, (_, covered)| kinds | covered)
    }

    pub(crate) fn stored_counter_kinds(&self, message: &StoredMessage) -> i32 {
        let id = message.index.id;
        match self.counter_kinds(id, &message.attributes, &self.message_media(message)) {
            0 => 0,
            kinds => kinds & !self.pending_read_kinds(id),
        }
    }

    fn split_counter_kinds(
        &self,
        (id, thread): (MessageId, Option<i64>),
        (attributes, media): (&[Object], &[Object]),
        keys: &[CounterKey],
        changes: &mut CounterChanges,
    ) -> [i32; 2] {
        let kinds = self.counter_kinds(id, attributes, media);
        let kept_out = if kinds == 0 { 0 } else { kinds & self.pending_read_kinds(id) };
        let is_kept_out =
            |key: &&CounterKey| kept_out & key.kind != 0 && (key.thread.is_none() || key.thread == thread);
        for key in keys.iter().filter(is_kept_out) {
            self.counters.set_confirmed(key, false, changes);
            self.counters.touch(key, changes);
        }
        [kinds & !kept_out, kept_out]
    }

    pub(crate) fn keep_read_kinds_out(
        &self,
        message: &mut NewMessage,
        keys: &[CounterKey],
        changes: &mut CounterChanges,
    ) -> i32 {
        if keys.is_empty() && self.seed.counter_pending_reads.is_empty() {
            return 0;
        }
        let place = (message.index.id, message.data.thread);
        let version = (message.data.attributes.as_slice(), message.media.as_slice());
        let [kinds, kept_out] = self.split_counter_kinds(place, version, keys, changes);
        if kept_out != 0 {
            self.host.mark_counters_read(kept_out, &mut message.data.attributes, &mut message.media);
        }
        kinds
    }

    pub(crate) fn count_message(&self, message: &CountedMessage, keys: &[CounterKey], changes: &mut CounterChanges) {
        let CountedMessage { id, kinds, thread, previous_kinds, previous_thread } = *message;
        if !self.seed.counts(id) {
            return;
        }
        for key in keys {
            if key.thread.is_none() || key.thread == thread {
                let was_member = previous_kinds & key.kind != 0 && (key.thread.is_none() || previous_thread == thread);
                self.counters.set_member(key, id.id, kinds & key.kind != 0, was_member, changes);
            } else if key.thread == previous_thread {
                self.counters.delete(key, id.id, changes);
            }
        }
    }

    pub(crate) fn uncount_message(
        &self,
        id: MessageId,
        thread: Option<i64>,
        keys: &[CounterKey],
        changes: &mut CounterChanges,
    ) {
        for key in keys.iter().filter(|_| self.seed.counts(id)) {
            let is_in_place = key.thread.is_none() || key.thread == thread;
            if is_in_place || thread.is_none() && self.counters.has_recorded(key, id.id) {
                self.counters.delete(key, id.id, changes);
            }
        }
    }

    pub(crate) fn recount_media(
        &self,
        previous: &StoredMessage,
        message: &StoredMessage,
        changes: &mut CounterChanges,
    ) {
        let (id, thread) = (message.index.id, message.thread);
        let keys = self.counters.keys(id.peer);
        if keys.is_empty() {
            return;
        }
        let version = (message.attributes.as_slice(), self.message_media(message));
        let [kinds, _] = self.split_counter_kinds((id, thread), (version.0, &version.1), &keys, changes);
        let previous_kinds = if kinds == 0 { 0 } else { self.stored_counter_kinds(previous) };
        let message = CountedMessage { id, kinds, thread, previous_kinds, previous_thread: thread };
        self.count_message(&message, &keys, changes);
    }

    pub(crate) fn uncount_unstored(&self, peer: PeerId, ids: &[MessageId], changes: &mut CounterChanges) {
        let keys = self.counters.keys(peer);
        for id in ids.iter().filter(|id| !keys.is_empty() && !self.index.exists(**id)) {
            self.uncount_message(*id, None, &keys, changes);
        }
    }

    pub fn reset_counter(
        &self,
        key: &CounterKey,
        last_unknown: i32,
        count: (i32, bool),
        answer: &[i32],
        changes: &mut CounterChanges,
    ) {
        self.counters.reset(key, last_unknown, count.0, count.1, answer, changes);
        for id in answer {
            let id = MessageId { peer: key.peer, namespace: self.seed.counter_namespace, id: *id };
            let Some(message) = self.message(id) else { continue };
            if key.thread.is_none() || key.thread == message.thread {
                let kinds = self.counter_kinds(id, &message.attributes, &self.message_media(&message));
                self.counters.set_member(key, id.id, kinds & key.kind != 0, false, changes);
            }
        }
    }

    pub fn set_unstored_member(&self, key: &CounterKey, id: i32, is_member: bool, changes: &mut CounterChanges) {
        if !self.index.exists(MessageId { peer: key.peer, namespace: self.seed.counter_namespace, id }) {
            self.counters.set_member(key, id, is_member, false, changes);
        }
    }
}

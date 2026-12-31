use std::collections::BTreeMap;

use crate::ids::PeerId;
use crate::message::StoreMessage;
use crate::postbox::{Postbox, Transaction, ViewId};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MessageEvents {
    Stored,
    StoredOrUpdated,
}

type Run = dyn Fn(&mut Transaction, &[StoreMessage]);

pub(crate) struct MessageAction {
    pub id: ViewId,
    peer: PeerId,
    events: MessageEvents,
    run: Box<Run>,
}

impl Postbox {
    pub fn on_messages(
        &mut self,
        peer: PeerId,
        events: MessageEvents,
        run: impl Fn(&mut Transaction, &[StoreMessage]) + 'static,
    ) -> ViewId {
        let id = self.next_id();
        self.message_actions.push(MessageAction { id, peer, events, run: Box::new(run) });
        id
    }
}

impl Transaction<'_> {
    pub(crate) fn has_message_actions(&self, peer: PeerId) -> bool {
        self.message_actions.iter().any(|action| action.peer == peer)
    }

    pub(crate) fn messages_for_actions(&self, messages: &[StoreMessage]) -> BTreeMap<PeerId, Vec<StoreMessage>> {
        let mut chats: BTreeMap<_, Vec<_>> = BTreeMap::new();
        for message in messages.iter().filter(|message| self.has_message_actions(message.peer)) {
            chats.entry(message.peer).or_default().push(message.clone());
        }
        chats
    }

    pub(crate) fn run_message_actions(&mut self, peer: PeerId, messages: &[StoreMessage], events: MessageEvents) {
        let actions = self.message_actions.iter();
        for action in actions.filter(|action| action.peer == peer && action.events == events) {
            (action.run)(self, messages);
        }
    }
}

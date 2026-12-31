use std::cell::{Cell, RefCell};
use std::collections::BTreeMap;

use crate::chat_list::GroupId;
use crate::ids::PeerId;

#[derive(Default)]
pub struct ChatMarks {
    folder_changes: Cell<i64>,
    folders: RefCell<BTreeMap<PeerId, i64>>,
    pin_writes: Cell<i64>,
    pins: RefCell<BTreeMap<GroupId, (i64, Vec<PeerId>)>>,
}

fn advance(mark: &Cell<i64>) -> i64 {
    mark.set(mark.get() + 1);
    mark.get()
}

impl ChatMarks {
    pub fn note_folder_change(&self, peer: PeerId) {
        self.folders.borrow_mut().insert(peer, advance(&self.folder_changes));
    }

    pub fn folder_mark(&self) -> i64 {
        self.folder_changes.get()
    }

    pub fn is_folder_changed_since(&self, peer: PeerId, mark: i64) -> bool {
        self.folders.borrow().get(&peer).is_some_and(|change| *change > mark)
    }

    pub fn note_server_pins(&self, group: GroupId, peers: Vec<PeerId>) {
        self.pins.borrow_mut().insert(group, (advance(&self.pin_writes), peers));
    }

    pub fn server_pins_mark(&self) -> i64 {
        self.pin_writes.get()
    }

    pub fn server_pins_since(&self, group: GroupId, mark: i64) -> Option<Vec<PeerId>> {
        self.pins.borrow().get(&group).filter(|(write, _)| *write > mark).map(|(_, peers)| peers.clone())
    }
}

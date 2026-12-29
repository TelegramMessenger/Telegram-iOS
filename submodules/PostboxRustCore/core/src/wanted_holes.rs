use std::collections::BTreeSet;

use crate::chat_list::GroupId;
use crate::ids::MessageIndex;
use crate::postbox::{Postbox, ViewId};
use crate::thread_views::ThreadListHole;

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct WantedHoles {
    pub chats: BTreeSet<(GroupId, MessageIndex)>,
    pub threads: BTreeSet<ThreadListHole>,
}

impl Postbox {
    pub fn watch_wanted_holes<T: PartialEq + 'static>(
        &mut self,
        select: impl Fn(&WantedHoles) -> T + 'static,
        mut notify: impl FnMut(&T) + 'static,
    ) -> ViewId {
        let mut selected = select(&self.wanted_holes());
        notify(&selected);
        self.add_hole_watch(move |holes| {
            if crate::view::assign(&mut selected, select(holes)) {
                notify(&selected);
            }
        })
    }
}

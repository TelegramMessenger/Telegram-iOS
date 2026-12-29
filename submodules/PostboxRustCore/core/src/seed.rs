use std::collections::{BTreeMap, BTreeSet};

use crate::complete_history::CompleteHistory;
use crate::ids::{MessageIndex, PeerId};
use crate::key::Key;
use crate::postbox::Tables;
use crate::read_states::ReadState;

pub type HoleTags = BTreeMap<i32, BTreeMap<i32, BTreeSet<u32>>>;
type ThreadHoles = Box<dyn Fn(i32, Option<i64>) -> Vec<i32>>;
type InitialHistory = Box<dyn Fn(&Tables, PeerId, i32) -> CompleteHistory>;
type StoredHistory = Box<dyn Fn(&Tables, PeerId, i32, CompleteHistory) -> CompleteHistory>;

pub struct Seed {
    pub global_id_namespaces: BTreeSet<(i32, i32)>,
    pub text_index_namespaces: BTreeSet<i32>,
    pub summary_tags: u32,
    pub chat_namespaces: BTreeSet<i32>,
    pub default_read_states: BTreeMap<i32, ReadState>,
    pub chat_list_hole: Option<MessageIndex>,
    pub chat_group_hole: Option<MessageIndex>,
    pub validated_summary_namespaces: BTreeSet<i32>,
    pub topics_preference: Key,
    pub counter_namespace: i32,
    pub counter_pending_reads: BTreeMap<u32, i32>,
    pub tagged_counters: BTreeMap<i32, u32>,
    pub holes: HoleTags,
    pub upgraded_holes: HoleTags,
    pub thread_holes: ThreadHoles,
    pub tracked_histories: BTreeMap<i32, BTreeSet<i32>>,
    pub initial_complete_history: InitialHistory,
    pub stored_complete_history: StoredHistory,
}

impl Default for Seed {
    fn default() -> Self {
        Self {
            global_id_namespaces: BTreeSet::new(),
            text_index_namespaces: BTreeSet::new(),
            summary_tags: 0,
            chat_namespaces: BTreeSet::new(),
            default_read_states: BTreeMap::new(),
            chat_list_hole: None,
            chat_group_hole: None,
            validated_summary_namespaces: BTreeSet::new(),
            topics_preference: Key::new(),
            counter_namespace: 0,
            counter_pending_reads: BTreeMap::new(),
            tagged_counters: BTreeMap::new(),
            holes: HoleTags::new(),
            upgraded_holes: HoleTags::new(),
            thread_holes: Box::new(|_, _| Vec::new()),
            tracked_histories: BTreeMap::new(),
            initial_complete_history: Box::new(|_, _, _| CompleteHistory::Unknown),
            stored_complete_history: Box::new(|_, _, _, stored| stored),
        }
    }
}

impl Seed {
    pub fn has_global_ids(&self, peer: PeerId, namespace: i32) -> bool {
        self.global_id_namespaces.contains(&(peer.namespace, namespace))
    }

    pub fn hole_tags(&self, peer: PeerId, namespace: i32) -> impl Iterator<Item = u32> + '_ {
        self.holes.get(&peer.namespace).and_then(|tags| tags.get(&namespace)).into_iter().flatten().copied()
    }

    pub fn has_holes(&self, peer: PeerId, namespace: i32) -> bool {
        self.holes.get(&peer.namespace).is_some_and(|tags| tags.contains_key(&namespace))
    }

    pub fn tracks_history(&self, peer: PeerId, namespace: i32) -> bool {
        self.tracked_histories.get(&peer.namespace).is_some_and(|namespaces| namespaces.contains(&namespace))
    }

    pub fn thread_hole_namespaces(&self, peer: PeerId, thread: Option<i64>) -> Vec<i32> {
        (self.thread_holes)(peer.namespace, thread)
    }

    pub fn has_thread_holes(&self, peer: PeerId, thread: Option<i64>, namespace: i32) -> bool {
        self.thread_hole_namespaces(peer, thread).contains(&namespace)
    }
}

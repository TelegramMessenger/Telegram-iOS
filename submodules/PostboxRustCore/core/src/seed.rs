use std::collections::BTreeSet;

use crate::ids::PeerId;

#[derive(Debug, Clone, Default)]
pub struct Seed {
    pub global_id_namespaces: BTreeSet<(i32, i32)>,
    pub text_index_namespaces: BTreeSet<i32>,
}

impl Seed {
    pub fn has_global_ids(&self, peer: PeerId, namespace: i32) -> bool {
        self.global_id_namespaces.contains(&(peer.namespace, namespace))
    }
}

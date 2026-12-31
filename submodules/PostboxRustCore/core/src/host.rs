pub type Object = Vec<u8>;

pub trait Host {
    fn collection_item_index_keys(&self, item: &[u8]) -> Vec<Vec<u8>>;
}

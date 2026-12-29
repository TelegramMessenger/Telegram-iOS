use std::rc::Rc;

use crate::ids::{MessageId, PeerId};
use crate::message::single_tags;
use crate::value_box::ValueBox;

pub struct TextIndex {
    value_box: Rc<ValueBox>,
    id: i32,
}

fn collection(peer: PeerId) -> String {
    format!("p{}", peer.to_i64() as u64)
}

fn item(id: MessageId) -> String {
    format!("{}a{}b{}", collection(id.peer), id.namespace as u32, id.id as u32)
}

fn tag_list(tags: u32) -> String {
    single_tags(tags).map(|tag| format!("t{tag}")).collect::<Vec<_>>().join(" ")
}

fn read_item(item: &str) -> Option<MessageId> {
    let (peer, rest) = item.strip_prefix('p')?.split_once('a')?;
    let (namespace, id) = rest.split_once('b')?;
    let peer = PeerId::from_i64(peer.parse::<u64>().ok()? as i64);
    Some(MessageId { peer, namespace: namespace.parse::<u32>().ok()? as i32, id: id.parse::<u32>().ok()? as i32 })
}

const MARKS: [(u32, u32); 22] = [
    (0x0300, 0x036f),
    (0x0483, 0x0489),
    (0x0591, 0x05bd),
    (0x05bf, 0x05bf),
    (0x05c1, 0x05c2),
    (0x05c4, 0x05c5),
    (0x05c7, 0x05c7),
    (0x0610, 0x061a),
    (0x064b, 0x065f),
    (0x0670, 0x0670),
    (0x06d6, 0x06dc),
    (0x06df, 0x06e4),
    (0x06e7, 0x06e8),
    (0x06ea, 0x06ed),
    (0x0e47, 0x0e4e),
    (0x0ec8, 0x0ecd),
    (0x135d, 0x135f),
    (0x1ab0, 0x1aff),
    (0x1dc0, 0x1dff),
    (0x20d0, 0x20ff),
    (0xfe00, 0xfe0f),
    (0xfe20, 0xfe2f),
];

fn is_mark(symbol: char) -> bool {
    let code = u32::from(symbol);
    let is_indic = (0x0900..0x0e00).contains(&code) && matches!(code & 0x7f, 0x3c | 0x4d);
    is_indic || MARKS.iter().any(|(first, last)| (*first..=*last).contains(&code))
}

fn query(text: &str) -> String {
    let mut query = String::with_capacity(text.len() + 1);
    let mut is_word = true;
    for symbol in text.chars() {
        match is_mark(symbol) {
            true if !is_word => continue,
            true => {}
            false => is_word = symbol.is_alphanumeric(),
        }
        query.push(if is_word { symbol } else { ' ' });
    }
    if !query.is_empty() {
        query.push('*');
    }
    query
}

impl TextIndex {
    pub fn new(value_box: Rc<ValueBox>, id: i32) -> Self {
        Self { value_box, id }
    }

    pub fn add(&self, id: MessageId, text: &str, tags: u32) {
        self.value_box.text_set(self.id, &collection(id.peer), &item(id), text, &tag_list(tags));
    }

    pub fn remove(&self, ids: impl IntoIterator<Item = MessageId>) {
        let items: Vec<_> = ids.into_iter().map(item).collect();
        self.value_box.text_remove(self.id, &items, true);
    }

    pub fn search(&self, peer: Option<PeerId>, text: &str, tags: Option<u32>) -> Vec<MessageId> {
        let (peer, tags) = (peer.map(collection), tags.map(tag_list));
        let mut ids = Vec::new();
        self.value_box.text_match(self.id, peer.as_deref(), &query(text), tags.as_deref(), |_, item| {
            ids.extend(read_item(item));
            true
        });
        ids
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_query_keeps_words_and_their_marks() {
        assert_eq!(query(""), "");
        assert_eq!(query("cafe\u{301} \"x\""), "cafe\u{301}  x *");
        assert_eq!(query("हिन्दी"), "हिन्दी*");
        assert_eq!(query("\u{2764}\u{fe0f}a"), " a*");
    }

    #[test]
    fn an_item_names_its_message() {
        let id = MessageId { peer: PeerId { namespace: 3, id: -5 }, namespace: 1, id: -7 };
        assert_eq!(read_item(&item(id)), Some(id));
        assert_eq!(read_item("p1a2"), None);
    }
}

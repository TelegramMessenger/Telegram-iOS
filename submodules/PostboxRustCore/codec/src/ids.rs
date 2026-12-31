use std::cmp::Ordering;
use std::fmt;

const LARGEST_NAMESPACE: i32 = 7;
const LARGEST_ID: i64 = i32::MAX as i64;
const EMPTY_LARGEST: i64 = 0x7fff_ffff << 32;
const LARGEST_NAMESPACE_OF_INDEX: i32 = i8::MAX as i32;

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Debug, Default)]
pub struct PeerId {
    pub namespace: i32,
    pub id: i64,
}

impl PeerId {
    pub const ZERO: PeerId = PeerId { namespace: 0, id: 0 };
    pub const MAX: PeerId = PeerId { namespace: LARGEST_NAMESPACE, id: LARGEST_ID };

    pub fn new(namespace: i32, id: i64) -> Option<PeerId> {
        let fits = (0..=LARGEST_NAMESPACE).contains(&namespace) && (i64::from(i32::MIN)..1 << 61).contains(&id);
        fits.then_some(PeerId { namespace, id })
    }

    pub fn from_i64(value: i64) -> PeerId {
        if value == EMPTY_LARGEST {
            return PeerId { namespace: LARGEST_NAMESPACE, id: 0 };
        }
        let bits = value as u64;
        let (namespace, low, high) = ((bits >> 32) as i32 & LARGEST_NAMESPACE, bits as u32, bits >> 35);
        if namespace == 3 && high == 0 {
            return PeerId { namespace, id: i64::from(low as i32) };
        }
        PeerId { namespace, id: (high << 32) as i64 | i64::from(low) }
    }

    pub fn to_i64(self) -> i64 {
        if self.namespace == LARGEST_NAMESPACE && self.id == 0 {
            return EMPTY_LARGEST;
        }
        let id = match self.id {
            id @ ..0 => u64::from(i32::try_from(id).expect("a negative id has 32 bits") as u32),
            id => id as u64,
        };
        let namespace = (self.namespace & LARGEST_NAMESPACE) as u64;
        ((id >> 32) << 35 | namespace << 32 | id & 0xffff_ffff) as i64
    }

    pub fn predecessor(self) -> PeerId {
        match self {
            PeerId { namespace: 0, id: 0 } => self,
            PeerId { namespace, id: 0 } => PeerId { namespace: namespace - 1, id: LARGEST_ID },
            PeerId { namespace, id } => PeerId::new(namespace, id - 1).unwrap_or(self),
        }
    }

    pub fn successor(self) -> PeerId {
        match self {
            PeerId { namespace: LARGEST_NAMESPACE, id: LARGEST_ID } => self,
            PeerId { namespace, id: LARGEST_ID } => PeerId { namespace: namespace + 1, id: 0 },
            PeerId { namespace, id } => PeerId { namespace, id: id.saturating_add(1) },
        }
    }
}

impl fmt::Display for PeerId {
    fn fmt(&self, output: &mut fmt::Formatter) -> fmt::Result {
        write!(output, "{}:Id(rawValue: {})", self.namespace, self.id)
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug, Default)]
pub struct MessageId {
    pub peer: PeerId,
    pub namespace: i32,
    pub id: i32,
}

impl MessageId {
    pub fn to_bytes(self) -> [u8; 16] {
        let mut bytes = [0; 16];
        bytes[..8].copy_from_slice(&self.peer.to_i64().to_le_bytes());
        bytes[8..12].copy_from_slice(&self.namespace.to_le_bytes());
        bytes[12..].copy_from_slice(&self.id.to_le_bytes());
        bytes
    }

    pub fn from_bytes(bytes: &[u8; 16]) -> MessageId {
        let value = u128::from_le_bytes(*bytes);
        MessageId { peer: PeerId::from_i64(value as i64), namespace: (value >> 64) as i32, id: (value >> 96) as i32 }
    }

    pub fn text(self) -> String {
        format!("p{}a{}b{}", self.peer.to_i64() as u64, self.namespace as u32, self.id as u32)
    }

    pub fn from_text(text: &str) -> Option<MessageId> {
        let (peer, rest) = text.strip_prefix('p')?.split_once('a')?;
        let (namespace, id) = rest.split_once('b')?;
        Some(MessageId {
            peer: PeerId::from_i64(number::<u64>(peer)? as i64),
            namespace: number::<u32>(namespace)? as i32,
            id: number::<u32>(id)? as i32,
        })
    }
}

impl fmt::Display for MessageId {
    fn fmt(&self, output: &mut fmt::Formatter) -> fmt::Result {
        write!(output, "{}:{}_{}", self.peer, self.namespace, self.id)
    }
}

fn number<T: TryFrom<i128>>(text: &str) -> Option<T> {
    text.parse::<i128>().ok()?.try_into().ok()
}

impl Ord for MessageId {
    fn cmp(&self, other: &Self) -> Ordering {
        (self.namespace, self.id, self.peer).cmp(&(other.namespace, other.id, other.peer))
    }
}

impl PartialOrd for MessageId {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug, Default)]
pub struct MessageIndex {
    pub id: MessageId,
    pub timestamp: i32,
}

impl MessageIndex {
    pub const LOWEST: MessageIndex = MessageIndex::lowest_in(PeerId::ZERO, 0);
    pub const HIGHEST: MessageIndex = MessageIndex::highest(PeerId::MAX);

    pub const fn new(peer: PeerId, namespace: i32, id: i32, timestamp: i32) -> Self {
        MessageIndex { id: MessageId { peer, namespace, id }, timestamp }
    }

    pub const fn lowest_in(peer: PeerId, namespace: i32) -> Self {
        MessageIndex::new(peer, namespace, 0, 0)
    }

    pub const fn highest(peer: PeerId) -> Self {
        MessageIndex::highest_in(peer, LARGEST_NAMESPACE_OF_INDEX)
    }

    pub const fn highest_in(peer: PeerId, namespace: i32) -> Self {
        MessageIndex::new(peer, namespace, i32::MAX, i32::MAX)
    }

    pub fn predecessor(self) -> Self {
        let peer = self.id.peer.predecessor();
        if peer == self.id.peer {
            self.predecessor_in_peer()
        } else {
            self.with_peer(peer)
        }
    }

    pub fn predecessor_in_peer(self) -> Self {
        let MessageIndex { id: MessageId { peer, namespace, id }, timestamp } = self;
        match (id, namespace, timestamp) {
            (0, 0, 0) => self,
            (0, 0, _) => {
                MessageIndex::new(peer, LARGEST_NAMESPACE_OF_INDEX - 1, i32::MAX - 1, timestamp.wrapping_sub(1))
            }
            (0, _, _) => MessageIndex::new(peer, namespace.wrapping_sub(1), i32::MAX - 1, timestamp),
            _ => MessageIndex::new(peer, namespace, id.wrapping_sub(1), timestamp),
        }
    }

    pub fn successor(self) -> Self {
        let peer = self.id.peer.successor();
        if peer == self.id.peer {
            self.successor_in_peer()
        } else {
            self.with_peer(peer)
        }
    }

    pub fn successor_in_peer(self) -> Self {
        let id = MessageId { id: self.id.id.saturating_add(1), ..self.id };
        MessageIndex { id, ..self }
    }

    pub fn with_peer(self, peer: PeerId) -> Self {
        MessageIndex { id: MessageId { peer, ..self.id }, ..self }
    }
}

impl Ord for MessageIndex {
    fn cmp(&self, other: &Self) -> Ordering {
        let order = |index: &Self| (index.timestamp, index.id.namespace, index.id.id, index.id.peer.to_i64());
        order(self).cmp(&order(other))
    }
}

impl PartialOrd for MessageIndex {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug, PartialOrd, Ord)]
pub struct MediaId {
    pub namespace: i32,
    pub id: i64,
}

impl MediaId {
    pub fn to_bytes(self) -> [u8; 12] {
        let mut bytes = [0; 12];
        bytes[..4].copy_from_slice(&self.namespace.to_le_bytes());
        bytes[4..].copy_from_slice(&self.id.to_le_bytes());
        bytes
    }

    pub fn from_bytes(bytes: &[u8; 12]) -> MediaId {
        let [a, b, c, d, id @ ..] = *bytes;
        MediaId { namespace: i32::from_le_bytes([a, b, c, d]), id: i64::from_le_bytes(id) }
    }
}

impl fmt::Display for MediaId {
    fn fmt(&self, output: &mut fmt::Formatter) -> fmt::Result {
        write!(output, "{}:{}", self.namespace, self.id)
    }
}

pub fn write_list<const N: usize>(items: impl ExactSizeIterator<Item = [u8; N]>) -> Option<Vec<u8>> {
    let mut bytes = i32::try_from(items.len()).ok()?.to_le_bytes().to_vec();
    bytes.extend(items.flatten());
    Some(bytes)
}

pub fn read_list<const N: usize>(bytes: &[u8]) -> Option<(&[[u8; N]], &[u8])> {
    let (count, rest) = bytes.split_first_chunk()?;
    let length = usize::try_from(i32::from_le_bytes(*count)).ok()?.checked_mul(N)?;
    let (items, rest) = rest.split_at_checked(length)?;
    Some((items.as_chunks().0, rest))
}

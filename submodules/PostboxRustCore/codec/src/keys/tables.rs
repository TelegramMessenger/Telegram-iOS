use super::{MarkedThread, Native, Part, Pin};
use crate::ids::PeerId;

macro_rules! keys {
    ($($name:ident: $size:literal { $($field:ident: $kind:ty),* })*) => {$(
        #[derive(Clone, Copy, PartialEq, Eq, Debug)]
        pub struct $name {
            $(pub $field: $kind,)*
        }

        impl $name {
            pub const SIZE: usize = $size;

            pub fn to_bytes(self) -> [u8; $size] {
                const { assert!($size == 0 $(+ <$kind as Part>::SIZE)*) };
                let mut bytes = [0; $size];
                let rest = bytes.as_mut_slice();
                $(
                    let (part, rest) = rest.split_at_mut(<$kind as Part>::SIZE);
                    self.$field.put(part);
                )*
                let _ = rest;
                bytes
            }

            pub fn from_bytes(bytes: &[u8]) -> Option<Self> {
                let rest = bytes;
                $(
                    let (part, rest) = rest.split_at_checked(<$kind as Part>::SIZE)?;
                    let $field = <$kind as Part>::get(part)?;
                )*
                rest.is_empty().then_some($name { $($field),* })
            }
        }
    )*};
}

keys! {
    PeerKey: 8 { peer: PeerId }
    PeerNamespaceKey: 12 { peer: PeerId, namespace: i32 }
    PeerNamespaceThreadKey: 20 { peer: PeerId, namespace: i32, thread: i64 }
    PeerThreadKey: 16 { peer: PeerId, thread: i64 }
    PeerUniqueIdKey: 16 { peer: PeerId, id: i64 }
    NumberKey: 8 { number: i64 }
    IndexKey: 4 { index: i32 }
    GroupKey: 8 { mark: i32, group: i32 }
    GroupNamespaceKey: 8 { group: i32, namespace: i32 }

    MessageIdKey: 16 { peer: PeerId, namespace: i32, id: i32 }
    MessageKey: 20 { peer: PeerId, namespace: i32, timestamp: i32, id: i32 }
    MediaKey: 12 { namespace: i32, id: i64 }
    UnsentKey: 16 { namespace: i32, id: i32, peer: PeerId }

    ChatListKey: 24 { group: i32, pin: Pin, timestamp: i32, namespace: i8, id: i32, peer: PeerId, kind: i8 }
    ChatListBound: 10 { group: i32, pin: Pin, timestamp: i32 }

    TagKey: 24 { peer: PeerId, tag: u32, namespace: i32, timestamp: i32, id: i32 }
    TagPrefix: 16 { peer: PeerId, tag: u32, namespace: i32 }
    ThreadKey: 28 { peer: PeerId, thread: i64, namespace: i32, timestamp: i32, id: i32 }
    ThreadPrefix: 20 { peer: PeerId, thread: i64, namespace: i32 }
    ThreadTagKey: 32 { peer: PeerId, thread: i64, tag: u32, namespace: i32, timestamp: i32, id: i32 }
    ThreadTagPrefix: 24 { peer: PeerId, thread: i64, tag: u32, namespace: i32 }
    CustomTagKey: 32 { peer: PeerId, thread: Option<i64>, tag: i32, namespace: i32, timestamp: i32, id: i32 }
    CustomTagPrefix: 24 { peer: PeerId, thread: Option<i64>, tag: i32, namespace: i32 }
    CustomTagWithTagKey: 36 {
        peer: PeerId, thread: Option<i64>, tag: i32, regular_tag: u32, namespace: i32, timestamp: i32, id: i32
    }
    CustomTagWithTagPrefix: 28 { peer: PeerId, thread: Option<i64>, tag: i32, regular_tag: u32, namespace: i32 }
    GlobalTagKey: 24 { tag: u32, timestamp: i32, namespace: i32, id: i32, peer: PeerId }
    LocalTagKey: 20 { tag: u32, namespace: i32, id: i32, peer: PeerId }
    GlobalTagPrefix: 4 { tag: u32 }

    HoleKey: 20 { peer: PeerId, namespace: i32, tag: u32, last_id: i32 }
    HolePrefix: 16 { peer: PeerId, namespace: i32, tag: u32 }
    ThreadHoleKey: 28 { peer: PeerId, thread: i64, namespace: i32, tag: u32, last_id: i32 }
    ThreadHolePrefix: 24 { peer: PeerId, thread: i64, namespace: i32, tag: u32 }
    CustomTagHoleKey: 28 { peer: PeerId, thread: Option<i64>, tag: i32, namespace: i32, last_id: i32 }
    CustomTagHoleSpace: 20 { peer: PeerId, thread: Option<i64>, tag: i32 }
    CustomTagWithTagHoleKey: 32 {
        peer: PeerId, thread: Option<i64>, tag: i32, regular_tag: u32, namespace: i32, last_id: i32
    }
    CustomTagWithTagHoleSpace: 24 { peer: PeerId, thread: Option<i64>, tag: i32, regular_tag: u32 }

    TagSummaryKey: 16 { tag: u32, peer: PeerId, namespace: i32 }
    StaleTagSummaryKey: 16 { tag: u32, namespace: i32, peer: PeerId }
    StaleTagSummaryPrefix: 8 { tag: u32, namespace: i32 }
    CounterKey: 21 { peer: PeerId, thread: MarkedThread, kind: i32 }
    CounterIdKey: 25 { peer: PeerId, thread: MarkedThread, kind: i32, id: i32 }

    TimedTagKey: 22 { tag: Native, timestamp: i32, peer: PeerId, namespace: i32, id: i32 }
    TimedTagIndexKey: 18 { tag: Native, peer: PeerId, namespace: i32, id: i32 }
    TimedTagBound: 3 { tag: Native, zero: i8 }

    ThreadIndexKey: 28 { peer: PeerId, timestamp: i32, thread: i64, namespace: i32, id: i32 }
    ThreadPinKey: 20 { peer: PeerId, index: i32, thread: i64 }

    CollectionKey: 16 { namespace: i32, index: i32, id: i64 }
    CollectionItemKey: 24 { namespace: i32, collection: i64, index: i32, id: i64 }
    CollectionPrefix: 12 { namespace: i32, collection: i64 }
    CachePrefix: 2 { section: i8, collection: i8 }
    ListIndexKey: 9 { section: u8, list: i32, index: u32 }
    ListPrefix: 5 { section: u8, list: i32 }

    RankedPeerKey: 12 { rank: i32, peer: PeerId }
    OperationKey: 13 { peer: PeerId, tag: u8, index: i32 }
    MergedOperationKey: 5 { tag: u8, index: i32 }
    NextOperationKey: 10 { section: i8, peer: PeerId, tag: u8 }
    PendingActionKey: 21 { section: u8, peer: PeerId, namespace: i32, id: i32, action: u32 }
    PendingActionIndexKey: 21 { section: u8, action: u32, peer: PeerId, namespace: i32, id: i32 }
    PendingActionPrefix: 17 { section: u8, peer: PeerId, namespace: i32, id: i32 }
    PendingActionIndexPrefix: 5 { section: u8, action: u32 }
    PendingCountKey: 13 { section: u8, peer: PeerId, namespace: i32 }
    PendingActionCountKey: 17 { section: u8, peer: PeerId, namespace: i32, action: u32 }

    StoryListStateKey: 5 { section: u8, list: i32 }
    StoryPeerStateKey: 9 { section: u8, peer: PeerId }
    StoryKey: 12 { peer: PeerId, id: i32 }

    PeerMarkKey: 9 { peer: PeerId, mark: i8 }
    PeerThreadMarkKey: 17 { peer: PeerId, mark: i8, thread: i64 }
    PeerTagMarkKey: 13 { peer: PeerId, mark: i8, tag: u32 }
    PeerNamespaceMarkKey: 13 { peer: PeerId, mark: i8, namespace: i32 }
    PeerThreadTagMarkKey: 21 { peer: PeerId, mark: i8, thread: Option<i64>, tag: i32 }
    PeerThreadNamespaceMarkKey: 21 { peer: PeerId, mark: i8, thread: i64, namespace: i32 }
    PeerThreadTagWithTagMarkKey: 25 { peer: PeerId, mark: i8, thread: Option<i64>, tag: i32, regular_tag: u32 }
    GroupMarkKey: 5 { group: i32, mark: i8 }
    MarkGroupKey: 5 { mark: i8, group: i32 }
}

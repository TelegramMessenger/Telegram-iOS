use crate::collections::{CollectionId, CollectionIdsView, CollectionInfoView, CollectionInfosView, CollectionsView};
use crate::item_cache::{CacheEntryId, CachedItemView};
use crate::ordered_list::OrderedListView;
use crate::postbox::{Changes, Tables};
use crate::preferences::PreferencesView;

pub trait View: 'static {
    fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool;
}

macro_rules! views {
    ($($view:ty: |$tables:ident, $changes:ident| ($($argument:expr),+);)+) => {
        $(impl View for $view {
            fn replay(&mut self, $tables: &Tables, $changes: &Changes) -> bool {
                self.replay($($argument),+)
            }
        })+
    };
}

views! {
    PreferencesView: |_tables, changes| (&changes.preferences);
    CollectionsView: |tables, changes| (&tables.collections, &changes.ordered_lists, &changes.collections);
    OrderedListView: |_tables, changes| (&changes.ordered_lists);
    CachedItemView: |tables, changes| (&tables.item_cache, &changes.cache_entries);
    CollectionInfoView: |tables, changes| (&tables.collections, &changes.collections);
    CollectionInfosView: |tables, changes| (&tables.collections, &changes.collections);
    CollectionIdsView: |tables, changes| (&tables.collections, &changes.collections);
}

macro_rules! combined_views {
    ($($name:ident $(($key:ident: $kind:ty))? => $view:ident |$tables:ident| $new:expr;)+) => {
        #[derive(Debug, Clone, PartialEq, Eq)]
        pub enum ViewKey {
            $($name $(($kind))?,)+
        }

        pub enum CombinedPart {
            $($name($view),)+
        }

        impl CombinedPart {
            fn new(tables: &Tables, key: &ViewKey) -> Self {
                match key.clone() {
                    $(ViewKey::$name $(($key))? => {
                        let $tables = tables;
                        Self::$name($new)
                    })+
                }
            }

            fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
                match self {
                    $(Self::$name(view) => View::replay(view, tables, changes),)+
                }
            }
        }
    };
}

combined_views! {
    OrderedList(id: i32) => OrderedListView |tables| OrderedListView::new(&tables.ordered_lists, id);
    CachedItem(id: CacheEntryId) => CachedItemView |tables| CachedItemView::new(&tables.item_cache, id);
    CollectionInfo(id: CollectionId) => CollectionInfoView |tables| CollectionInfoView::new(&tables.collections, id);
    CollectionInfos(namespaces: Vec<i32>) => CollectionInfosView
        |tables| CollectionInfosView::new(&tables.collections, namespaces);
    CollectionIds(namespaces: Vec<i32>) => CollectionIdsView
        |tables| CollectionIdsView::new(&tables.collections, &namespaces);
}

pub struct CombinedView {
    parts: Vec<CombinedPart>,
}

impl CombinedView {
    pub fn new(tables: &Tables, keys: &[ViewKey]) -> Self {
        Self { parts: keys.iter().map(|key| CombinedPart::new(tables, key)).collect() }
    }

    pub fn parts(&self) -> &[CombinedPart] {
        &self.parts
    }
}

impl View for CombinedView {
    fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        self.parts.iter_mut().fold(false, |updated, part| part.replay(tables, changes) | updated)
    }
}

use std::collections::BTreeMap;

use postbox_core::collections::{
    CollectionId, CollectionsView, Item, ItemIndex, SearchQuery, WindowAnchor, WindowEntry,
};
use postbox_core::item_cache::CacheEntryId;
use postbox_core::ordered_list::OrderedEntry;
use postbox_core::postbox::{Error, Tables, Transaction};
use postbox_core::unordered_list::UnorderedEntry;
use postbox_core::view::{CombinedPart, CombinedView, ViewKey};
use serde_json::{json, Value};

use crate::objects::{value, LIST_ITEM, LIST_VALUE};
use crate::{bytes, hex, int, key, list, long, text, Probe};

pub fn item_index_keys(item: &[u8]) -> Vec<Vec<u8>> {
    list(&value(item)[3]).iter().map(bytes).collect()
}

fn fixture(value: &Value) -> Vec<u8> {
    LIST_VALUE.object(value)
}

fn item(raw: &Value) -> Item {
    let index = ItemIndex { index: int(&raw[0]), id: long(&raw[1]) };
    Item { index, object: LIST_ITEM.object(raw) }
}

pub fn single_item(id: i64, title: &str) -> Item {
    item(&json!([0, id, title, []]))
}

fn items(raw: &Value) -> Vec<Item> {
    list(raw).iter().map(item).collect()
}

fn item_result(item: &Item) -> Value {
    value(&item.object)
}

fn item_results(items: &[Item]) -> Value {
    items.iter().map(item_result).collect()
}

fn optional_item(item: &Option<Item>) -> Value {
    item.as_ref().map_or(Value::Null, item_result)
}

fn ordered_entry(raw: &Value) -> OrderedEntry {
    OrderedEntry { id: bytes(&raw[0]), contents: bytes(&raw[1]) }
}

fn ordered_result(entry: &OrderedEntry) -> Value {
    json!([hex(&entry.id), hex(&entry.contents)])
}

fn unordered_results(entries: &[UnorderedEntry]) -> Value {
    entries.iter().map(|entry| json!([hex(&entry.id), entry.hash, value(&entry.contents)])).collect()
}

fn namespaces(raw: &Value) -> Vec<i32> {
    list(raw).iter().map(int).collect()
}

fn view_key(raw: &Value) -> ViewKey {
    match text(&raw[0]) {
        "ordered" => ViewKey::OrderedList(int(&raw[1])),
        "cache" => ViewKey::CachedItem(cache_id(raw)),
        "info" => ViewKey::CollectionInfo(CollectionId { namespace: int(&raw[1]), id: long(&raw[2]) }),
        "infos" => ViewKey::CollectionInfos(namespaces(&raw[1])),
        "ids" => ViewKey::CollectionIds(namespaces(&raw[1])),
        name => panic!("unknown lists view {name}"),
    }
}

fn cache_id(raw: &Value) -> CacheEntryId {
    CacheEntryId { collection: long(&raw[1]) as i8, key: key(&raw[2]) }
}

pub fn part_result(part: &CombinedPart, key: &ViewKey) -> Value {
    match (part, key) {
        (CombinedPart::OrderedList(view), _) => view.items().iter().map(ordered_result).collect(),
        (CombinedPart::CachedItem(view), _) => json!(view.value().map(hex)),
        (CombinedPart::CollectionInfo(view), _) => view.info().map_or(Value::Null, value),
        (CombinedPart::CollectionInfos(view), ViewKey::CollectionInfos(namespaces)) => {
            let rows = |namespace: &i32| -> Value {
                let row = |entry: &postbox_core::collections::CollectionInfoEntry| {
                    json!([entry.id.id, value(&entry.info), entry.count, optional_item(&entry.first_item)])
                };
                view.entries(*namespace).iter().map(row).collect()
            };
            namespaces.iter().map(rows).collect()
        }
        (CombinedPart::CollectionIds(view), ViewKey::CollectionIds(namespaces)) => {
            namespaces.iter().map(|namespace| view.ids(*namespace).map(|id| json!(id.id)).collect::<Value>()).collect()
        }
        _ => panic!("unknown lists view"),
    }
}

fn window_result(view: &CollectionsView) -> Value {
    let entry = |entry: &WindowEntry| {
        json!([entry.collection_index, entry.collection.namespace, entry.collection.id, item_result(&entry.item)])
    };
    let ordered =
        |view: &postbox_core::ordered_list::OrderedListView| view.items().iter().map(ordered_result).collect::<Value>();
    let info = |(info, item): &(postbox_core::collections::CollectionInfo, Option<Item>)| {
        json!([info.id.namespace, info.id.id, value(&info.object), optional_item(item)])
    };
    json!([
        view.ordered().iter().map(ordered).collect::<Value>(),
        view.infos.iter().map(info).collect::<Value>(),
        view.entries.iter().map(entry).collect::<Value>(),
        view.lower.as_ref().map(entry),
        view.higher.as_ref().map(entry),
    ])
}

impl Probe {
    pub fn sorted_items(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let mut collections = BTreeMap::<i32, Vec<_>>::new();
        for row in list(&op[2]) {
            let id = CollectionId { namespace: int(&row[0]), id: long(&row[1]) };
            let items = list(&row[2]).iter().map(|raw| Item {
                index: ItemIndex { index: int(&raw[0]), id: long(&raw[1]) },
                object: LIST_ITEM.object(&json!([raw[0], raw[1], raw[2], []])),
            });
            collections.entry(id.namespace).or_default().push((id, LIST_VALUE.object(&json!("info")), items.collect()));
        }
        self.postbox.transaction(|tx| {
            collections.iter().for_each(|(namespace, rows)| tx.replace_collections(*namespace, rows));
            let tables = &tx.tables().collections;
            let read = |namespace| {
                let mut ids: Vec<_> = tables.infos(namespace).into_iter().map(|info| info.id).collect();
                ids.sort_unstable();
                let rows = ids.into_iter().map(|id| (id.id, tables.items(id))).filter(|(_, items)| !items.is_empty());
                let fields = |item: &Item| Value::from(list(&item_result(item))[..3].to_vec());
                rows.map(|(id, items)| json!([id, items.iter().map(fields).collect::<Vec<_>>()])).collect()
            };
            list(&op[3]).iter().map(|namespace| read(int(namespace))).collect()
        })
    }

    fn stop_lists(&mut self) {
        if let Some(id) = self.lists.id.take() {
            self.postbox.unwatch(id);
        }
    }

    pub fn lists(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let samples = self.lists.samples.clone();
        match text(&op[1]) {
            "watch" => {
                self.stop_lists();
                samples.take();
                let keys: Vec<ViewKey> = list(&op[2]).iter().map(view_key).collect();
                let selected = keys.clone();
                let id = self.postbox.watch(
                    |tables| CombinedView::new(tables, &selected),
                    move |view| {
                        let values = view.parts().iter().zip(&keys).map(|(part, key)| part_result(part, key));
                        samples.push(values.collect());
                    },
                )?;
                self.lists.id = Some(id);
            }
            name @ ("window" | "watchWindow") => {
                let anchor = op[4].as_array().map(|raw| WindowAnchor {
                    collection: CollectionId { namespace: int(&raw[0]), id: long(&raw[1]) },
                    item: ItemIndex { index: int(&raw[2]), id: long(&raw[3]) },
                });
                let build = |tables: &Tables| {
                    let count = long(&op[5]) as usize;
                    let (lists, namespaces) = (namespaces(&op[2]), namespaces(&op[3]));
                    CollectionsView::new(&tables.ordered_lists, &tables.collections, &lists, namespaces, anchor, count)
                };
                if name == "window" {
                    return Ok(vec![self.postbox.read(|tables| window_result(&build(tables)))?]);
                }
                self.stop_lists();
                samples.take();
                let id = self.postbox.watch(build, move |view| samples.push(window_result(view)))?;
                self.lists.id = Some(id);
            }
            "stop" => self.stop_lists(),
            "drain" => {}
            "tx" => {
                return self.postbox.transaction(|transaction| {
                    let mut reads = Vec::new();
                    op[2..].iter().for_each(|action| perform(action, transaction, &mut reads));
                    reads
                });
            }
            name => panic!("unknown lists operation {name}"),
        }
        Ok(self.lists.samples.take())
    }
}

fn perform(a: &Value, tx: &mut Transaction, reads: &mut Vec<Value>) {
    let collection_id = || CollectionId { namespace: int(&a[1]), id: long(&a[2]) };
    let row_id = |row: &Value| CollectionId { namespace: int(&a[1]), id: long(&row[0]) };
    let collections = || &tx.tables().collections;
    match text(&a[0]) {
        "orderedReplace" => tx.replace_ordered_list(int(&a[1]), list(&a[2]).iter().map(ordered_entry).collect()),
        "orderedFront" => {
            let maximum = a[3].as_u64().map(|maximum| maximum as usize);
            tx.move_to_ordered_list_front(int(&a[1]), ordered_entry(&a[2]), maximum);
        }
        "orderedUpdate" => {
            tx.update_ordered_list_item(int(&a[1]), OrderedEntry { id: bytes(&a[2]), contents: bytes(&a[3]) });
        }
        "orderedRemove" => tx.remove_ordered_list_item(int(&a[1]), &bytes(&a[2])),
        "orderedGet" => {
            let entry = tx.tables().ordered_lists.item(int(&a[1]), &bytes(&a[2]));
            reads.push(entry.as_ref().map_or(Value::Null, ordered_result));
        }
        "orderedIds" => reads.push(tx.tables().ordered_lists.ids(int(&a[1])).iter().map(|id| hex(id)).collect()),
        "orderedItems" => reads.push(tx.tables().ordered_lists.items(int(&a[1])).iter().map(ordered_result).collect()),
        "unorderedApply" => {
            let entry =
                |row: &Value| UnorderedEntry { id: key(&row[0]), hash: long(&row[1]), contents: fixture(&row[2]) };
            let set: Vec<_> = list(&a[4]).iter().map(entry).collect();
            let remove: Vec<_> = list(&a[5]).iter().map(key).collect();
            let previous = a[2].as_str().map(|_| fixture(&a[2]));
            let lists = &tx.tables().unordered_lists;
            reads.push(json!(lists.apply(&key(&a[1]), previous.as_deref(), &fixture(&a[3]), &set, &remove)));
        }
        "unorderedScan" => reads.push(unordered_results(&tx.tables().unordered_lists.scan(&key(&a[1])))),
        "unorderedDiff" => {
            let proposed: BTreeMap<_, _> = list(&a[2]).iter().map(|row| (key(&row[0]), long(&row[1]))).collect();
            let difference = tx.tables().unordered_lists.difference(&key(&a[1]), &proposed);
            reads.push(json!([
                difference.meta_info.as_deref().map(value),
                difference.added.iter().map(|key| hex(key)).collect::<Value>(),
                unordered_results(&difference.removed),
                unordered_results(&difference.updated),
            ]));
        }
        "cachePut" => tx.put_cache_entry(cache_id(a), &bytes(&a[3])),
        "cacheGet" => reads.push(json!(tx.tables().item_cache.get(&cache_id(a)).map(|value| hex(&value)))),
        "cacheRemove" => tx.remove_cache_entry(cache_id(a)),
        "cacheClear" => tx.clear_cache_collection(long(&a[1]) as i8),
        "collectionsReplace" => {
            let groups: Vec<_> =
                list(&a[2]).iter().map(|row| (row_id(row), fixture(&row[1]), items(&row[2]))).collect();
            tx.replace_collections(int(&a[1]), &groups);
        }
        "collectionInfosReplace" => {
            let infos: Vec<_> = list(&a[2]).iter().map(|row| (row_id(row), fixture(&row[1]))).collect();
            tx.replace_collection_infos(int(&a[1]), &infos);
        }
        "collectionItemsReplace" => tx.replace_collection_items(collection_id(), &items(&a[3])),
        "collectionRemove" => tx.remove_collection(collection_id()),
        "collectionInfo" => {
            reads.push(collections().info(collection_id()).map_or(Value::Null, |info| value(&info.object)));
        }
        "collectionInfos" => {
            let infos = collections().infos(int(&a[1]));
            reads.push(infos.iter().map(|info| json!([info.id.id, value(&info.object)])).collect());
        }
        "collectionItems" => reads.push(item_results(&collections().items(collection_id()))),
        "collections" => {
            let infos = collections().infos(int(&a[1]));
            let row = |info: &postbox_core::collections::CollectionInfo| {
                json!([info.id.id, value(&info.object), item_results(&collections().items(info.id))])
            };
            reads.push(infos.iter().map(row).collect());
        }
        "collection" => {
            let info = collections().info(collection_id());
            reads.push(
                info.map_or(Value::Null, |info| {
                    json!([value(&info.object), item_results(&collections().items(info.id))])
                }),
            );
        }
        "collectionSearch" => {
            let mut keys: Vec<_> = list(&a[3]).iter().map(key).collect();
            let query = match text(&a[2]) {
                "exact" => SearchQuery::Exact(keys.swap_remove(0)),
                "matching" => SearchQuery::Matching(keys),
                "any" => SearchQuery::Any(keys),
                name => panic!("unknown collection search {name}"),
            };
            reads.push(item_results(&collections().search(int(&a[1]), &query)));
        }
        name => panic!("unknown lists action {name}"),
    }
}

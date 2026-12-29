use crate::common::batch;
use serde_json::{json, Value};

const STATE: &str = "payments.getStarGiftAuctionState";
const ACQUIRED: &str = "payments.getStarGiftAuctionAcquiredGifts";
const ACTIVE: &str = "payments.getStarGiftActiveAuctions";
const COLLECTIONS: &str = "payments.getStarGiftCollections";
const CREATE: &str = "payments.createStarGiftCollection";
const UPDATE: &str = "payments.updateStarGiftCollection";
const REORDER: &str = "payments.reorderStarGiftCollections";
const DELETE: &str = "payments.deleteStarGiftCollection";
const SAVED: &str = "payments.getSavedStarGifts";
const OWNER: u64 = 41;
const LARGE: i64 = 9_007_199_254_740_993;

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn wire(parts: impl IntoIterator<Item = Vec<u8>>) -> Vec<u8> {
    parts.into_iter().flatten().collect()
}

fn tl_bytes(bytes: &[u8]) -> Vec<u8> {
    assert!(bytes.len() < 254);
    let mut result = vec![bytes.len() as u8];
    result.extend_from_slice(bytes);
    result.resize(result.len().next_multiple_of(4), 0);
    result
}

fn text(value: &str) -> Vec<u8> {
    tl_bytes(value.as_bytes())
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    wire(std::iter::once(words(&[0x1cb5c415, records.len() as u32])).chain(records.iter().cloned()))
}

fn peer(id: i64, constructor: u32) -> Vec<u8> {
    wire([words(&[constructor]), long(id)])
}

fn input_peer(id: i64) -> Vec<u8> {
    wire([words(&[0xdde8a54c]), long(id), long(id + 1000)])
}

fn wire_user(id: i64, name: &str) -> Vec<u8> {
    wire([
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text(name),
    ])
}

fn wire_group(id: i64, title: &str) -> Vec<u8> {
    wire([
        words(&[0x41cbf256, 0]),
        long(id),
        text(title),
        words(&[0x37c1011c, 4, 7200, 1]),
    ])
}

fn wire_document(
    id: i64,
    hash: i64,
    date: u32,
    size: i64,
    reference: &[u8],
    attributes: &[Vec<u8>],
) -> Vec<u8> {
    wire([
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(hash),
        tl_bytes(reference),
        words(&[date]),
        text("image/png"),
        long(size),
        words(&[4]),
        vector(attributes),
    ])
}

fn document(id: i64) -> Vec<u8> {
    wire_document(id, 194, 7200, 174, &[8, 19], &[])
}

fn wire_collection(id: u32, title: &str, count: u32, hash: i64, icon: Option<Vec<u8>>) -> Vec<u8> {
    wire([
        words(&[0x9d6b13b0, u32::from(icon.is_some()), id]),
        text(title),
        icon.unwrap_or_default(),
        words(&[count]),
        long(hash),
    ])
}

fn collection(id: u32, title: &str, count: u32, hash: i64, icon: Value) -> Value {
    json!({"id":id,"title":title,"icon":icon,"count":count,"hash":hash})
}

fn collections(entries: &[Vec<u8>]) -> Vec<u8> {
    wire([words(&[0x8a2932f3]), vector(entries)])
}

fn collections_request(hash: i64) -> Vec<u8> {
    wire([words(&[0x981b91dd]), input_peer(OWNER as i64), long(hash)])
}

fn wire_auction_gift(id: i64, valid: bool) -> Vec<u8> {
    let file = if valid {
        document(id + 100)
    } else {
        wire([words(&[0x36f8c871]), long(id + 100)])
    };
    wire([
        words(&[0x313a9547, 1 << 11]),
        long(id),
        file,
        long(125),
        long(25),
        text(&format!("gift-{id}")),
        words(&[7, 2_000_000_000]),
    ])
}

fn unique(id: i64, slug: &str) -> Vec<u8> {
    wire([
        words(&[0xc6f3afb3, 0]),
        long(id),
        long(21),
        text("Fixture"),
        text(slug),
        words(&[12]),
        vector(&[]),
        words(&[7, 70]),
    ])
}

fn saved(id: i64, gift: i64, slug: &str) -> Vec<u8> {
    wire([
        words(&[0x41df43fc, 0x800, 7200]),
        unique(gift, slug),
        long(id),
    ])
}

fn saved_page(entries: &[Vec<u8>]) -> Vec<u8> {
    wire([
        words(&[0x95f389b1, 0, entries.len() as u32]),
        vector(entries),
        vector(&[]),
        vector(&[]),
    ])
}

fn saved_request(id: u32) -> Vec<u8> {
    wire([
        words(&[0xd3f89908, 64]),
        input_peer(OWNER as i64),
        words(&[id]),
        text(""),
        words(&[36]),
    ])
}

fn saved_peer(id: i64) -> Vec<u8> {
    wire([words(&[0xf101aa7f]), input_peer(OWNER as i64), long(id)])
}

fn saved_slug(slug: &str) -> Vec<u8> {
    wire([words(&[0x2085c238]), text(slug)])
}

fn ongoing(
    version: u32,
    dates: [u32; 2],
    minimum: i64,
    levels: &[(u32, i64, u32)],
    bidders: &[i64],
    progress: [u32; 5],
    rounds: &[Vec<u8>],
) -> Vec<u8> {
    let levels: Vec<_> = levels
        .iter()
        .map(|&(position, amount, date)| {
            wire([words(&[0x310240cc, position]), long(amount), words(&[date])])
        })
        .collect();
    let bidders: Vec<_> = bidders.iter().copied().map(long).collect();
    wire([
        words(&[0x771a4e66, version, dates[0], dates[1]]),
        long(minimum),
        vector(&levels),
        vector(&bidders),
        words(&progress),
        vector(rounds),
    ])
}

fn live_auction(version: u32, bidders: &[i64]) -> Vec<u8> {
    ongoing(
        version,
        [2_000_000_000, 2_000_010_000],
        101,
        &[(1, 351, 7201)],
        bidders,
        [2_000_001_000, 9, 4, 1, 2],
        &[
            words(&[0x3aae0528, 1, 500]),
            words(&[0x0aa021e5, 2, 800, 4, 15]),
        ],
    )
}

fn live_value(version: u32, bidders: &[i64]) -> Value {
    json!({"kind":"ongoing","version":version,"start":2_000_000_000,"end":2_000_010_000,"minimum":101,
        "bids":[[1,351,7201]],"bidders":bidders,"next":2_000_001_000,"last":9,"remaining":4,"current":1,"total":2,
        "rounds":[[1,500],[2,800,4,15]]})
}

fn finished(
    dates: [u32; 2],
    average: i64,
    listed: Option<u32>,
    fragment: Option<(u32, &str)>,
) -> Vec<u8> {
    let flags = u32::from(listed.is_some()) | (u32::from(fragment.is_some()) << 1);
    wire([
        words(&[0x972dabbf, flags, dates[0], dates[1]]),
        long(average),
        listed.map(|v| words(&[v])).unwrap_or_default(),
        fragment
            .map(|(count, url)| wire([words(&[count]), text(url)]))
            .unwrap_or_default(),
    ])
}

fn finished_value(
    dates: [u32; 2],
    average: i64,
    listed: Option<u32>,
    fragment: Option<(u32, &str)>,
) -> Value {
    json!({"kind":"finished","start":dates[0],"end":dates[1],"average":average,"listed":listed,
        "fragmentCount":fragment.map(|(count,_)| count),"fragmentURL":fragment.map(|(_,url)| url)})
}

fn mine(bid: Option<(i64, u32, i64, Vec<u8>)>, acquired: u32, returned: bool) -> Vec<u8> {
    let flags = u32::from(bid.is_some()) | (u32::from(returned) << 1);
    let amount = bid
        .map(|(amount, date, minimum, peer)| {
            wire([long(amount), words(&[date]), long(minimum), peer])
        })
        .unwrap_or_default();
    wire([words(&[0x2eeed1c4, flags]), amount, words(&[acquired])])
}

fn my_live(bid: Option<i64>, acquired: u32, returned: bool) -> Vec<u8> {
    mine(
        bid.map(|amount| (amount, 7201, 101, peer(42, 0x59511722))),
        acquired,
        returned,
    )
}

fn my_value(bid: Option<i64>, acquired: u32, returned: bool) -> Value {
    json!({"bid":bid,"date":bid.map(|_|7201),"minimum":bid.map(|_|101),"peer":bid.map(|_|42),
        "acquired":acquired,"returned":returned})
}

fn state_response(
    gift: i64,
    state: Vec<u8>,
    mine: Vec<u8>,
    users: &[Vec<u8>],
    valid: bool,
) -> Vec<u8> {
    wire([
        words(&[0x6b39f4ec]),
        wire_auction_gift(gift, valid),
        state,
        mine,
        words(&[5000]),
        vector(users),
        vector(&[]),
    ])
}

fn state_request(id: i64, version: u32) -> Vec<u8> {
    wire([
        words(&[0x5c9ff4d6, 0x02e16c98]),
        long(id),
        words(&[version]),
    ])
}

fn action(op: &str, mut details: Value) -> Value {
    details["op"] = json!(op);
    details
}

fn contract(
    users: &[u64],
    replies: Value,
    actions: Vec<Value>,
    trace: Vec<Value>,
    payloads: Value,
) -> (Value, Value) {
    let methods: Vec<_> = payloads.as_object().unwrap().keys().collect();
    (
        json!({"users":users,"replies":replies,"actions":actions,"methods":methods}),
        json!({"trace":trace,"payloads":payloads}),
    )
}

fn check_with(cases: impl IntoIterator<Item = (Value, Value)>, normalize: impl Fn(&mut Value)) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let mut actual = batch("linked-auctions", &inputs);
    for observed in &mut actual {
        normalize(observed);
    }
    assert_eq!(actual, expected);
}

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    check_with(cases, |_| {});
}

fn model(
    auction: Vec<u8>,
    peers: &[u64],
    bid: Option<i64>,
    date: Option<u32>,
    proposals: Value,
) -> Value {
    action(
        "model",
        json!({"auction":auction,"gift":wire_auction_gift(12,true),"peers":peers,
        "mine":{"bid":bid,"date":date,"returned":false,"acquired":0},"proposals":proposals}),
    )
}

fn model_value(auction: Value, dates: [u32; 2], place: Option<u32>, ranks: Value) -> Value {
    json!({"auction":auction,"start":dates[0],"end":dates[1],"place":place,"ranks":ranks})
}

fn ref_id(id: i64) -> Value {
    json!({"kind":"id","id":id})
}

#[test]
fn auction_references_keep_exact_large_ids_and_slug_constructors() {
    check([contract(
        &[],
        json!({}),
        vec![
            action("reference", json!({"reference":ref_id(LARGE)})),
            action(
                "reference",
                json!({"reference":{"kind":"slug","slug":"gift-test-42"}}),
            ),
        ],
        vec![json!(["id", LARGE]), json!(["slug", "gift-test-42"])],
        json!({}),
    )]);
}

#[test]
fn auction_models_preserve_rounds_resolved_bidder_order_and_finished_optionals() {
    let ongoing = ongoing(
        17,
        [100, 900],
        LARGE,
        &[(1, i64::MAX, 201), (8, 37, 202)],
        &[22, 999, 20, 22],
        [330, 19, 21, 2, 5],
        &[
            words(&[0x3aae0528, 1, 60]),
            words(&[0x0aa021e5, 2, 90, 3, 11]),
        ],
    );
    let live = json!({"kind":"ongoing","version":17,"start":100,"end":900,"minimum":LARGE,
        "bids":[[1,i64::MAX,201],[8,37,202]],"bidders":[22,20,22],"next":330,"last":19,
        "remaining":21,"current":2,"total":5,"rounds":[[1,60],[2,90,3,11]]});
    let fragment = Some((4, "https://example.invalid/gifts"));
    check([contract(
        &[],
        json!({}),
        vec![
            model(ongoing, &[20, 22], Some(10), Some(100), json!([])),
            model(
                finished([30, 70], LARGE + 2, Some(0), fragment),
                &[],
                Some(i64::MAX),
                Some(31),
                json!([{"bid":77,"date":75}]),
            ),
            model(finished([3, 4], 0, None, None), &[], None, None, json!([])),
            model(words(&[0xfe333952]), &[], None, None, json!([])),
        ],
        vec![
            model_value(live, [100, 900], Some(8), json!([])),
            model_value(
                finished_value([30, 70], LARGE + 2, Some(0), fragment),
                [30, 70],
                None,
                json!([null]),
            ),
            model_value(
                finished_value([3, 4], 0, None, None),
                [3, 4],
                None,
                json!([]),
            ),
            Value::Null,
        ],
        json!({}),
    )]);
}

#[test]
fn auction_user_state_preserves_returned_bit_optional_fields_and_channel_namespace() {
    let channel = (2_u64 << 32) + 42;
    let bid = mine(Some((LARGE, 0, i64::MAX, peer(42, 0xa2a5371e))), 2, true);
    check([contract(
        &[],
        json!({}),
        vec![
            action("myState", json!({"mine":bid})),
            action("myState", json!({"mine":mine(None,0,false)})),
        ],
        vec![
            json!({"bid":LARGE,"date":0,"minimum":i64::MAX,"peer":channel,"acquired":2,"returned":true}),
            my_value(None, 0, false),
        ],
        json!({}),
    )]);
}

fn ranking(
    levels: &[(u32, i64, u32)],
    bid: Option<i64>,
    date: Option<u32>,
    proposals: Value,
    place: Option<u32>,
    ranks: Value,
) -> (Value, Value) {
    let bytes = ongoing(1, [10, 300], 1, levels, &[], [100, 0, 2, 1, 3], &[]);
    let value = json!({"kind":"ongoing","version":1,"start":10,"end":300,"minimum":1,
        "bids":levels,"bidders":[],"next":100,"last":0,"remaining":2,"current":1,"total":3,"rounds":[]});
    contract(
        &[],
        json!({}),
        vec![model(bytes, &[], bid, date, proposals)],
        vec![model_value(value, [10, 300], place, ranks)],
        json!({}),
    )
}

#[test]
fn auction_rank_distinguishes_adjacent_places_and_approximate_gaps() {
    check([ranking(
        &[(1, 100, 100), (2, 90, 110), (9, 70, 120)],
        Some(95),
        Some(80),
        json!([{"bid":101},{"bid":95},{"bid":80},{"bid":60}]),
        Some(2),
        json!([[1, false], [2, false], [2, true], [9, true]]),
    )]);
}

#[test]
fn auction_rank_uses_the_stored_bid_date_for_ties() {
    let levels = [(1, 100, 100), (2, 80, 110)];
    check(
        [(99, 900, 1), (100, 900, 1), (101, 1, 2)].map(|(date, proposal, expected)| {
            ranking(
                &levels,
                Some(100),
                Some(date),
                json!([{"date":proposal}]),
                Some(expected),
                json!([[expected, false]]),
            )
        }),
    );
}

#[test]
fn auction_rank_handles_absent_bids_empty_levels_and_missing_dates() {
    check([
        ranking(
            &[],
            None,
            None,
            json!([{"bid":0}]),
            None,
            json!([[1, false]]),
        ),
        ranking(
            &[(1, 20, i32::MAX as u32), (2, 15, i32::MAX as u32)],
            Some(19),
            None,
            json!([{}]),
            Some(2),
            json!([[2, false]]),
        ),
    ]);
}

fn icon(file: i64, size: i64, resource: Value) -> Value {
    json!({"id":file,"namespace":5,"mime":"image/png","size":size,"resource":resource})
}

fn cloud_icon(file: i64, size: i64, hash: i64, reference: &[u8], filename: Option<&str>) -> Value {
    icon(
        file,
        size,
        json!({"dc":4,"id":file,"hash":hash,"reference":reference,"filename":filename}),
    )
}

#[test]
fn collection_mapping_distinguishes_absent_empty_and_valid_icons() {
    let archive = collection(17, "Archive", 0, i64::MIN, Value::Null);
    let file = wire_document(
        LARGE,
        65,
        7,
        321,
        &[69, 103],
        &[wire([words(&[0x15590068]), text("fixture.png")])],
    );
    let decode = |api| action("decodeCollection", json!({"collection":{"api":api}}));
    check([contract(
        &[],
        json!({}),
        vec![
            decode(wire_collection(17, "Archive", 0, i64::MIN, None)),
            decode(wire_collection(
                17,
                "Archive",
                0,
                i64::MIN,
                Some(wire([words(&[0x36f8c871]), long(22)])),
            )),
            decode(wire_collection(18, "Current", 5, i64::MAX, Some(file))),
        ],
        vec![
            archive.clone(),
            archive,
            collection(
                18,
                "Current",
                5,
                i64::MAX,
                cloud_icon(LARGE, 321, 65, &[69, 103], Some("fixture.png")),
            ),
        ],
        json!({}),
    )]);
}

#[test]
fn legacy_collection_json_and_postbox_round_trips_preserve_optional_icons_and_order() {
    let legacy = json!({"json":br#"{"id":7,"title":"Archive","count":0,"hash":-9223372036854775808}"#.to_vec()});
    let null_icon = json!({"json":br#"{"id":7,"title":"Archive","icon":null,"count":0,"hash":-9223372036854775808}"#.to_vec()});
    let bad = json!({"json":br#"{"id":7,"title":"Archive","count":0}"#.to_vec()});
    let archive = collection(7, "Archive", 0, i64::MIN, Value::Null);
    let current = collection(8, "Current", 2, LARGE, icon(13, 32, Value::Null));
    let decode = |collection| action("decodeCollection", json!({"collection":collection}));
    check([contract(
        &[],
        json!({}),
        vec![
            decode(legacy.clone()),
            decode(null_icon),
            decode(bad),
            action("encodeCollection", json!({"collection":current})),
            action(
                "collectionRoundTrip",
                json!({"collections":[current,legacy]}),
            ),
        ],
        vec![
            archive.clone(),
            archive.clone(),
            json!({"error":"keyNotFound","key":"hash"}),
            json!({"keys":["count","hash","icon","id","title"],"id":8,"title":"Current","count":2,"hash":LARGE}),
            json!([current, archive]),
        ],
        json!({}),
    )]);
}

#[test]
fn collection_equality_compares_identifier_title_icon_count_and_hash() {
    let file = icon(1, 32, Value::Null);
    let original = collection(1, "Fixture", 3, 4, file.clone());
    let same = original.clone();
    let changes = [
        collection(2, "Fixture", 3, 4, file.clone()),
        collection(1, "Renamed", 3, 4, file.clone()),
        collection(1, "Fixture", 3, 4, Value::Null),
        collection(1, "Fixture", 3, 4, icon(2, 32, Value::Null)),
        collection(1, "Fixture", 4, 4, file.clone()),
        collection(1, "Fixture", 3, 5, file),
    ];
    let actions = std::iter::once(same)
        .chain(changes)
        .map(|other| {
            action(
                "compareCollections",
                json!({"first":original,"second":other}),
            )
        })
        .collect();
    check([contract(
        &[],
        json!({}),
        actions,
        [vec![json!(true)], vec![json!(false); 6]].concat(),
        json!({}),
    )]);
}

fn named(op: &str, name: &str) -> Value {
    action(op, json!({"name":name}))
}

fn wait_requests(method: &str, count: u32) -> Value {
    action("waitRequests", json!({"method":method,"count":count}))
}

fn start_collections(name: &str, owner: u64) -> Value {
    action("startCollections", json!({"name":name,"peer":owner}))
}

fn list(name: &str, ids: &[u32]) -> Value {
    action(
        "collections",
        json!({"name":name,"loading":false,"ids":ids}),
    )
}

fn cached_collections() -> Value {
    action("cachedCollections", json!({"peer":OWNER}))
}

#[test]
fn collection_reload_hashes_ordered_cache_entries_and_persists_replacements() {
    let cached = json!([
        collection(9, "Cached A", 2, 11, Value::Null),
        collection(7, "Cached B", 1, 19, Value::Null)
    ]);
    let fresh = json!([
        collection(
            1,
            "Fresh A",
            3,
            23,
            cloud_icon(901, 174, 194, &[8, 19], None)
        ),
        collection(4, "Fresh B", 8, 7, Value::Null)
    ]);
    let reload = named("reloadCollections", "list");
    let not_modified = words(&[0xa0ba4f17]);
    check([contract(
        &[OWNER],
        json!({(COLLECTIONS):[not_modified,collections(&[
            wire_collection(1,"Fresh A",3,23,Some(document(901))),wire_collection(4,"Fresh B",8,7,None)
        ]),"COLLECTION_LOAD_REJECTED",not_modified]}),
        vec![
            action(
                "seedCollections",
                json!({"peer":OWNER,"collections":cached}),
            ),
            start_collections("list", OWNER),
            list("list", &[9, 7]),
            wait_requests(COLLECTIONS, 1),
            reload.clone(),
            list("list", &[1, 4]),
            cached_collections(),
            reload.clone(),
            list("list", &[]),
            cached_collections(),
            reload,
            wait_requests(COLLECTIONS, 4),
            list("list", &[]),
        ],
        vec![
            json!(true),
            cached,
            json!(true),
            fresh.clone(),
            fresh,
            json!([]),
            json!([]),
            json!(true),
            json!([]),
        ],
        json!({(COLLECTIONS):([222_890,222_890,466_010,0].map(collections_request))}),
    )]);
}

fn saved_reference(id: u32, peer: u64) -> Value {
    json!({"kind":"peer","peer":peer,"id":id})
}

fn slug_reference(slug: &str) -> Value {
    json!({"kind":"slug","slug":slug})
}

fn profile_gift(id: i64, reference: Value, pinned: bool, collections: Value) -> Value {
    json!({"gift":unique(id,&format!("gift-{id}")),"reference":reference,"pinned":pinned,"collections":collections,
        "date":7200,"hidden":false,"saved":true,"number":12})
}

fn profile_value(reference: Value, collections: Value) -> Value {
    json!({"id":21,"reference":reference,"pinned":false,"collections":collections})
}

fn child(name: &str, id: u32, child_name: &str) -> Value {
    action("child", json!({"name":name,"id":id,"child":child_name}))
}

fn child_state(name: &str, references: Option<Vec<Value>>) -> Value {
    action(
        "childState",
        json!({"name":name,"ready":true,"references":references}),
    )
}

fn create_collection(name: &str, title: &str, gifts: Vec<Value>) -> Value {
    action(
        "createCollection",
        json!({"name":name,"title":title,"gifts":gifts}),
    )
}

fn collection_update(name: &str, id: u32, mutations: Vec<Value>) -> Value {
    action(
        "updateCollection",
        json!({"name":name,"id":id,"mutations":mutations}),
    )
}

fn edit_collection(flags: u32, id: u32, suffix: impl IntoIterator<Item = Vec<u8>>) -> Vec<u8> {
    wire(
        [
            words(&[0x4fddbee7, flags]),
            input_peer(OWNER as i64),
            words(&[id]),
        ]
        .into_iter()
        .chain(suffix),
    )
}

#[test]
fn collection_gift_mutations_compact_references_and_update_the_child_cache() {
    let first = saved_reference(301, OWNER);
    let second = saved_reference(302, OWNER);
    let incoming = slug_reference("incoming");
    let missing = saved_reference(302, 99);
    let extra = slug_reference("extra");
    let before = collection(5, "Before", 0, 3, Value::Null);
    let created = collection(19, "Created", 1, 78, Value::Null);
    let updated = |count, hash| collection(19, "Updated", count, hash, Value::Null);
    let old = profile_value(json!(["peer", OWNER, 301]), Value::Null);
    let kept = profile_value(json!(["peer", OWNER, 302]), Value::Null);
    let added = profile_value(json!(["slug", "incoming"]), json!([88, 19]));
    let create_payload = |title: &str, refs: &[Vec<u8>]| {
        wire([
            words(&[0x1f4a0e87]),
            input_peer(OWNER as i64),
            text(title),
            vector(refs),
        ])
    };
    let combined = edit_collection(
        15,
        19,
        [
            text("Updated"),
            vector(&[saved_peer(301)]),
            vector(&[saved_slug("incoming")]),
            vector(&[saved_peer(302), saved_slug("incoming")]),
        ],
    );
    check([contract(
        &[OWNER],
        json!({
            (COLLECTIONS):[collections(&[wire_collection(5,"Before",0,3,None)])],
            (CREATE):[wire_collection(19,"Created",1,78,None),"CREATE_REJECTED"],
            (SAVED):[saved_page(&[saved(301,81,"old"),saved(302,82,"keep")])],
            (UPDATE):[wire_collection(19,"Updated",2,91,None),wire_collection(19,"Updated",3,92,None),
                wire_collection(19,"Updated",2,93,None),wire_collection(19,"Updated",2,94,None),"RENAME_REJECTED"]
        }),
        vec![
            start_collections("list", OWNER),
            list("list", &[5]),
            create_collection(
                "list",
                "Created",
                vec![
                    profile_gift(81, first.clone(), true, Value::Null),
                    profile_gift(82, Value::Null, true, Value::Null),
                    profile_gift(83, missing.clone(), false, Value::Null),
                ],
            ),
            list("list", &[5, 19]),
            create_collection("list", "Rejected", vec![]),
            action("cachedGifts", json!({"peer":OWNER,"id":19})),
            child("list", 19, "child"),
            child("list", 19, "same"),
            action("sameChild", json!({"name":"child","other":"same"})),
            child_state("child", Some(vec![first.clone(), second.clone()])),
            collection_update(
                "list",
                19,
                vec![
                    json!({"kind":"title","title":"Early"}),
                    json!({"kind":"title","title":"Updated"}),
                    json!({"kind":"add","gifts":[profile_gift(84,incoming.clone(),false,json!([88]))]}),
                    json!({"kind":"remove","references":[first,missing]}),
                    json!({"kind":"reorder","references":[second,missing,incoming]}),
                ],
            ),
            child_state("child", Some(vec![second.clone(), incoming.clone()])),
            list("list", &[5, 19]),
            action(
                "addGifts",
                json!({"name":"list","id":19,"gifts":[profile_gift(85,extra.clone(),false,Value::Null)]}),
            ),
            action(
                "removeGifts",
                json!({"name":"list","id":19,"references":[extra]}),
            ),
            action(
                "reorderGifts",
                json!({"name":"list","id":19,"references":[incoming,second]}),
            ),
            action(
                "renameCollection",
                json!({"name":"list","id":19,"title":"Rejected"}),
            ),
            child_state("child", Some(vec![incoming, second])),
            cached_collections(),
        ],
        vec![
            json!([before]),
            created.clone(),
            json!([before, created]),
            Value::Null,
            json!({"count":3,"gifts":[old,profile_value(Value::Null,Value::Null),profile_value(json!(["peer",99,302]),Value::Null)]}),
            json!(true),
            json!([old, kept]),
            updated(2, 91),
            json!([kept, added]),
            json!([before, updated(2, 91)]),
            updated(3, 92),
            updated(2, 93),
            updated(2, 94),
            Value::Null,
            json!([added, kept]),
            json!([before, updated(2, 94)]),
        ],
        json!({
            (COLLECTIONS):[collections_request(0)],(CREATE):[create_payload("Created",&[saved_peer(301)]),create_payload("Rejected",&[])],
            (UPDATE):[combined,edit_collection(4,19,[vector(&[saved_slug("extra")])]),edit_collection(2,19,[vector(&[saved_slug("extra")])]),
                edit_collection(8,19,[vector(&[saved_slug("incoming"),saved_peer(302)])]),edit_collection(1,19,[text("Rejected")])],
            (SAVED):[saved_request(19)]
        }),
    )]);
}

#[test]
fn collection_reorder_and_delete_keep_local_edits_after_refusals() {
    let c = collection(3, "C", 0, 3, Value::Null);
    let a = collection(1, "A", 0, 1, Value::Null);
    let b = collection(2, "B", 0, 2, Value::Null);
    let orders: [&[u32]; 3] = [&[2, 88, 3, 1], &[3, 1, 2], &[3, 2]];
    let order_requests = orders.map(|order| {
        let records: Vec<_> = order.iter().map(|&id| words(&[id])).collect();
        wire([
            words(&[0xc32af4cc]),
            input_peer(OWNER as i64),
            vector(&records),
        ])
    });
    let delete_requests =
        [3, 2, 88].map(|id| wire([words(&[0xad5648e8]), input_peer(OWNER as i64), words(&[id])]));
    let reorder = |name: &str, order: &[u32]| {
        action("reorderCollections", json!({"name":name,"order":order}))
    };
    let delete = |name: &str, id| action("deleteCollection", json!({"name":name,"id":id}));
    check([contract(
        &[OWNER],
        json!({
            (COLLECTIONS):[collections(&[wire_collection(3,"C",0,3,None),wire_collection(1,"A",0,1,None),
                wire_collection(2,"B",0,2,None)])],
            (REORDER):[words(&[0xbc799737]),words(&[0x997275b5]),"ORDER_REJECTED"],
            (DELETE):["DELETE_REJECTED",words(&[0x997275b5]),words(&[0xbc799737])],
            (SAVED):vec![saved_page(&[]);2]
        }),
        vec![
            start_collections("list", OWNER),
            list("list", &[3, 1, 2]),
            child("list", 3, "original"),
            child_state("original", None),
            reorder("list", orders[0]),
            list("list", &[2, 3, 1]),
            cached_collections(),
            reorder("list", orders[1]),
            reorder("list", orders[2]),
            list("list", &[3, 2]),
            delete("list", 3),
            list("list", &[2]),
            cached_collections(),
            child("list", 3, "recreated"),
            action("sameChild", json!({"name":"recreated","other":"original"})),
            child_state("recreated", None),
            delete("list", 2),
            delete("list", 88),
            list("list", &[]),
            cached_collections(),
            start_collections("missing", 99),
            list("missing", &[]),
            reorder("missing", &[3]),
            delete("missing", 3),
            create_collection("missing", "Unresolved", vec![]),
            collection_update(
                "missing",
                3,
                vec![json!({"kind":"title","title":"Unresolved"})],
            ),
        ],
        vec![
            json!([c, a, b]),
            json!([]),
            json!(false),
            json!([b, c, a]),
            json!([b, c, a]),
            json!(true),
            json!(false),
            json!([c, b]),
            json!(false),
            json!([b]),
            json!([b]),
            json!(false),
            json!([]),
            json!(true),
            json!(false),
            json!([]),
            json!([]),
            json!([]),
            json!(false),
            json!(false),
            Value::Null,
            Value::Null,
        ],
        json!({(COLLECTIONS):[collections_request(0)],(REORDER):order_requests,(DELETE):delete_requests,
            (SAVED):vec![saved_request(3);2],(CREATE):[],(UPDATE):[]}),
    )]);
}

fn fixture_finished() -> Vec<u8> {
    finished(
        [7100, 7500],
        LARGE,
        Some(81),
        Some((37, "https://fixture.invalid/listed")),
    )
}

fn fixture_finished_value() -> Value {
    finished_value(
        [7100, 7500],
        LARGE,
        Some(81),
        Some((37, "https://fixture.invalid/listed")),
    )
}

fn auction_status(
    gift: i64,
    active: bool,
    upcoming: bool,
    finished: bool,
    bid_peer: Option<i64>,
) -> Value {
    json!({"gift":gift,"active":active,"upcoming":upcoming,"finished":finished,"bidPeer":bid_peer})
}

fn context_value(auction: Value, mine: Value, status: Value) -> Value {
    json!({"auction":auction,"mine":mine,"gift":21,"title":"Fixture","status":status})
}

#[test]
fn auction_reload_rejects_older_versions_and_refreshes_user_state_on_not_modified() {
    let replies = json!({(STATE):[
        state_response(21,live_auction(7,&[42,99]),my_live(Some(140),1,false),&[wire_user(42,"Bidder")],true),
        state_response(21,live_auction(3,&[]),my_live(Some(143),2,false),&[],true),
        state_response(21,words(&[0xfe333952]),my_live(None,3,true),&[],true),
        state_response(21,fixture_finished(),my_live(Some(151),4,false),&[],true),
        state_response(21,live_auction(13,&[42,99]),my_live(Some(180),5,false),&[],false)
    ]});
    let snapshot = |acquired: Option<u32>| {
        action(
            "auctionState",
            json!({"name":"auction","acquired":acquired}),
        )
    };
    let load = named("auctionLoad", "auction");
    let live = live_value(7, &[42]);
    let active = auction_status(21, true, true, false, Some(42));
    let ended = context_value(
        fixture_finished_value(),
        my_value(Some(151), 4, false),
        auction_status(21, false, false, true, None),
    );
    let requests = [0, 7, 7, 7, 0].map(|version| state_request(21, version));
    check([contract(
        &[],
        replies,
        vec![
            action(
                "startAuction",
                json!({"name":"auction","gift":unique(91,"gift-91")}),
            ),
            snapshot(Some(1)),
            action("storedPeer", json!({"peer":42})),
            load.clone(),
            snapshot(Some(2)),
            load.clone(),
            snapshot(Some(3)),
            load.clone(),
            snapshot(Some(4)),
            load,
            wait_requests(STATE, 5),
            snapshot(None),
        ],
        vec![
            context_value(live.clone(), my_value(Some(140), 1, false), active.clone()),
            json!("Bidder"),
            context_value(live.clone(), my_value(Some(143), 2, false), active),
            context_value(
                live,
                my_value(None, 3, true),
                auction_status(21, false, true, false, None),
            ),
            ended.clone(),
            json!(true),
            ended,
        ],
        json!({(STATE):requests}),
    )]);
}

#[test]
fn acquired_gifts_resolve_users_and_groups_and_keep_optional_fields_distinct() {
    let base = |peer, flags, amount, position| {
        wire([
            words(&[0x42b00348, flags]),
            peer,
            words(&[7240]),
            long(amount),
            words(&[2, position]),
        ])
    };
    let note = wire([
        words(&[0x751f3146]),
        text("Auction prize"),
        vector(&[words(&[0xbd610bc9, 0, 7])]),
    ]);
    let winner = wire([base(peer(42, 0x59511722), 7, LARGE, 3), note, words(&[14])]);
    let group = base(peer(441, 0x36c6019a), 0, 58, 1);
    let unresolved = base(peer(99, 0x59511722), 0, 55, 9);
    let page = wire([
        words(&[0x7d5bd1f0]),
        vector(&[winner, unresolved, group]),
        vector(&[wire_user(42, "Winner")]),
        vector(&[wire_group(441, "Winners Group")]),
    ]);
    let empty = wire([words(&[0x7d5bd1f0]), vector(&[]), vector(&[]), vector(&[])]);
    let id = LARGE + 4;
    let group = (1_u64 << 32) + 441;
    let acquired = action("acquired", json!({"id":id}));
    check([contract(
        &[],
        json!({(ACQUIRED):[page,"ACQUIRED_REJECTED",empty]}),
        vec![
            acquired.clone(),
            action("storedPeer", json!({"peer":42})),
            action("storedPeer", json!({"peer":group})),
            acquired.clone(),
            acquired,
        ],
        vec![
            json!([
                {"peer":42,"hidden":true,"date":7240,"amount":LARGE,"round":2,"position":3,"text":"Auction prize",
                    "entities":[["bold",0,7]],"number":14},
                {"peer":group,"hidden":false,"date":7240,"amount":58,"round":2,"position":1,"text":null,"entities":null,"number":null}
            ]),
            json!("Winner"),
            json!("Winners Group"),
            json!([]),
            json!([]),
        ],
        json!({(ACQUIRED):vec![wire([words(&[0x6ba2cbec]),long(id)]);3]}),
    )]);
}

fn active_auction(id: i64, state: Vec<u8>, mine: Vec<u8>, valid: bool) -> Vec<u8> {
    wire([
        words(&[0xd31bc45d]),
        wire_auction_gift(id, valid),
        state,
        mine,
    ])
}

fn active_page(entries: &[Vec<u8>]) -> Vec<u8> {
    wire([
        words(&[0xaef6abbc]),
        vector(entries),
        vector(&[wire_user(42, "Top Bidder")]),
        vector(&[]),
    ])
}

fn lookup(name: &str, reference: Value) -> Value {
    action("lookup", json!({"name":name,"reference":reference}))
}

fn manager_state(count: u32) -> Value {
    action("managerState", json!({"count":count}))
}

fn same_auction(name: &str, other: &str) -> Value {
    action("sameAuction", json!({"name":name,"other":other}))
}

#[test]
fn auction_manager_preserves_context_identity_and_publishes_only_sorted_active_bids() {
    let live = |gift, version, bid, acquired| {
        active_auction(
            gift,
            live_auction(version, &[42, 99]),
            my_live(bid, acquired, false),
            true,
        )
    };
    let initial = active_page(&[
        live(33, 4, Some(130), 1),
        live(21, 7, Some(120), 2),
        live(44, 6, None, 0),
        active_auction(55, fixture_finished(), my_live(Some(300), 7, false), true),
        active_auction(
            66,
            live_auction(5, &[42, 99]),
            my_live(Some(400), 9, false),
            false,
        ),
    ]);
    let expanded = active_page(&[live(33, 14, Some(500), 8), live(61, 11, Some(215), 3)]);
    let slug = wire([
        words(&[0x5c9ff4d6, 0x7ab58308]),
        text("new-auction"),
        words(&[0]),
    ]);
    let new_auction = state_response(
        71,
        live_auction(12, &[42, 99]),
        my_live(Some(230), 2, false),
        &[],
        true,
    );
    let status_21 = auction_status(21, true, true, false, Some(42));
    let status_33 = auction_status(33, true, true, false, Some(42));
    let status_71 = auction_status(71, true, true, false, Some(42));
    let first_page = json!([[21, 120], [33, 130]]);
    let expanded_page = json!([[21, 120], [33, 130], [61, 215]]);
    let reload = action("reloadManager", json!({}));
    let mut expected_requests = vec![
        state_request(21, 7),
        state_request(33, 4),
        state_request(44, 6),
        state_request(55, 0),
        state_request(33, 14),
        state_request(61, 11),
        slug.clone(),
        state_request(71, 12),
        state_request(71, 12),
        state_request(991, 0),
    ];
    expected_requests.sort();
    let mut case = contract(
        &[],
        json!({(ACTIVE):[initial,words(&[0xdb33dad0]),expanded]}),
        vec![
            action("startManager", json!({})),
            manager_state(2),
            lookup("first", ref_id(21)),
            lookup("second", ref_id(33)),
            lookup("noBid", ref_id(44)),
            lookup("finished", ref_id(55)),
            reload.clone(),
            wait_requests(ACTIVE, 2),
            lookup("afterNotModified", ref_id(33)),
            same_auction("second", "afterNotModified"),
            manager_state(2),
            reload,
            manager_state(3),
            lookup("afterExpansion", ref_id(33)),
            same_auction("second", "afterExpansion"),
            lookup("fetched", json!({"kind":"slug","slug":"new-auction"})),
            lookup("byId", ref_id(71)),
            same_auction("fetched", "byId"),
            manager_state(4),
            action(
                "replaceAuction",
                json!({"name":"replacement","source":"fetched",
                "mine":{"returned":false,"acquired":2,"date":7201,"minimum":101,"peer":42}}),
            ),
            manager_state(3),
            lookup("afterReplace", ref_id(71)),
            same_auction("replacement", "afterReplace"),
            action(
                "updateAuctionState",
                json!({"name":"first","auction":finished([7200,7250],127,None,None)}),
            ),
            manager_state(2),
            action(
                "updateMyState",
                json!({"name":"second",
                "mine":{"returned":false,"acquired":1,"date":7201,"minimum":101,"peer":42}}),
            ),
            manager_state(1),
            lookup("missing", ref_id(991)),
            wait_requests(STATE, 10),
        ],
        vec![
            first_page.clone(),
            status_21,
            status_33.clone(),
            auction_status(44, false, true, false, None),
            auction_status(55, false, false, true, None),
            json!(true),
            status_33.clone(),
            json!(true),
            first_page,
            expanded_page.clone(),
            status_33,
            json!(true),
            status_71.clone(),
            status_71,
            json!(true),
            json!([[21, 120], [33, 130], [61, 215], [71, 230]]),
            expanded_page,
            auction_status(71, false, true, false, None),
            json!(true),
            json!([[33, 130], [61, 215]]),
            json!([[61, 215]]),
            Value::Null,
            json!(true),
        ],
        json!({(ACTIVE):vec![wire([words(&[0xa5d0514d]),long(0)]);3],(STATE):expected_requests}),
    );
    case.0["routes"] = json!({(STATE):{"cases":[{"request":slug,"reply":new_auction}],"fallback":"NO_STATE_REFRESH"}});
    check_with([case], |actual| {
        let mut payloads: Vec<Vec<u8>> =
            serde_json::from_value(actual["payloads"][STATE].take()).unwrap();
        payloads.sort();
        actual["payloads"][STATE] = json!(payloads);
    });
}

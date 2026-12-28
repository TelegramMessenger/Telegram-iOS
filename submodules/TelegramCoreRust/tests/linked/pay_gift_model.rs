use serde_json::{json, Value};

type Bytes = Vec<u8>;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn int(n: i32) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn raw(data: &[u8]) -> Bytes {
    let mut out = vec![data.len() as u8];
    out.extend_from_slice(data);
    out.resize(out.len().next_multiple_of(4), 0);
    out
}
fn text(s: &str) -> Bytes {
    raw(s.as_bytes())
}
fn vector(items: Vec<Bytes>) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn channel_peer(id: i64) -> Bytes {
    [words(&[0xa2a5371e]), long(id)].concat()
}
fn document(id: i64) -> Bytes {
    [
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(id + 1),
        raw(&[1, 2]),
        int(100),
        text("application/x-tgsticker"),
        long(2048),
        int(4),
        vector(vec![[words(&[0x15590068]), text("s.tgs")].concat()]),
    ]
    .concat()
}

struct Generic {
    flags: u32,
    id: i64,
    sticker: Bytes,
    price: i64,
    availability: Vec<Bytes>,
    resale: Vec<Bytes>,
    convert: i64,
    tail: Vec<Bytes>,
}
impl Generic {
    fn wire(&self) -> Bytes {
        [
            words(&[0x313a9547, self.flags]),
            long(self.id),
            self.sticker.clone(),
            long(self.price),
            self.availability.concat(),
            self.resale.concat(),
            long(self.convert),
            self.tail.concat(),
        ]
        .concat()
    }
}

fn hash(name: &str) -> i32 {
    let data = name.as_bytes();
    let mix = |k: u32| {
        k.wrapping_mul(0xcc9e2d51)
            .rotate_left(15)
            .wrapping_mul(0x1b873593)
    };
    let mut h = -137723950i32 as u32;
    let mut blocks = data.chunks_exact(4);
    for block in &mut blocks {
        h ^= mix(u32::from_le_bytes(block.try_into().unwrap()));
        h = h.rotate_left(13).wrapping_mul(5).wrapping_add(0xe6546b64);
    }
    let tail = blocks.remainder();
    if !tail.is_empty() {
        let mut k = 0u32;
        for (n, byte) in tail.iter().enumerate() {
            k ^= (*byte as u32) << (8 * n);
        }
        h ^= mix(k);
    }
    h ^= data.len() as u32;
    h ^= h >> 16;
    h = h.wrapping_mul(0x85ebca6b);
    h ^= h >> 13;
    h = h.wrapping_mul(0xc2b2ae35);
    (h ^ (h >> 16)) as i32
}

const TYPES: [&str; 17] = [
    "StarGift",
    "Gift",
    "UniqueGift",
    "Availability",
    "SoldOut",
    "PerUserLimit",
    "Background",
    "PeerId",
    "Attribute",
    "CurrencyAmount",
    "StarsAmount",
    "PeerCollectibleColor",
    "TelegramMediaFile",
    "CloudDocumentMediaResource",
    "TelegramMediaFileAttribute",
    "MessageTextEntity",
    "StickerPackReference",
];

struct Reader<'a>(&'a [u8]);
impl<'a> Reader<'a> {
    fn take(&mut self, n: usize) -> &'a [u8] {
        let (head, tail) = self.0.split_at(n);
        self.0 = tail;
        head
    }
    fn i32(&mut self) -> i32 {
        i32::from_le_bytes(self.take(4).try_into().unwrap())
    }
    fn i64(&mut self) -> i64 {
        i64::from_le_bytes(self.take(8).try_into().unwrap())
    }
    fn sized(&mut self) -> &'a [u8] {
        let n = self.i32() as usize;
        self.take(n)
    }
    fn object(&mut self) -> Value {
        let kind = self.i32();
        let name = TYPES
            .iter()
            .find(|name| hash(name) == kind)
            .map(|name| name.to_string())
            .unwrap_or_else(|| kind.to_string());
        let body = self.sized();
        json!([name, tree(body)])
    }
}

fn tree(data: &[u8]) -> Value {
    let mut r = Reader(data);
    let mut fields = vec![];
    while !r.0.is_empty() {
        let n = r.take(1)[0] as usize;
        let key = String::from_utf8(r.take(n).to_vec()).unwrap();
        let value = match r.take(1)[0] {
            0 => json!({"i": r.i32()}),
            1 => json!({"l": r.i64()}),
            2 => json!({"b": r.take(1)[0] != 0}),
            4 => json!({"s": std::str::from_utf8(r.sized()).unwrap()}),
            5 => json!({"o": r.object()}),
            6 => {
                let count = r.i32();
                json!({"ints": (0..count).map(|_| r.i32()).collect::<Vec<_>>()})
            }
            8 => {
                let count = r.i32();
                json!({"objs": (0..count).map(|_| r.object()).collect::<Vec<_>>()})
            }
            10 => {
                let bytes = r.sized();
                if key == "file" || key == "data" {
                    json!({"postbox": tree(bytes)})
                } else if matches!(bytes.first(), Some(b'{' | b'[')) {
                    json!({"json": serde_json::from_slice::<Value>(bytes).unwrap()})
                } else {
                    json!({"hex": bytes.iter().map(|x| format!("{x:02x}")).collect::<String>()})
                }
            }
            11 => Value::Null,
            other => panic!("kind {other}"),
        };
        fields.push(json!([key, value]));
    }
    Value::Array(fields)
}

fn i(k: &str, v: i32) -> Value {
    json!([k, {"i": v}])
}
fn l(k: &str, v: i64) -> Value {
    json!([k, {"l": v}])
}
fn s(k: &str, v: &str) -> Value {
    json!([k, {"s": v}])
}
fn nil(k: &str) -> Value {
    json!([k, null])
}
fn o(k: &str, name: &str, fields: Vec<Value>) -> Value {
    json!([k, {"o": [name, fields]}])
}
fn objs(k: &str, items: Vec<Value>) -> Value {
    json!([k, {"objs": items}])
}
fn item(name: &str, fields: Vec<Value>) -> Value {
    json!([name, fields])
}
fn root(kind: i32, name: &str, value: Vec<Value>) -> Value {
    json!([o(
        "_",
        "StarGift",
        vec![i("type", kind), o("value", name, value)]
    )])
}
fn peer(k: &str, id: i64) -> Value {
    o(k, "PeerId", vec![l("iv", id)])
}

fn file_fields(id: i64) -> Vec<Value> {
    let mut media = 5i32.to_le_bytes().to_vec();
    media.extend_from_slice(&id.to_le_bytes());
    let media: String = media.iter().map(|x| format!("{x:02x}")).collect();
    vec![
        json!(["i", {"hex": media}]),
        nil("prf"),
        o(
            "r",
            "CloudDocumentMediaResource",
            vec![
                i("d", 4),
                l("f", id),
                l("a", id + 1),
                l("n64", 2048),
                json!(["fr", {"hex": "0102"}]),
                s("fn", "s.tgs"),
            ],
        ),
        objs("pr", vec![]),
        objs("vr", vec![]),
        nil("cv"),
        nil("itd"),
        s("mt", "application/x-tgsticker"),
        l("s64", 2048),
        objs(
            "at",
            vec![item(
                "TelegramMediaFileAttribute",
                vec![i("t", 0), s("fn", "s.tgs")],
            )],
        ),
        objs("arep", vec![]),
    ]
}
fn file_data(k: &str, id: i64) -> Value {
    json!([k, {"postbox": [o("_", "TelegramMediaFile", file_fields(id))]}])
}
fn observe(gifts: Vec<Bytes>) -> Vec<Value> {
    super::require_linked_backend();
    let mut out = crate::common::batch("linked-pay_gift_model", &[json!({"gifts": gifts})]);
    let Value::Array(rows) = out.remove(0) else {
        panic!("rows")
    };
    rows.into_iter()
        .map(|mut row| {
            if row.is_null() {
                return row;
            }
            for key in ["stored", "object", "restored", "rebuilt"] {
                let hex = row[key].as_str().unwrap().to_owned();
                let data: Vec<u8> = (0..hex.len())
                    .step_by(2)
                    .map(|n| u8::from_str_radix(&hex[n..n + 2], 16).unwrap())
                    .collect();
                row[key] = tree(&data);
            }
            row
        })
        .collect()
}

fn row(
    stored: &Value,
    object: &Value,
    restored: &Value,
    rebuilt: &Value,
    equal: [bool; 2],
    info: Value,
    sale: Value,
) -> Value {
    json!({"stored": stored, "object": object, "restored": restored, "rebuilt": rebuilt, "equal": equal, "info": info, "sale": sale})
}

#[test]
fn catalog_gifts_keep_every_field_in_both_stored_forms() {
    let full = Generic {
        flags: 1 | 2 | 4 | 8 | 16 | 32 | 64 | 128 | 256 | 512 | 1024 | 2048 | 4096 | 8192 | 16384,
        id: 7001,
        sticker: document(31),
        price: 500,
        availability: vec![int(3), int(10)],
        resale: vec![long(2)],
        convert: 400,
        tail: vec![
            int(1111),
            int(2222),
            long(25),
            long(600),
            text("Bear"),
            channel_peer(66),
            int(5),
            int(4),
            int(3333),
            text("bear-auction"),
            int(50),
            int(4444),
            int(12),
            [words(&[0xaff56398]), int(1), int(2), int(3)].concat(),
        ],
    };
    let plain = Generic {
        flags: 1,
        id: 7002,
        sticker: document(32),
        price: 15,
        availability: vec![int(9), int(20)],
        resale: vec![],
        convert: 13,
        tail: vec![],
    };
    let empty = Generic {
        flags: 0,
        id: 7003,
        sticker: [words(&[0x36f8c871]), long(33)].concat(),
        price: 1,
        availability: vec![],
        resale: vec![],
        convert: 1,
        tail: vec![],
    };
    let rows = observe(vec![full.wire(), plain.wire(), empty.wire()]);

    let background = vec![i("centerColor", 1), i("edgeColor", 2), i("textColor", 3)];
    let sold = vec![i("firstSale", 1111), i("lastSale", 2222)];
    let availability = vec![
        i("remains", 3),
        i("total", 10),
        l("resale", 2),
        l("minResaleStars", 600),
    ];
    let limit = vec![i("total", 5), i("remains", 4)];
    let stored = root(
        0,
        "Gift",
        vec![
            l("id", 7001),
            s("title", "Bear"),
            file_data("file", 31),
            l("price", 500),
            l("convertStars", 400),
            o("availability", "Availability", availability.clone()),
            o("soldOut", "SoldOut", sold.clone()),
            i("flags", 31),
            l("upgradeStars", 25),
            peer("releasedBy", 8589934658),
            o("perUserLimit", "PerUserLimit", limit.clone()),
            i("lockedUntilDate", 3333),
            s("auctionSlug", "bear-auction"),
            i("auctionGiftsPerRound", 50),
            i("auctionStartDate", 4444),
            i("upgradeVariantsCount", 12),
            o("background", "Background", background.clone()),
        ],
    );
    let object = root(
        0,
        "Gift",
        vec![
            l("id", 7001),
            s("title", "Bear"),
            o("file", "TelegramMediaFile", file_fields(31)),
            l("price", 500),
            l("convertStars", 400),
            o("availability", "Availability", availability),
            o("soldOut", "SoldOut", sold),
            i("flags", 31),
            l("upgradeStars", 25),
            l("releasedBy", 8589934658),
            o("perUserLimit", "PerUserLimit", limit),
            i("lockedUntilDate", 3333),
            s("auctionSlug", "bear-auction"),
            i("auctionGiftsPerRound", 50),
            i("auctionStartDate", 4444),
            i("upgradeVariantsCount", 12),
            o("background", "Background", background),
        ],
    );
    assert_eq!(
        rows[0],
        row(
            &stored,
            &object,
            &stored,
            &object,
            [true, true],
            json!([7001, "Bear", 8589934658i64]),
            Value::Null,
        )
    );

    let few = vec![i("remains", 9), i("total", 20), l("resale", 0)];
    let stored = root(
        0,
        "Gift",
        vec![
            l("id", 7002),
            file_data("file", 32),
            l("price", 15),
            l("convertStars", 13),
            o("availability", "Availability", few.clone()),
            i("flags", 0),
        ],
    );
    let object = |minimum: Value| {
        root(
            0,
            "Gift",
            vec![
                l("id", 7002),
                nil("title"),
                o("file", "TelegramMediaFile", file_fields(32)),
                l("price", 15),
                l("convertStars", 13),
                o(
                    "availability",
                    "Availability",
                    [few.clone(), vec![minimum]].concat(),
                ),
                nil("soldOut"),
                i("flags", 0),
                nil("upgradeStars"),
                nil("releasedBy"),
                nil("perUserLimit"),
                nil("lockedUntilDate"),
                nil("auctionSlug"),
                nil("auctionGiftsPerRound"),
                nil("auctionStartDate"),
                nil("upgradeVariantsCount"),
                nil("background"),
            ],
        )
    };
    assert_eq!(
        rows[1],
        row(
            &stored,
            &object(nil("minResaleStars")),
            &stored,
            &object(l("minResaleStars", 0)),
            [true, false],
            json!([7002, "", null]),
            Value::Null,
        )
    );
    assert_eq!(rows[2], Value::Null);
}

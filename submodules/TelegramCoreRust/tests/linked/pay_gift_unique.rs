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
fn user_peer(id: i64) -> Bytes {
    [words(&[0x59511722]), long(id)].concat()
}
fn channel_peer(id: i64) -> Bytes {
    [words(&[0xa2a5371e]), long(id)].concat()
}
fn stars(amount: i64, nanos: i32) -> Bytes {
    [words(&[0xbbb6b4a3]), long(amount), int(nanos)].concat()
}
fn ton(amount: i64) -> Bytes {
    [words(&[0x74aee3e0]), long(amount)].concat()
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
fn b(k: &str, v: bool) -> Value {
    json!([k, {"b": v}])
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
fn ints(k: &str, v: &[i32]) -> Value {
    json!([k, {"ints": v}])
}
fn blob(k: &str, v: Value) -> Value {
    json!([k, {"json": v}])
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
fn object_file(id: i64) -> Value {
    o("file", "TelegramMediaFile", file_fields(id))
}
fn codable_file(id: i64) -> Value {
    o("file", "TelegramMediaFile", vec![file_data("data", id)])
}

fn observe(gifts: Vec<Bytes>) -> Vec<Value> {
    super::require_linked_backend();
    let mut out = crate::common::batch("linked-pay_gift_unique", &[json!({"gifts": gifts})]);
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

fn rarity(permille: i32) -> Bytes {
    [words(&[0x36437737]), int(permille)].concat()
}

struct Unique {
    flags: u32,
    head: Vec<Bytes>,
    id: i64,
    owner: Vec<Bytes>,
    attributes: Vec<Bytes>,
    tail: Vec<Bytes>,
}
impl Unique {
    fn wire(&self) -> Bytes {
        [
            words(&[0xc6f3afb3, self.flags]),
            self.head.concat(),
            long(self.id),
            long(self.id + 1),
            text("Cake"),
            text("Cake-5"),
            int(5),
            self.owner.concat(),
            vector(self.attributes.clone()),
            int(17),
            int(100),
            self.tail.concat(),
        ]
        .concat()
    }
}

#[test]
fn unique_gifts_keep_attributes_prices_and_colors() {
    let model = |crafted: u32, name: &str, id: i64, weight: Bytes| {
        [
            words(&[0x565251e2, crafted]),
            text(name),
            document(id),
            weight,
        ]
        .concat()
    };
    let attributes = vec![
        model(1, "Gold", 41, rarity(15)),
        [
            words(&[0x4e7085ea]),
            text("Dots"),
            document(42),
            words(&[0xf08d516b]),
        ]
        .concat(),
        [
            words(&[0x9f2504e4]),
            text("Sky"),
            int(9),
            int(10),
            int(11),
            int(12),
            int(13),
            words(&[0x78fbf3a8]),
        ]
        .concat(),
        model(0, "Iron", 43, words(&[0xcef7e7a8])),
        model(0, "Wood", 44, words(&[0xdbce6389])),
        [
            words(&[0xe0bff26c, 3]),
            user_peer(58),
            user_peer(59),
            int(1234),
            words(&[0x751f3146]),
            text("hi"),
            vector(vec![[words(&[0xbd610bc9]), int(0), int(2)].concat()]),
        ]
        .concat(),
        [words(&[0xe0bff26c, 0]), user_peer(60), int(1235)].concat(),
        [words(&[0x39d99013]), long(1)].concat(),
    ];
    let attributes: Vec<Bytes> = attributes.into_iter().take(7).collect();
    let color = [
        words(&[0xb9c0639a, 3]),
        long(70),
        long(71),
        long(72),
        int(-1),
        vector(vec![int(1), int(-2)]),
        int(3),
        vector(vec![int(4)]),
    ]
    .concat();
    let full = Unique {
        flags: 1
            | 2
            | 4
            | 8
            | 16
            | 32
            | 128
            | 256
            | 512
            | 1024
            | 2048
            | 4096
            | 8192
            | 16384
            | 65536
            | 131072
            | 262144
            | 524288
            | 1048576
            | 2097152
            | 4194304,
        head: vec![long(900), int(250)],
        id: 8001,
        owner: vec![user_peer(55), text("Owner"), text("EQaddress")],
        attributes,
        tail: vec![
            text("EQgift"),
            vector(vec![stars(30, 5), ton(4_000_000_000)]),
            channel_peer(66),
            long(1500),
            text("USD"),
            long(1600),
            user_peer(57),
            color,
            channel_peer(68),
            int(20),
            int(125),
            long(1700),
        ],
    };
    let rows = observe(vec![full.wire()]);

    let head = |owner: Value| {
        vec![
            l("id", 8001),
            l("giftId", 8002),
            s("title", "Cake"),
            i("number", 5),
            s("slug", "Cake-5"),
            owner,
        ]
    };
    let weight = |kind: i32| vec![i("rarityType", kind)];
    let permille = vec![i("rarityType", 0), i("rarity", 15)];
    let named = |kind: i32, name: &str| vec![i("type", kind), s("name", name)];
    let colors = vec![
        i("id", 9),
        i("innerColor", 10),
        i("outerColor", 11),
        i("patternColor", 12),
        i("textColor", 13),
    ];
    let bold = vec![i("start", 0), i("end", 2), i("_rawValue", 6)];
    let listed = |file: fn(i64) -> Value, absent: fn(&str) -> Vec<Value>| {
        let entry = |fields: Vec<Vec<Value>>| item("Attribute", fields.concat());
        let model = |name: &str, id: i64, weight: Vec<Value>, crafted: bool| {
            entry(vec![
                named(0, name),
                vec![file(id)],
                weight,
                vec![b("crafted", crafted)],
            ])
        };
        vec![
            model("Gold", 41, permille.clone(), true),
            entry(vec![named(1, "Dots"), vec![file(42)], weight(1)]),
            entry(vec![named(2, "Sky"), colors.clone(), weight(2)]),
            model("Iron", 43, weight(3), false),
            model("Wood", 44, weight(4), false),
            entry(vec![vec![
                i("type", 3),
                l("sendPeerId", 58),
                l("recipientPeerId", 59),
                i("date", 1234),
                s("text", "hi"),
                objs("entities", vec![item("MessageTextEntity", bold.clone())]),
            ]]),
            entry(vec![
                vec![i("type", 3)],
                absent("sendPeerId"),
                vec![l("recipientPeerId", 60), i("date", 1235)],
                absent("text"),
                absent("entities"),
            ]),
        ]
    };
    let amount = |value: i64, nanos: i32, currency: i32| {
        item(
            "CurrencyAmount",
            vec![
                o(
                    "a",
                    "StarsAmount",
                    vec![l("value", value), i("nanos", nanos)],
                ),
                i("c", currency),
            ],
        )
    };
    let stored = root(
        1,
        "UniqueGift",
        [
            head(s("ownerAddress", "EQaddress")),
            vec![
                objs("attributes", listed(codable_file, |_| vec![])),
                o(
                    "availability",
                    "Availability",
                    vec![i("issued", 17), i("total", 100)],
                ),
                s("giftAddress", "EQgift"),
                objs(
                    "resellAmounts",
                    vec![amount(30, 5, 0), amount(4_000_000_000, 0, 1)],
                ),
                b("resellForTonOnly", true),
                peer("releasedBy", 8589934658),
                l("valueAmount", 1500),
                s("valueCurrency", "USD"),
                l("valueUsdAmount", 1600),
                i("flags", 31),
                l("themePeerId", 57),
                o(
                    "peerColor",
                    "PeerCollectibleColor",
                    vec![
                        l("collectibleId", 70),
                        l("giftEmojiFileId", 71),
                        l("backgroundEmojiId", 72),
                        i("accentColor", -1),
                        ints("colors", &[1, -2]),
                        i("darkAccentColor", 3),
                        ints("darkColors", &[4]),
                    ],
                ),
                l("hostPeerId", 8589934660),
                l("minOfferStars", 20),
                l("minOfferNanotons", 900),
                i("feeBps", 250),
                i("craftChancePermille", 125),
                l("valueWeekAgoUsdAmount", 1700),
            ],
        ]
        .concat(),
    );
    let object = root(
        1,
        "UniqueGift",
        [
            head(s("ownerAddress", "EQaddress")),
            vec![
                objs("attributes", listed(object_file, |key| vec![nil(key)])),
                o(
                    "availability",
                    "Availability",
                    vec![i("issued", 17), i("total", 100)],
                ),
                s("giftAddress", "EQgift"),
                blob(
                    "resellAmounts",
                    json!([
                        {"a": {"value": 30, "nanos": 5}, "c": 0},
                        {"a": {"value": 4_000_000_000i64, "nanos": 0}, "c": 1}
                    ]),
                ),
                b("resellForTonOnly", true),
                l("releasedBy", 8589934658),
                l("valueAmount", 1500),
                s("valueCurrency", "USD"),
                l("valueUsdAmount", 1600),
                i("flags", 31),
                l("themePeerId", 57),
                blob(
                    "peerColor",
                    json!({
                        "collectibleId": 70,
                        "giftEmojiFileId": 71,
                        "backgroundEmojiId": 72,
                        "accentColor": -1,
                        "colors": [1, -2],
                        "darkAccentColor": 3,
                        "darkColors": [4]
                    }),
                ),
                l("hostPeerId", 8589934660),
                l("minOfferStars", 20),
                l("minOfferNanotons", 900),
                i("feeBps", 250),
                i("craftChancePermille", 125),
                l("valueWeekAgoUsdAmount", 1700),
            ],
        ]
        .concat(),
    );
    assert_eq!(
        rows[0],
        row(
            &stored,
            &object,
            &stored,
            &object,
            [true, false],
            json!([8002, "Cake", 8589934658i64]),
            json!([true, true, true, true]),
        )
    );
}

#[test]
fn bare_unique_gifts_pick_owners_and_on_chain_states() {
    let bare = |flags: u32, id: i64, owner: Vec<Bytes>, tail: Vec<Bytes>| {
        Unique {
            flags,
            head: vec![],
            id,
            owner,
            attributes: vec![],
            tail,
        }
        .wire()
    };
    let named = bare(2, 1, vec![text("Ann")], vec![]);
    let fixed = bare(
        1 | 16 | (1 << 19),
        3,
        vec![user_peer(55)],
        vec![vector(vec![ton(10)])],
    );
    let custody = bare(16 | (1 << 21), 5, vec![], vec![vector(vec![ton(11)])]);
    let auction = bare(16 | (1 << 17), 7, vec![], vec![vector(vec![ton(12)])]);
    let resale = bare(16, 9, vec![], vec![vector(vec![stars(13, 0)])]);
    let rows = observe(vec![named, fixed, custody, auction, resale]);

    let fields = |id: i64, owner: Vec<Value>, rest: Vec<Value>, object: bool| {
        let mut out = vec![
            l("id", id),
            l("giftId", id + 1),
            s("title", "Cake"),
            i("number", 5),
            s("slug", "Cake-5"),
        ];
        out.extend(owner);
        out.push(if object {
            objs("attributes", vec![])
        } else {
            ints("attributes", &[])
        });
        out.push(o(
            "availability",
            "Availability",
            vec![i("issued", 17), i("total", 100)],
        ));
        out.extend(rest);
        root(1, "UniqueGift", out)
    };
    let codable = |prices: Option<Value>, flags: i32| {
        let mut out: Vec<Value> = prices.into_iter().collect();
        out.push(b("resellForTonOnly", false));
        out.push(i("flags", flags));
        out
    };
    let postbox = |prices: Value, flags: i32| {
        vec![
            nil("giftAddress"),
            prices,
            b("resellForTonOnly", false),
            nil("releasedBy"),
            nil("valueAmount"),
            nil("valueCurrency"),
            nil("valueUsdAmount"),
            i("flags", flags),
            nil("themePeerId"),
            nil("peerColor"),
            nil("hostPeerId"),
            nil("minOfferStars"),
            nil("minOfferNanotons"),
            nil("feeBps"),
            nil("craftChancePermille"),
            nil("valueWeekAgoUsdAmount"),
        ]
    };
    let owner = vec![s("ownerName", "Ann")];
    let stored = fields(1, owner.clone(), codable(None, 0), false);
    let restored = fields(
        1,
        owner.clone(),
        codable(Some(ints("resellAmounts", &[])), 0),
        false,
    );
    let object = fields(1, owner, postbox(nil("resellAmounts"), 0), true);
    assert_eq!(
        rows[0],
        row(
            &stored,
            &object,
            &restored,
            &object,
            [false, true],
            json!([2, "Cake", null]),
            json!([false, false, false, false]),
        )
    );

    let cases: [(usize, i64, Vec<Value>, i64, i32, i32, i32, [bool; 4]); 4] = [
        (
            1,
            3,
            vec![l("ownerPeerId", 55)],
            10,
            0,
            1,
            12,
            [false, true, true, true],
        ),
        (2, 5, vec![], 11, 0, 1, 16, [true, true, true, true]),
        (3, 7, vec![], 12, 0, 1, 4, [false, true, true, false]),
        (4, 9, vec![], 13, 0, 0, 0, [false, false, false, false]),
    ];
    for (index, id, owner, value, nanos, currency, flags, sale) in cases {
        let price = objs(
            "resellAmounts",
            vec![item(
                "CurrencyAmount",
                vec![
                    o(
                        "a",
                        "StarsAmount",
                        vec![l("value", value), i("nanos", nanos)],
                    ),
                    i("c", currency),
                ],
            )],
        );
        let stored = fields(id, owner.clone(), codable(Some(price), flags), false);
        let object = fields(
            id,
            owner,
            postbox(
                blob(
                    "resellAmounts",
                    json!([{"a": {"value": value, "nanos": nanos}, "c": currency}]),
                ),
                flags,
            ),
            true,
        );
        assert_eq!(
            rows[index],
            row(
                &stored,
                &object,
                &stored,
                &object,
                [true, true],
                json!([id + 1, "Cake", null]),
                json!(sale),
            ),
            "case {index}"
        );
    }
}

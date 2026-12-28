use serde_json::{json, Value};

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

fn mine(bid: Option<(i64, u32, i64, Vec<u8>)>, acquired: u32, returned: bool) -> Vec<u8> {
    let flags = u32::from(bid.is_some()) | (u32::from(returned) << 1);
    let amount = bid
        .map(|(amount, date, minimum, peer)| {
            wire([long(amount), words(&[date]), long(minimum), peer])
        })
        .unwrap_or_default();
    wire([words(&[0x2eeed1c4, flags]), amount, words(&[acquired])])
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

fn live(version: u32, acquired: u32) -> (Vec<u8>, Vec<u8>) {
    let state = ongoing(
        version,
        [2_000_000_000, 2_000_010_000],
        101,
        &[(1, 351, 7201)],
        &[],
        [2_000_001_000, 9, 4, 1, 2],
        &[words(&[0x3aae0528, 1, 500])],
    );
    let user = mine(
        Some((500, 7201, 101, peer(42, 0x59511722))),
        acquired,
        false,
    );
    (state, user)
}

fn fetched(gift: i64, version: u32, acquired: u32, timeout: u32) -> Vec<u8> {
    let (state, user) = live(version, acquired);
    wire([
        words(&[0x6b39f4ec]),
        wire_auction_gift(gift, true),
        state,
        user,
        words(&[timeout]),
        vector(&[]),
        vector(&[]),
    ])
}

fn active(gifts: &[(i64, u32, u32)], invalid: Option<i64>) -> Vec<u8> {
    let mut entries: Vec<_> = gifts
        .iter()
        .map(|&(gift, version, acquired)| {
            let (state, user) = live(version, acquired);
            wire([
                words(&[0xd31bc45d]),
                wire_auction_gift(gift, true),
                state,
                user,
            ])
        })
        .collect();
    if let Some(gift) = invalid {
        let (state, user) = live(1, 0);
        entries.push(wire([
            words(&[0xd31bc45d]),
            wire_auction_gift(gift, false),
            state,
            user,
        ]));
    }
    wire([
        words(&[0xaef6abbc]),
        vector(&entries),
        vector(&[]),
        vector(&[]),
    ])
}

fn active_request() -> Vec<u8> {
    wire([words(&[0xa5d0514d]), long(0)])
}

fn short(update: Vec<u8>) -> Vec<u8> {
    wire([words(&[0x78d4dec1]), update, words(&[7200])])
}

fn state_update(gift: i64, state: Vec<u8>) -> Vec<u8> {
    short(wire([words(&[0x48e246c2]), long(gift), state]))
}

fn my_update(gift: i64, acquired: u32) -> Vec<u8> {
    let (_, user) = live(1, acquired);
    short(wire([words(&[0xdc58f31e]), long(gift), user]))
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-pay_auction_manager", &[input])
        .pop()
        .unwrap()
}

#[test]
fn manager_applies_pushed_auction_updates_and_reloads_for_unknown_auctions() {
    let active_method = "payments.getStarGiftActiveAuctions";
    let observed = run(json!({
        "states": [
            [state_request(810, 5), fetched(810, 5, 2, 2_000_000_000)],
            [state_request(820, 2), fetched(820, 2, 7, 2_000_000_000)],
        ],
        "active": [
            active(&[(810, 5, 1)], Some(890)),
            active(&[(810, 9, 8), (820, 2, 6)], None),
            words(&[0xdb33dad0]),
        ],
        "steps": [
            ["manager"],
            ["requests", active_method, 1],
            ["listed", 1],
            ["lookup", "first", 810],
            ["state", "first", 2],
            ["push", state_update(810, live(6, 0).0)],
            ["version", "first", 6],
            ["push", state_update(810, live(4, 0).0)],
            ["push", my_update(810, 3)],
            ["state", "first", 3],
            ["push", state_update(830, finished([10, 20], 30, None, None))],
            ["push", my_update(810, 4)],
            ["state", "first", 4],
            ["requests", active_method, 1],
            ["push", state_update(820, live(1, 0).0)],
            ["requests", active_method, 2],
            ["listed", 2],
            ["lookup", "second", 820],
            ["state", "second", 7],
            ["push", my_update(840, 5)],
            ["requests", active_method, 3],
            ["push", my_update(820, 9)],
            ["state", "second", 9],
            ["listed", 2],
        ],
    }));
    let request = json!(active_request());
    assert_eq!(
        observed,
        json!([
            [request],
            [[810, 5, 1, 500]],
            [810, 5, 2, 500],
            [810, 6, 2, 500],
            [810, 6, 3, 500],
            [810, 6, 4, 500],
            [request],
            [request, request],
            [[810, 6, 4, 500], [820, 2, 6, 500]],
            [820, 2, 7, 500],
            [request, request, request],
            [820, 2, 9, 500],
            [[810, 6, 4, 500], [820, 2, 9, 500]],
        ])
    );
}

#[test]
fn context_polls_again_after_the_server_timeout_and_keeps_the_newer_version() {
    let state_method = "payments.getStarGiftAuctionState";
    let observed = run(json!({
        "states": [
            [state_request(810, 0), fetched(810, 5, 1, 1)],
            [state_request(810, 5), fetched(810, 4, 3, 2_000_000_000)],
            [state_request(860, 0), "AUCTION_INVALID"],
        ],
        "active": [],
        "steps": [
            ["start", "polled", wire_auction_gift(810, true)],
            ["state", "polled", 1],
            ["state", "polled", 3],
            ["requests", state_method, 2],
            ["start", "failed", wire_auction_gift(860, true)],
            ["requests", state_method, 3],
            ["empty", "failed"],
        ],
    }));
    assert_eq!(
        observed,
        json!([
            [810, 5, 1, 500],
            [810, 5, 3, 500],
            [state_request(810, 0), state_request(810, 5)],
            [
                state_request(810, 0),
                state_request(810, 5),
                state_request(860, 0)
            ],
            true,
        ])
    );
}

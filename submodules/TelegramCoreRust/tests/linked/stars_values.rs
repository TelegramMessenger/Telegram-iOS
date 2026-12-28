use serde_json::{json, Value};

const WIDE: i64 = 9_007_199_254_740_993;

fn run(actions: Vec<Value>) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-stars_values", &[json!({"actions":actions})]).remove(0)
}

fn recode(kind: &str, value: &Value) -> Value {
    json!({"op":"recode","type":kind,"json":value.to_string()})
}

fn with(base: &Value, extra: Value) -> Value {
    let mut merged = base.clone();
    for (key, value) in extra.as_object().unwrap() {
        merged[key] = value.clone();
    }
    merged
}

fn compare(op: &str, base: &Value, others: &[Value]) -> Value {
    json!({"op":op,"base":base,"others":others})
}

fn only_first_equal(count: usize) -> Value {
    json!((0..count).map(|index| index == 0).collect::<Vec<_>>())
}

fn transaction() -> Value {
    json!({
        "flags":0,"id":"t","amount":[5,0],"currency":0,"date":1,"peer":"appStore","title":"T",
        "description":"D","photo":"u","transactionDate":2,"transactionUrl":"url","paidMessage":3,
        "giveawayMessage":4,"media":["a"],"subscriptionPeriod":5,"starGift":6,"floodskipNumber":7,
        "starrefCommissionPermille":8,"starrefPeerId":9,"starrefAmount":[1,2],"paidMessageCount":10,
        "premiumGiftMonths":11,"adsProceedsFromDate":12,"adsProceedsToDate":13
    })
}

fn subscription() -> Value {
    json!({"flags":1,"id":"s","peer":5,"untilDate":2,"period":3,"amount":[4,0],
        "inviteHash":"h","title":"t","photo":"p","invoiceSlug":"i"})
}

#[test]
fn star_option_records_default_missing_flags_and_keep_wide_integers() {
    let top_up = json!({"count":WIDE,"currency":"USD","amount":199});
    let top_up_full =
        json!({"count":5,"storeProductId":"p","currency":"EUR","amount":WIDE,"isExtended":true});
    let gift = json!({"count":50,"currency":"USD","amount":99});
    let gift_full =
        json!({"count":WIDE,"storeProductId":"g","currency":"GBP","amount":1,"isExtended":true});
    let winner = json!({"users":3,"starsPerUser":WIDE});
    let winner_full = json!({"users":1,"starsPerUser":7,"isDefault":true});
    let giveaway = json!({"count":500,"yearlyBoosts":4,"currency":"EUR","amount":10,
        "winners":[winner.clone()]});
    let giveaway_full = json!({"count":WIDE,"yearlyBoosts":2,"storeProductId":"telegram_stars.topup.x",
        "currency":"USD","amount":11,"winners":[winner_full.clone()],"isExtended":true,"isDefault":true});
    let out = run(vec![
        recode("topUp", &top_up),
        recode("topUp", &top_up_full),
        recode("topUp", &json!({"currency":"USD","amount":1})),
        recode("gift", &gift),
        recode("gift", &gift_full),
        recode("gift", &json!({"count":1,"amount":1})),
        recode("winner", &winner),
        recode("winner", &winner_full),
        recode("winner", &json!({"users":1})),
        recode("giveaway", &giveaway),
        recode("giveaway", &giveaway_full),
        recode(
            "giveaway",
            &json!({"count":1,"yearlyBoosts":1,"currency":"USD","amount":1}),
        ),
        json!({"op":"giveaway","count":WIDE,"boosts":3,"product":"telegram_stars.topup.500"}),
        json!({"op":"giveaway","count":1,"boosts":0}),
    ]);
    let constructed = |count: i64, boosts: i32| {
        json!({"count":count,"yearlyBoosts":boosts,"currency":"USD","amount":99,
            "winners":[{"users":2,"starsPerUser":50,"isDefault":true}],"isExtended":true,"isDefault":false})
    };
    assert_eq!(
        out,
        json!([
            with(&top_up, json!({"isExtended":false})),
            top_up_full,
            "error",
            with(&gift, json!({"isExtended":false})),
            gift_full,
            "error",
            with(&winner, json!({"isDefault":false})),
            winner_full,
            "error",
            with(
                &giveaway,
                json!({"winners":[with(&winner, json!({"isDefault":false}))],"isExtended":false,"isDefault":false})
            ),
            giveaway_full,
            "error",
            with(
                &constructed(WIDE, 3),
                json!({"storeProductId":"org.telegram.telegramStars.topup.500"})
            ),
            constructed(1, 0)
        ])
    );
}

#[test]
fn transaction_equality_reads_every_field() {
    let base = transaction();
    let changes = [
        json!({"flags":1}),
        json!({"id":"other"}),
        json!({"amount":[5,1]}),
        json!({"currency":1}),
        json!({"date":9}),
        json!({"peer":"playMarket"}),
        json!({"title":null}),
        json!({"description":"other"}),
        json!({"photo":"other"}),
        json!({"transactionDate":null}),
        json!({"transactionUrl":"other"}),
        json!({"paidMessage":30}),
        json!({"giveawayMessage":null}),
        json!({"media":["b"]}),
        json!({"media":[]}),
        json!({"subscriptionPeriod":50}),
        json!({"starGift":60}),
        json!({"starGift":null}),
        json!({"floodskipNumber":70}),
        json!({"starrefCommissionPermille":80}),
        json!({"starrefPeerId":90}),
        json!({"starrefAmount":[1,3]}),
        json!({"paidMessageCount":100}),
        json!({"premiumGiftMonths":110}),
        json!({"adsProceedsFromDate":120}),
        json!({"adsProceedsToDate":null}),
    ];
    let mut others = vec![json!({})];
    others.extend(changes);
    let sender = with(&base, json!({"peer":"7"}));
    let peers = [
        "playMarket",
        "fragment",
        "premiumBot",
        "ads",
        "apiLimitExtension",
        "unsupported",
    ];
    let mut actions = vec![
        compare("transactions", &base, &others),
        compare("transactions", &sender, &[json!({}), json!({"peer":"8"})]),
    ];
    for peer in peers {
        actions.push(compare(
            "transactions",
            &with(&base, json!({"peer":peer})),
            &[json!({}), json!({"peer":"appStore"})],
        ));
    }
    let mut expected = vec![only_first_equal(others.len()), json!([true, false])];
    expected.extend(peers.iter().map(|_| json!([true, false])));
    assert_eq!(run(actions), json!(expected));
}

#[test]
fn subscription_and_state_equality_keep_their_asymmetries() {
    let base = subscription();
    let mut others = vec![json!({})];
    others.extend([
        json!({"flags":0}),
        json!({"id":"x"}),
        json!({"peer":6}),
        json!({"untilDate":9}),
        json!({"period":9}),
        json!({"amount":[4,1]}),
        json!({"inviteHash":null}),
        json!({"title":"x"}),
        json!({"photo":null}),
        json!({"invoiceSlug":"x"}),
    ]);
    let state = json!({"flags":0,"balance":[1,0],"subscriptions":[base.clone()],
        "canLoadMoreSubscriptions":false,"transactions":[transaction()],
        "canLoadMoreTransactions":false,"isLoading":false});
    let states = [
        json!({}),
        json!({"flags":1}),
        json!({"flags":1,"balance":[9,0],"transactions":[],"isLoading":true}),
        json!({"balance":[2,0]}),
        json!({"transactions":[]}),
        json!({"subscriptions":[]}),
        json!({"canLoadMoreTransactions":true}),
        json!({"isLoading":true}),
        json!({"canLoadMoreSubscriptions":true}),
    ];
    assert_eq!(
        run(vec![
            compare("subscriptions", &base, &others),
            compare("states", &state, &states)
        ]),
        json!([
            only_first_equal(others.len()),
            [true, true, true, false, false, false, false, false, true]
        ])
    );
}

#[test]
fn receipts_saved_cards_and_clear_masks_compare_their_values() {
    let base = json!({"currency":"USD","date":1,"name":"n","shipping":"s","credentials":"c",
        "media":"m","tip":2,"bot":3,"transactionId":"x"});
    let others = [
        json!({}),
        json!({"currency":"EUR"}),
        json!({"date":2}),
        json!({"name":null}),
        json!({"shipping":"other"}),
        json!({"credentials":"other"}),
        json!({"media":"other"}),
        json!({"tip":null}),
        json!({"bot":4}),
        json!({"transactionId":null}),
    ];
    assert_eq!(
        run(vec![
            compare("receipts", &base, &others),
            json!({"op":"credentials","cards":[["a","t"],["a","t"],["b","t"],["a","u"]]}),
            json!({"op":"paymentInfo"}),
        ]),
        json!([
            only_first_equal(others.len()),
            [true, true, false, false],
            [0, 1, 2]
        ])
    );
}

include!("../../tests/linked/z4_engine_misc.rs");

#[test]
fn callback_phases_register_before_reply_delivery() {
    let out = run(
        vec![json!({"op": "callbackPhases"})],
        json!({
            "account.getPassword": [
                account_password(2, &[0; 4], &[0; 4]),
                account_password(3, &hex(PRIME), &hex(SERVER)),
            ],
            "messages.getBotCallbackAnswer": [
                ([words(&[0x36585ea4, 1]), text("ok"), words(&[0])].concat()),
            ],
        }),
        &["account.getPassword", "messages.getBotCallbackAnswer"],
    );
    assert_eq!(
        out["callbackEvents"],
        json!([
            "cbBad password registered",
            "cbBad password released",
            "cbBad password delivered",
            "cbBad error",
            "cbOk password registered",
            "cbOk password released",
            "cbOk password delivered",
            "cbOk answer registered",
            "cbOk answer released",
            "cbOk answer delivered",
            "cbOk next",
        ])
    );
    assert_eq!(out["trace"], json!([["err:generic", "next:toast(\"ok\")"]]));
    assert_eq!(out["rpc"]["account.getPassword"], json!([null, null]));
    assert_eq!(out["rpc"]["messages.getBotCallbackAnswer"], json!([null]));
}

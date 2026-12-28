use crate::common::batch;
use serde_json::{json, Value};

type Bytes = Vec<u8>;

const PERSONAL: u32 = 0x9d2a81e3;
const PASSPORT: u32 = 0x3dac6a00;
const DRIVER: u32 = 0x06e425c4;
const ID_CARD: u32 = 0xa0d0744b;
const INTERNAL: u32 = 0x99a48f23;
const ADDRESS_TYPE: u32 = 0xcbe31e26;
const UTILITY: u32 = 0xfc36954e;
const BANK: u32 = 0x89137c0d;
const RENTAL: u32 = 0x8b883488;
const REGISTRATION: u32 = 0x99e3806a;
const TEMPORARY: u32 = 0xea02ec33;
const PHONE: u32 = 0xb320aadb;
const EMAIL: u32 = 0x8e3ca7ee;
const SECRET_ID: i64 = 1457169811911372200;
const FORM: &str = "account.getAuthorizationForm";
const ALL: &str = "account.getAllSecureValues";

struct Sealed {
    data: &'static str,
    hash: &'static str,
    secret: &'static str,
}

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn blob(value: &[u8]) -> Bytes {
    let mut data = if value.len() < 254 {
        vec![value.len() as u8]
    } else {
        let length = (value.len() as u32).to_le_bytes();
        vec![254, length[0], length[1], length[2]]
    };
    data.extend_from_slice(value);
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn text(value: &str) -> Bytes {
    blob(value.as_bytes())
}

fn unhex(value: &str) -> Bytes {
    (0..value.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&value[i..i + 2], 16).unwrap())
        .collect()
}

fn hex(value: &[u8]) -> String {
    value.iter().map(|x| format!("{x:02x}")).collect()
}

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}

fn sealed(data: &str, hash: &str, secret: &str) -> Bytes {
    [
        words(&[0x8aeabec3]),
        blob(&unhex(data)),
        blob(&unhex(hash)),
        blob(&unhex(secret)),
    ]
    .concat()
}

fn data_of(value: &Sealed) -> Bytes {
    sealed(value.data, value.hash, value.secret)
}

fn file(id: i64, pair: [&str; 2]) -> Bytes {
    [
        words(&[0x7d09c27e]),
        long(id),
        long(id + 100),
        long(1000),
        words(&[2, 500]),
        blob(&unhex(pair[0])),
        blob(&unhex(pair[1])),
    ]
    .concat()
}

fn remote(id: i64, pair: [&str; 2]) -> Value {
    json!(["remote", id, id + 100, 1000, 2, 500, pair[0], pair[1]])
}

fn metadata(pair: [&str; 2]) -> Value {
    json!([pair[0], FILE_SECRET])
}

#[derive(Default)]
struct Stored {
    data: Option<Bytes>,
    front: Option<Bytes>,
    reverse: Option<Bytes>,
    selfie: Option<Bytes>,
    translation: Option<Vec<Bytes>>,
    files: Option<Vec<Bytes>>,
    plain: Option<Bytes>,
}

fn secure_value(kind: u32, stored: Stored, hash: &[u8]) -> Bytes {
    let flags = u32::from(stored.data.is_some())
        | u32::from(stored.front.is_some()) << 1
        | u32::from(stored.reverse.is_some()) << 2
        | u32::from(stored.selfie.is_some()) << 3
        | u32::from(stored.files.is_some()) << 4
        | u32::from(stored.plain.is_some()) << 5
        | u32::from(stored.translation.is_some()) << 6;
    let mut bytes = words(&[0x187fa0ca, flags, kind]);
    for part in [stored.data, stored.front, stored.reverse, stored.selfie]
        .into_iter()
        .flatten()
    {
        bytes.extend(part);
    }
    for part in [stored.translation, stored.files].into_iter().flatten() {
        bytes.extend(vector(&part));
    }
    bytes.extend(stored.plain.unwrap_or_default());
    bytes.extend(blob(hash));
    bytes
}

fn document(kind: u32, data: &Sealed) -> Bytes {
    secure_value(
        kind,
        Stored {
            data: Some(data_of(data)),
            ..Stored::default()
        },
        &[1],
    )
}

fn plain_phone(value: &str) -> Bytes {
    [words(&[0x7d6099dd]), text(value)].concat()
}

fn plain_email(value: &str) -> Bytes {
    [words(&[0x21ec5a5f]), text(value)].concat()
}

fn contact(kind: u32, plain: Bytes) -> Bytes {
    secure_value(
        kind,
        Stored {
            plain: Some(plain),
            ..Stored::default()
        },
        &[2],
    )
}

fn user(id: i64, name: &str) -> Bytes {
    [words(&[0xb1b8cc83, 2, 0]), long(id), text(name)].concat()
}

fn form(
    types: &[Bytes],
    values: &[Bytes],
    errors: &[Bytes],
    users: &[Bytes],
    url: Option<&str>,
) -> Bytes {
    [
        words(&[0xad2e1cd8, u32::from(url.is_some())]),
        vector(types),
        vector(values),
        vector(errors),
        vector(users),
        url.map(text).unwrap_or_default(),
    ]
    .concat()
}

fn required(kind: u32, flags: u32) -> Bytes {
    words(&[0x829d99da, flags, kind])
}

fn observe(actions: Vec<Value>, replies: Value) -> Value {
    super::require_linked_backend();
    let inputs = [json!({
        "secret": CONTEXT_SECRET,
        "id": SECRET_ID,
        "actions": actions,
        "replies": replies,
        "methods": [FORM, ALL],
    })];
    batch("linked-secureid_form", &inputs).pop().unwrap()
}

fn reply(bytes: Bytes) -> Value {
    json!([hex(&bytes)])
}

fn request_form() -> Value {
    json!(["form", 0, 42, "scope", "key"])
}

fn gave(value: Value) -> Value {
    json!([value, "done"])
}

fn failed(value: &str) -> Value {
    json!([["error", value]])
}

fn values_of(values: &[Bytes], errors: &[Bytes]) -> Vec<Value> {
    let output = observe(
        vec![request_form()],
        json!({(FORM):[reply(form(&[], values, errors, &[], None))]}),
    );
    output["trace"][0][0]["values"].as_array().unwrap().clone()
}

fn entry(value: Value, data: Option<&Sealed>, hash: &str) -> Value {
    json!({
        "value": value,
        "errors": [],
        "files": [],
        "translations": [],
        "selfie": null,
        "front": null,
        "back": null,
        "data": data.map(|x| json!([x.hash, VALUE_SECRET])),
        "hash": hash,
    })
}

#[test]
fn form_requests_are_validated_before_and_after_the_server_call() {
    let output = observe(
        vec![
            json!(["form", 1, 42, "scope", "key"]),
            json!(["form", 0, 42, "", "key"]),
            json!(["form", 0, 42, "scope", ""]),
            request_form(),
            request_form(),
        ],
        json!({(FORM):["APP_VERSION_OUTDATED", "BOT_WRONG"]}),
    );
    assert_eq!(
        output["trace"],
        json!([
            failed("serverError(\"BOT_INVALID\")"),
            failed("serverError(\"SCOPE_EMPTY\")"),
            failed("serverError(\"PUBLIC_KEY_REQUIRED\")"),
            failed("versionOutdated"),
            failed("serverError(\"BOT_WRONG\")"),
        ])
    );
    let request: Vec<Bytes> = serde_json::from_value(output["requests"][FORM].clone()).unwrap();
    assert_eq!(
        request,
        vec![[words(&[0xa929597a]), long(42), text("scope"), text("key")].concat(); 2]
    );
}

#[test]
fn requested_fields_keep_their_order_flags_and_alternatives() {
    let types = [
        required(PERSONAL, 1),
        required(PASSPORT, 2),
        required(INTERNAL, 4),
        required(DRIVER, 6),
        required(ID_CARD, 0),
        required(ADDRESS_TYPE, 7),
        required(UTILITY, 4),
        required(BANK, 0),
        required(RENTAL, 4),
        required(PHONE, 0),
        required(EMAIL, 0),
        required(REGISTRATION, 4),
        required(TEMPORARY, 0),
        [
            words(&[0x027477b4]),
            vector(&[
                required(PASSPORT, 0),
                [words(&[0x027477b4]), vector(&[required(EMAIL, 0)])].concat(),
                required(ID_CARD, 2),
            ]),
        ]
        .concat(),
    ];
    let output = observe(
        vec![request_form(), json!(["user", 77])],
        json!({(FORM):[reply(form(&types, &[], &[], &[user(77, "Bot")], Some("https://t.example")))]}),
    );
    let just = |value: Value| json!(["just", value]);
    assert_eq!(
        output["trace"],
        json!([
            gave(json!({
                "peer": 42,
                "terms": "https://t.example",
                "fields": [
                    just(json!(["personalDetails", true])),
                    just(json!(["passport", true, false])),
                    just(json!(["internalPassport", false, true])),
                    just(json!(["driversLicense", true, true])),
                    just(json!(["idCard", false, false])),
                    just(json!(["address"])),
                    just(json!(["utilityBill", true])),
                    just(json!(["bankStatement", false])),
                    just(json!(["rentalAgreement", true])),
                    just(json!(["phone"])),
                    just(json!(["email"])),
                    just(json!(["passportRegistration", true])),
                    just(json!(["temporaryRegistration", false])),
                    ["oneOf", [["passport", false, false], ["idCard", true, false]]],
                ],
                "values": [],
            })),
            "Bot",
        ])
    );
}

#[test]
fn encrypted_personal_data_and_addresses_are_decrypted() {
    let values = values_of(
        &[
            document(PERSONAL, &PERSON),
            document(PERSONAL, &MINIMAL),
            document(ADDRESS_TYPE, &ADDRESS),
            document(ADDRESS_TYPE, &SHORT_ADDRESS),
            contact(PHONE, plain_phone("+1")),
            contact(EMAIL, plain_email("a@b.c")),
        ],
        &[],
    );
    assert_eq!(
        values,
        vec![
            entry(
                json!([
                    "personalDetails",
                    ["Ann", "Lee", "B"],
                    ["A", "L", "m"],
                    [5, 11, 1990],
                    "AE",
                    "GB",
                    "female"
                ]),
                Some(&PERSON),
                "01"
            ),
            entry(
                json!([
                    "personalDetails",
                    ["Bo", "Ng", ""],
                    ["B", "N", ""],
                    [1, 2, 2000],
                    "US",
                    "CA",
                    "male"
                ]),
                Some(&MINIMAL),
                "01"
            ),
            entry(
                json!(["address", "1 Main", "Flat 2", "C", "S", "AE", "00000"]),
                Some(&ADDRESS),
                "01"
            ),
            entry(
                json!(["address", "1 Main", "", "C", "S", "AE", "00000"]),
                Some(&SHORT_ADDRESS),
                "01"
            ),
            entry(json!(["phone", "+1"]), None, "02"),
            entry(json!(["email", "a@b.c"]), None, "02"),
        ]
    );
}

fn papers(data: Option<&Sealed>) -> Stored {
    Stored {
        data: data.map(data_of),
        front: Some(file(1, FILE_0)),
        reverse: Some(file(2, FILE_1)),
        selfie: Some(file(3, FILE_2)),
        translation: Some(vec![file(4, FILE_3)]),
        files: Some(vec![words(&[0x64199744]), file(5, FILE_4), file(6, FILE_5)]),
        plain: None,
    }
}

fn filed(value: Value, data: Option<&Sealed>) -> Value {
    let mut result = entry(value, data, "03");
    result["files"] = json!([metadata(FILE_4), metadata(FILE_5)]);
    result["translations"] = json!([metadata(FILE_3)]);
    result["selfie"] = metadata(FILE_2);
    result["front"] = metadata(FILE_0);
    result["back"] = metadata(FILE_1);
    result
}

#[test]
fn documents_carry_their_files_and_file_secrets() {
    let kinds = [PASSPORT, INTERNAL, DRIVER, ID_CARD];
    let mut stored: Vec<Bytes> = kinds
        .iter()
        .map(|kind| secure_value(*kind, papers(Some(&DOCUMENT)), &[3]))
        .collect();
    stored.push(document(PASSPORT, &UNDATED));
    for kind in [UTILITY, BANK, RENTAL, REGISTRATION, TEMPORARY] {
        stored.push(secure_value(kind, papers(None), &[3]));
    }
    let files = json!([remote(5, FILE_4), remote(6, FILE_5)]);
    let translations = json!([remote(4, FILE_3)]);
    let expiry = json!([1, 2, 2030]);
    let front = remote(1, FILE_0);
    let back = remote(2, FILE_1);
    let selfie = remote(3, FILE_2);
    let two_sided =
        |name: &str| json!([name, "X1", expiry, files, translations, selfie, front, null]);
    let three_sided =
        |name: &str| json!([name, "X1", expiry, files, translations, selfie, front, back]);
    let pages = |name: &str| filed(json!([name, files, translations]), None);
    assert_eq!(
        values_of(&stored, &[]),
        vec![
            filed(two_sided("passport"), Some(&DOCUMENT)),
            filed(two_sided("internalPassport"), Some(&DOCUMENT)),
            filed(three_sided("driversLicense"), Some(&DOCUMENT)),
            filed(three_sided("idCard"), Some(&DOCUMENT)),
            entry(
                json!(["passport", "X2", null, [], [], null, null, null]),
                Some(&UNDATED),
                "01"
            ),
            pages("utilityBill"),
            pages("bankStatement"),
            pages("rentalAgreement"),
            pages("passportRegistration"),
            pages("temporaryRegistration"),
        ]
    );
}

#[test]
fn values_that_cannot_be_decrypted_or_read_are_dropped() {
    let broken = |data: Bytes| {
        secure_value(
            PERSONAL,
            Stored {
                data: Some(data),
                ..Stored::default()
            },
            &[9],
        )
    };
    let mut stored = vec![
        broken(sealed(PERSON.data, PERSON.hash, &PERSON.secret[..30])),
        broken(sealed(PERSON.data, PERSON.hash, MINIMAL.secret)),
        broken(sealed(MINIMAL.data, PERSON.hash, PERSON.secret)),
        broken(sealed(&PERSON.data[..30], PERSON.hash, PERSON.secret)),
        broken(data_of(&OVERPADDED)),
    ];
    for data in [
        &NOT_JSON,
        &EMPTY_OBJECT,
        &NO_FIRST_NAME,
        &NO_LAST_NAME,
        &NO_BIRTH_DATE,
        &NO_GENDER,
        &NO_COUNTRY_CODE,
        &NO_RESIDENCE_COUNTRY_CODE,
        &BAD_DATE,
        &BAD_GENDER,
    ] {
        stored.push(document(PERSONAL, data));
    }
    for data in [
        &NOT_JSON,
        &ADDRESS_NO_STREET_LINE1,
        &ADDRESS_NO_CITY,
        &ADDRESS_NO_STATE,
        &ADDRESS_NO_COUNTRY_CODE,
        &ADDRESS_NO_POST_CODE,
    ] {
        stored.push(document(ADDRESS_TYPE, data));
    }
    for kind in [PASSPORT, INTERNAL, DRIVER, ID_CARD] {
        stored.push(document(kind, &NOT_JSON));
        stored.push(document(kind, &EMPTY_OBJECT));
    }
    let bad = [FILE_6[0], FILE_6[0]];
    for position in 0..5 {
        let mut papers = Stored {
            data: Some(data_of(&DOCUMENT)),
            ..Stored::default()
        };
        match position {
            0 => papers.files = Some(vec![file(1, bad)]),
            1 => papers.translation = Some(vec![file(1, bad)]),
            2 => papers.selfie = Some(file(1, bad)),
            3 => papers.front = Some(file(1, bad)),
            _ => papers.reverse = Some(file(1, bad)),
        }
        stored.push(secure_value(PASSPORT, papers, &[9]));
    }
    stored.push(secure_value(PHONE, Stored::default(), &[9]));
    stored.push(secure_value(EMAIL, Stored::default(), &[9]));
    stored.push(contact(PHONE, plain_email("a@b.c")));
    stored.push(contact(EMAIL, plain_phone("+1")));
    stored.push(contact(PHONE, plain_phone("+2")));
    assert_eq!(
        values_of(&stored, &[]),
        vec![entry(json!(["phone", "+2"]), None, "02")]
    );
}

fn value_error(kind: u32, message: &str) -> Bytes {
    [words(&[0x869d758f, kind]), blob(&[0]), text(message)].concat()
}

fn field_error(kind: u32, hash: &str, field: &str, message: &str) -> Bytes {
    [
        words(&[0xe8a40bd9, kind]),
        blob(&unhex(hash)),
        text(field),
        text(message),
    ]
    .concat()
}

fn hash_error(constructor: u32, hash: &str, message: &str) -> Bytes {
    [
        words(&[constructor, PASSPORT]),
        blob(&unhex(hash)),
        text(message),
    ]
    .concat()
}

fn hashes_error(constructor: u32, hashes: &[&str], message: &str) -> Bytes {
    let items: Vec<Bytes> = hashes.iter().map(|x| blob(&unhex(x))).collect();
    [
        words(&[constructor, PASSPORT]),
        vector(&items),
        text(message),
    ]
    .concat()
}

#[test]
fn server_errors_are_attached_to_matching_data_and_files() {
    let data = DOCUMENT.hash;
    let other = FILE_7[0];
    let mut errors = Vec::new();
    for (kind, field) in [
        (PERSONAL, "first_name"),
        (PASSPORT, "document_no"),
        (INTERNAL, "expiry_date"),
        (DRIVER, "document_no"),
        (ID_CARD, "expiry_date"),
        (ADDRESS_TYPE, "post_code"),
    ] {
        errors.push(field_error(kind, data, field, field));
        errors.push(field_error(kind, data, "unknown", "ignored"));
    }
    errors.push(field_error(EMAIL, data, "email", "ignored"));
    errors.push(field_error(PASSPORT, other, "expiry_date", "ignored"));
    for (constructor, hash, message) in [
        (0x7a700873, FILE_4[0], "file"),
        (0xa1144770, FILE_3[0], "translation"),
        (0xe537ced6, FILE_2[0], "selfie"),
        (0x00be3dfa, FILE_0[0], "front"),
        (0x868a2aa5, FILE_1[0], "back"),
    ] {
        errors.push(hash_error(constructor, hash, message));
        errors.push(hash_error(constructor, other, "ignored"));
    }
    errors.push(hashes_error(0x666220e9, &[FILE_4[0], FILE_5[0]], "files"));
    errors.push(hashes_error(0x666220e9, &[FILE_4[0], other], "ignored"));
    errors.push(hashes_error(0x34636dd8, &[FILE_3[0]], "translations"));
    errors.push(hashes_error(0x34636dd8, &[other], "ignored"));
    errors.push(value_error(EMAIL, "for email"));
    let values = values_of(
        &[
            secure_value(PASSPORT, papers(Some(&DOCUMENT)), &[3]),
            contact(PHONE, plain_phone("+1")),
        ],
        &errors,
    );
    let mut joined = [FILE_4[0], FILE_5[0]];
    joined.sort();
    assert_eq!(
        values[0]["errors"],
        json!([
            ["address post_code", "post_code"],
            [format!("backSide {}", FILE_1[0]), "back"],
            ["driversLicense document_no", "document_no"],
            [format!("file {}", FILE_4[0]), "file"],
            [format!("files {}", joined.join(" ")), "files"],
            [format!("frontSide {}", FILE_0[0]), "front"],
            ["idCard expiry_date", "expiry_date"],
            ["internalPassport expiry_date", "expiry_date"],
            ["passport document_no", "document_no"],
            ["personalDetails first_name", "first_name"],
            [format!("selfie {}", FILE_2[0]), "selfie"],
            [format!("translationFile {}", FILE_3[0]), "translation"],
            [format!("translationFiles {}", FILE_3[0]), "translations"],
            ["value email", "for email"],
        ])
    );
    assert_eq!(values[1]["errors"], json!([["value email", "for email"]]));
}

#[test]
fn value_errors_name_every_value_type() {
    let kinds = [
        (PERSONAL, "personalDetails"),
        (PASSPORT, "passport"),
        (INTERNAL, "internalPassport"),
        (DRIVER, "driversLicense"),
        (ID_CARD, "idCard"),
        (ADDRESS_TYPE, "address"),
        (UTILITY, "utilityBill"),
        (BANK, "bankStatement"),
        (RENTAL, "rentalAgreement"),
        (REGISTRATION, "passportRegistration"),
        (TEMPORARY, "temporaryRegistration"),
        (PHONE, "phone"),
        (EMAIL, "email"),
    ];
    let errors: Vec<Bytes> = kinds
        .iter()
        .map(|(kind, name)| value_error(*kind, name))
        .collect();
    let values = values_of(&[contact(PHONE, plain_phone("+1"))], &errors);
    let mut expected: Vec<(String, &str)> = kinds
        .iter()
        .map(|(_, name)| (format!("value {name}"), *name))
        .collect();
    expected.sort();
    assert_eq!(values[0]["errors"], json!(expected));
}

#[test]
fn all_stored_values_are_listed_and_listing_errors_are_classified() {
    let stored = vector(&[
        document(PASSPORT, &DOCUMENT),
        document(PASSPORT, &NOT_JSON),
        contact(EMAIL, plain_email("e@x")),
    ]);
    let output = observe(
        vec![json!(["all"]), json!(["all"]), json!(["all"])],
        json!({(ALL):[reply(stored), "APP_VERSION_OUTDATED", "OTHER"]}),
    );
    assert_eq!(
        output["trace"],
        json!([
            gave(json!([
                entry(
                    json!(["passport", "X1", [1, 2, 2030], [], [], null, null, null]),
                    Some(&DOCUMENT),
                    "01"
                ),
                entry(json!(["email", "e@x"]), None, "02"),
            ])),
            failed("versionOutdated"),
            failed("generic"),
        ])
    );
    let request: Vec<Bytes> = serde_json::from_value(output["requests"][ALL].clone()).unwrap();
    assert_eq!(request, vec![words(&[0xb288bc7d]); 3]);
}

#[test]
fn forms_compare_by_contents_and_errors_can_be_removed() {
    let types = [required(PASSPORT, 0)];
    let values = [secure_value(PASSPORT, papers(Some(&DOCUMENT)), &[3])];
    let errors = [value_error(PASSPORT, "bad")];
    let base = form(&types, &values, &errors, &[], None);
    let other_types = form(&[required(EMAIL, 0)], &values, &errors, &[], None);
    let other_values = form(&types, &[], &errors, &[], None);
    let output = observe(
        vec![
            request_form(),
            request_form(),
            request_form(),
            request_form(),
            json!(["form", 0, 43, "scope", "key"]),
            json!(["equal", 0, 1]),
            json!(["equal", 0, 2]),
            json!(["equal", 0, 3]),
            json!(["equal", 0, 4]),
            json!(["removeErrors", 0, 0]),
        ],
        json!({(FORM):[
            reply(base.clone()),
            reply(base.clone()),
            reply(other_types),
            reply(other_values),
            reply(base),
        ]}),
    );
    assert_eq!(output["trace"][5], json!([true, true]));
    assert_eq!(output["trace"][6], json!([false, true]));
    assert_eq!(output["trace"][7], json!([false, false]));
    assert_eq!(output["trace"][8], json!([false, true]));
    let removed = &output["trace"][9];
    assert_eq!(removed[0]["errors"], json!([]));
    assert_eq!(removed[0]["hash"], json!("03"));
    assert_eq!(removed[1], json!(false));
    assert_eq!(removed[2], json!(true));
}

const PERSON: Sealed = Sealed {
    data: "104801bd0d653a425c5a98a70a1f9403e4c473e778146aac7887a34787e70346cb1c20d4e16096ab475c0740cdebe82e736384e66a8be4fe3ce82b53c6d24a080326bada078ee0d80c623d03ce94a149928d9cb9eafa6088fc51758c65e91ecf4846af4c3018e55fc541d061b4c6f83758fb5ebf1fe111578774da8ee3eb7612819eeb8aed039d1b9f2579576b39f97b81553d06aa517e0c8302473d24d0f7a1d4718a109270e2c0bfbcc42c9f06e155b01cbc2d9b330ff4e1fad848c4bed8ca811f3d910581be0505d4d81a1426204648b0e402e750f0c016c83b7c97645ef4",
    hash: "59180771cd028fead81be29d700373cc8579d86da79d73b6a71531b7947e5fe7",
    secret: "88d9830eccab3aabe05aec73258c8b0bc4d19c717aecdc143e42f0a345f72769",
};
const MINIMAL: Sealed = Sealed {
    data: "1fd964f9b4abc96de9bf953d110614edc49847aa04d548de360b9c292120a2f70d83ac9d1256d343f543f449c0a31d2feaf24f608b41ab6308e554144b6fa660e2f7663342e5cc995569cd3fa7ef7a5d58f7cbf5ebbdb8afe5462acbc461a8352340c34ae9415547795a43dac0c96c91d2618b13df8cf266e9a55aa59eb21804b23ff7f1b9c20aed0067cde9e06f0ec6132635d5de2e898d10a482fd1c13c979754d4f06eb5b8aded19e5f795b2af225",
    hash: "f93c49220f1c04b904409edef9dcc2170e3ef8c8df17ba4a88c9efaa742c63b0",
    secret: "eba61a031cc85f48a0859d77adf679f5999e5757a658331f59624651b90ea1c2",
};
const DOCUMENT: Sealed = Sealed {
    data: "e5411aef180551473c0cf25f516aa80e889650c90dedbbc82a734169486493b73c0512f5180fdba115536c09b0e24001",
    hash: "f8958697b58138558f8f0acdfef66f7a8a3b273b749f1531e445403601e3e350",
    secret: "28f620921148590d5a7158ba210e9270a667656213793a5fc629a238208d6227",
};
const UNDATED: Sealed = Sealed {
    data: "e794e05c900e5fa83ae7088a2be0d86178c94525555682ccf678769baa2393e2b7c1f7bdf56e82b53bcbae0a3b1b90de",
    hash: "ceeaec303c34eb09ffe735617e3277f87e2218a392bcae5dbc9b02818f64d9b7",
    secret: "35fc44ed9afbb79aa4829ee6c0287ccbc6916617f9ea08b7e6169735c77a3e46",
};
const ADDRESS: Sealed = Sealed {
    data: "da46ab4ba4403cb4e2d4b4af4ff7aeca6d61c13a2fa0f7f6b24e58873176c780bc2bf1debdee44a346de13896c0c07e86564550b9756997ee08818269fd933a1b41dfad807e655bc1f702c5c57295dd53660b06780d204b9a669a9a8b65a1eca1b797616400fc041bbf1d80311d47578cc36624fb2a2110324b5613681dd58a7",
    hash: "882e95beb622b4c0098c200a7cbce55ee880301d45d681a59d59ebfae1bcb6b4",
    secret: "450915592c692d65c9e8e86da3e56806ed6845293582a500590c924d008cc6b8",
};
const SHORT_ADDRESS: Sealed = Sealed {
    data: "7b99689bcd99a7a4dcd6cd1e4c7cbc437b2eb3a9604416435dfd6b97162343b16fe8b6612c443354f923c5bfe215f7cc263b1832699b2c9d727d4e128cfdece8d9a8d08db00dbf7785b499cbcbf9816bb2e19a56704daa3fa9728c3d831d4c6b",
    hash: "679ddef5af589180c427b2cbd431ed0d0beef164f5e5d2ba6526a06e0853c0b9",
    secret: "e02433c37ef1f3fc1ac374bd18e30fbf3b22d1f8a88e2afee7c86183241fa1f5",
};
const NOT_JSON: Sealed = Sealed {
    data: "bf31e68ae6ed075586c6c2f11ee12d7e",
    hash: "deee091ddcfaf2a40dfd1ac4537c6dbd74e097d8e7535c6dc2e4b7414a6c0970",
    secret: "4b33747c1d940f40af5b37f6d522568c25ec5f1c537ad2d17e88379fd8b4b2e6",
};
const EMPTY_OBJECT: Sealed = Sealed {
    data: "0a8197c526321fd1f3f0f96b6bd0ee95",
    hash: "e85d85a06f619c09c792ca24c2f2eca7a75771ecfc91f5c35c85e4289b7be838",
    secret: "87bfe4776be01dd7679677128dccb9e685eae250d2e5722349a88e3d526f04b5",
};
const NO_FIRST_NAME: Sealed = Sealed {
    data: "263f0e9bfbb5f4aaf5333a4a0032be084392ae45c729a703720bd73a93ee230f648da2856abb252c0152fe9bb937f8292d008dd177477462d3110542726fcca29e343e61178a410ece3607ec82d9b37f96091b218d8c0700f28e619261d67f5554eabb6e93e72602a7ecc33e68486f3048f26d11216b0eb6811beb7e0eb0427ead654556024785a99d531587c6fb596696ffcaaaeff2f7c8e7837384387a5cc164f08e1ac05d53bbfe5ee48c617eb8be427ed197a931ff0100fe30631867c6ba5ac969bb8b3bb71155c36a135e220829",
    hash: "72172de22101c8dcb2df71b0b1c11489676e55e2a5cde01898ce369ed33330aa",
    secret: "f055e85a5ad659c7243892f1432a60df8650dfa9c867c7fd9dd3067551c7b92d",
};
const NO_LAST_NAME: Sealed = Sealed {
    data: "a36cd08a5a24b4f5d9c68e7d33fe29b81f91b7473eae5cf413376400562408d6ef24fa0f3e857475358bad3a4c9bd6b2f0124fa9b14e9be63c150945e24b3b668e3090928f7e3e98b783eb3cfa01b056f5175cee52cd68185f9374ad6334711208726266508dcc4f9980b972dc25949fb0ad47d3556e9b707fdaa702592e68c8ab4d7b634ec3fcf9f691f68434b07adef7738c402dc547339ba4d0913425e04a11f15cc9619b912546f67861027dff919b954b599c752f179d974878ae670766d224fa4e686f67a755d79c20c313a5ec",
    hash: "d22c9a0d68b1584b775b7f109476e336321a2ae5ea9af08bac25393e6047be32",
    secret: "138ffdee59037986a7ad6a7e3bce0328bea3b12a72c1ca3a5fc125337e8e8627",
};
const NO_BIRTH_DATE: Sealed = Sealed {
    data: "bff9b1269285be2bb9526e8497168039bf40b2ed76ac75092d3c6d499c72efdd6c39600ff781574a4bd27c6a7f059367777b2d6d783708bc43934594bda84da51538a939aecccd04cf15ecfff8d752ffb8b6537794ade3beea361ee903beaee3896fcb273ff524d31514732abe0b2b59e4678b2f1f4ef8e10214ad16dae6bb20971a68c81dbb238d9dd85c17c8bccb21d95a35d2aaee34b7a238d1912ef17be3e4e61aea51bab80c0c96053d6d70cf995cb5453524153f9921cafc4a70d244c29b1b3d581852bdd311683f68544e28f1",
    hash: "26db6e482ba4a171973bde0be31ae5e298a75a50b5dc23992d45ec30d5380a87",
    secret: "b53e10bcbb312f821428e945bca8c1c062207df71526982ab0dca6589aeca76b",
};
const NO_GENDER: Sealed = Sealed {
    data: "01eea0611c8c1aae1ec56a487c467415037057ac7c63eb30fdfe15e1fc11db05579f37d908c766050d775972b2b5e4b7b0a0e26e2befc083704e093859d3b817b4f0287c8ab908f99ab41e672f7f7a577121bf1b9016025349d1368f29c893e3db9aa589ad3b038325dc4dff36ea6547b9b6116d63d433134973984d92156202d0461ff1844edefeb3f2ec60059ed0cbb611720d9310cdcb800cfb1b79fad9702fb7bae0136c231a9da39521993a9f915b40e4c604d0d2393f264a74e607b405889da744279d8615b5f32d394d784083",
    hash: "60e8f93f1466fda41b24507ed40e552087193ec85853705199ec8678c735bdb8",
    secret: "2fdd0fa3f940fd695e3056033b178a0450f098f351c0d12d615fe17c04b7004f",
};
const NO_COUNTRY_CODE: Sealed = Sealed {
    data: "af8ab9685303e697d47770dba99d5409a27155ce3438aeb67d4117e3bf67387a823087d236c398a59b41d3e310f888e3ac8ddbb69176d3c4a9e4359ffdeaf26258168589cf1bbb4aaf5a5d1247ad3259a2ce78b46be3cab2bc0baf4e809e57bb0d994d627b700ce562557f8d26693c91303b0205d5341f64932f9d04b1267766f88e2a6ed5824216cd7d3164ff74a30a85c3a9f50cfc4dbe2c01f525234a4728e85c6dc455ca9a5a14df51af516ea2d938b33919771206754974b62410a5409e373d6b35d671491f7241da23700894bf",
    hash: "2eac5bdc589f5eaf69cb82ce6dc634efe534b4d058c96ec54d7b22925db26b86",
    secret: "5a99793f8e53c6ef7cd55512fb180493d602f6bc49ee7cca377f472440b24abd",
};
const NO_RESIDENCE_COUNTRY_CODE: Sealed = Sealed {
    data: "5d0214e44e7df64856d3d026374117f6ca52c85628c0b97685c67764ea875713c6e0842bdc919b913560c4a52d915e99bcfa6550eccb9b15035aedb107598419f41b97d2bffe5939976c2a30a9b620a50e514897baf9ebb1c65dc378b93d67a349c2b9b67cadf20c9cc70260381736d6ca95c6a07be5eacaba00b460438918641fad51340bf7b07e065735785ae89bf3ae46bf6fc4f5c868968d875f8a71cf49a61e0a6a47b72b91272930553f4bcdd2ebc4562767a248601313f754bd1a77746ec34c0a544f025be71b5d0bb8b0e96b",
    hash: "7b9f518cffbab72b3738d416f428f9450277251d9f9db44b0bd2f025c9d9fd2e",
    secret: "387612ec1da808df14accdc1d3c3b191c60a66e112bb36b2a6d304d7d2b2027c",
};
const BAD_DATE: Sealed = Sealed {
    data: "68573e8cea6447c2cd26a2f4d56c34b265fba79fe77b78a92a54df1fecfaf1d0d873240ceb082bd9c19982c8619880e81688def38910091c0ba9430d6f55bc40aaa798c27f00bc931fb757c21be9818417d09244e81068e0373e35d6b5d852a19c0dc214d951ce19d022405d855534d1c3ada41d7d1776c6385c7c4ed4fdcb324530cc15dd731e38fa464e60c1c64aa579fd6471faab087d1c5838e08d47d4199cb92ecb96f4d4fea6d3ecf3b2d921c68d89a916b9a96764f7f344cd243e493aeb03a1beeabb4db76814c6277656c2083ef5a1462df435a2135f3b0a67dd38bd",
    hash: "908a69b70a10c72234ec7546736ff41aac116fb7ae1db0f326d6faf916f520ba",
    secret: "3792feeeb2420de289cd24f228af9c4c43e8f54095b98c607378b54958ad697d",
};
const BAD_GENDER: Sealed = Sealed {
    data: "836cb9b27ffaf2b2910af0e9163a5ce37efa53aa2d7551f0b1b9e70cd073c1b49242b06634a9d9c07ce045d90e787387e2511cdd1440917d177769bd6512f586263b0f1454efbb3e0e5761d88ff922bcba4871a94f5e34ab10fc2b904b304a0b071cd8dd9773f95efd2e8709938074af244c97e5c36de7e151841c9ffb54ff174cf212b8810b14d8bc1482cf9406c648568bf5dc176f9c6059c99f5d647370895d0a79f1fe8be0d310c20b88332404fbf6305231aac7da360cfdfb78370e9be53537399bac24b9b0edb77109ca240603d4a1aac936dccedbb584233e3de022b2",
    hash: "a1d138d45e16f2299884202e2f837ed943b0da093b697dfc96bd7b47be541398",
    secret: "3606cd5b4149e8011aa2763f5ab1acd7076d1d4f62212ead75f8973cb383a574",
};
const ADDRESS_NO_STREET_LINE1: Sealed = Sealed {
    data: "19971ef0345e5eb23eac332c1a37077d521e20993cbd184376443be47e2c45673ab6f354235b95b09da7c1d6114ecb5dd6a3acbcfe9a8f602a3d47b3bb1eb47670e5c2e9c49716ca07d154a7f2509e2bdb4d87fb0480a448f94889311ccca313",
    hash: "2edfc10a1b83508cb9d221cb9628371a8ef314c8cacb7bf3efb0be6ea0afd068",
    secret: "08f07078fef80d8f85042ca3253771d0d299130f60e0d9af5e171042987f783a",
};
const ADDRESS_NO_CITY: Sealed = Sealed {
    data: "36451881600cf0136c2789a5bda4b304ba34f253254aaca76058ffa7470d4367e47f4245da74b971ff201e57e4d79f150921ed4faf9eda93645425872c59c8a162bdfdecc8184d6ca41c2da8d3ae39a252b3c0be8b6887e0069f90fafb958946060142379dd4dce8981eb467b6b6dabe",
    hash: "12b02a5cd01ec73912b3d25f96f27efb2c7d4f51525b6057f67b2940bb9885c4",
    secret: "eb510a055d2c2797123d1b5f49f3613bc79331180ac14dcf543d3b4a9dea8c52",
};
const ADDRESS_NO_STATE: Sealed = Sealed {
    data: "5d76db831eca800cb9d7b770eece8f95d850b2270b9037221d57de1dba04e1def1387fccc3aa8aec952c4b7884c6a138b9ea016e976b06113e7b33b51f46dfe5ba9f45b022423b1b4220a57caea6a54a743edef7c026794f5ccfb0ad901fe0ddc73d58c3056edb9be61139a072154c03",
    hash: "dbe7ed787c4f466939848b1580259045bd0df7f2e1da757a73a37294562a5229",
    secret: "642880d0c038b343bb601116b86e7ddfbf51cfd9ff7393a49b20b948b16ca094",
};
const ADDRESS_NO_COUNTRY_CODE: Sealed = Sealed {
    data: "74534ac030355affdcfca5a76d4a87d04174ca8a286c04a1cccf178508694f075f1d32f28572f665b23c85798d48b78498a6a7f56705115cfb25522bc3fa70ee2a09962b2b042329e6de4e2ab2f4c187d78acd29dd6c477963f4aebaba5a1754",
    hash: "dbac62a51d49cdf3782464d7309f17d21d1324f25c97b6f01464d0bb8319d13d",
    secret: "09797756ad288a5f92c1238ccdcaedf23e846921f6bb7c7f3f2a3b4a395d693d",
};
const ADDRESS_NO_POST_CODE: Sealed = Sealed {
    data: "dd7e2f4019e3fbfcabd2774eee51343dce72ad832ed1cec3095e659c7d2a8c2104f59877c460cff0682ad04c63fd7f5375c0fdd93fded2d477f23c3a33b4088c705bf0d1caa8547e82d5b7aa79bae09c034b4f629c14274cb4b5fe7bd0c2eb18",
    hash: "56a1f9bf3b91d4c57a51e1a47f16d186cab4ad41fdcdb213e882e0870c01c706",
    secret: "8c482fbed005897ea2465a2a263206a2412fb1fa39d3f743e24b843a05bc19d1",
};
const OVERPADDED: Sealed = Sealed {
    data: "ccd25eac9d8b4f035bb5d5df892a3523",
    hash: "9bf60ada1ebda63b700a56170f3c9485e2bd9287f73fb4ef4b0be8584a2abcab",
    secret: "716a6d584292d7ad03cf5c609b04f3cad9fdfad2944e2e9f67b993ed159f48e7",
};
const FILE_0: [&str; 2] = [
    "a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0",
    "cbe29e338281fb97f616e723f8636e653b39c1aa57c82ccfdb67e16b4c49ef51",
];
const FILE_1: [&str; 2] = [
    "a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1",
    "8bfed7d242a28ac10e015ae024f65957ec07bc9effc1f3e7837c1cb5320d2774",
];
const FILE_2: [&str; 2] = [
    "a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2",
    "81449a8700d58a4c781d7e1b111361e7b1f70e87756f17dc4b56993387fd7dbd",
];
const FILE_3: [&str; 2] = [
    "a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3",
    "05a93a9d387c2d6928403ce3f6ebdbd399e231a7670ee6c4a2c604418db9d153",
];
const FILE_4: [&str; 2] = [
    "a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4",
    "bd61588e51d07fc841806fc8aedb8e7c6130f2e4c9fa566633012cc0f3f7cab1",
];
const FILE_5: [&str; 2] = [
    "a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5",
    "843693302a136e0af958aefe90bfb243c737e1fce1d0c50550bfcb7314f569b3",
];
const FILE_6: [&str; 2] = [
    "a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6",
    "b574beee387674a052109dff623b2f48f09b06751f612bd486a84241ac1e6c43",
];
const FILE_7: [&str; 2] = [
    "a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7",
    "d87f8e448b8a26efd41e8795740ea63f38149ec9f30d2d7bb6ff26d79bdcf1bc",
];
const VALUE_SECRET: &str = "0303030303030303030303030303030303030303030303030303030303030392";
const FILE_SECRET: &str = "0505050505050505050505050505050505050505050505050505050505050554";
const CONTEXT_SECRET: &str = "0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1ffd";

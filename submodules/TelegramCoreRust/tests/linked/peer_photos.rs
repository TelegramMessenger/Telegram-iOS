use serde_json::{json, Value};

type Bytes = Vec<u8>;
const V: u32 = 0x1cb5c415;
const UPLOAD: &str = "photos.uploadProfilePhoto";
const CONTACT: &str = "photos.uploadContactProfilePhoto";
const PART: &str = "upload.saveFilePart";
const UPDATE: &str = "photos.updateProfilePhoto";
const FULL: &str = "users.getFullUser";
const BOTS: &str = "account.getConnectedBots";
const DELETE: &str = "photos.deletePhotos";
const USERS: &str = "users.getUsers";
const GROUP: &str = "messages.editChatPhoto";
const CHAT: &str = "messages.getFullChat";
const CHANNEL: &str = "channels.editPhoto";

fn run(inputs: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let results = crate::common::batch("linked-peer_photos", &inputs);
    assert_eq!(results.len(), inputs.len());
    results
}
fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    for (actual, want) in run(inputs).into_iter().zip(expected) {
        assert_eq!(actual, want);
    }
}
fn case(replies: Value, actions: Value, trace: Value, rpc: Value) -> (Value, Value) {
    (
        json!({"replies":replies,"actions":actions}),
        json!({"trace":trace,"rpc":rpc}),
    )
}
fn w(words: &[u32]) -> Bytes {
    words.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(id: i64) -> Bytes {
    id.to_le_bytes().to_vec()
}
fn bytes(value: &[u8]) -> Bytes {
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value);
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn text(s: &str) -> Bytes {
    bytes(s.as_bytes())
}
fn vector(rows: Vec<Bytes>) -> Bytes {
    [w(&[V, rows.len() as u32]), rows.concat()].concat()
}
fn photo(id: i64, rich: bool, stripped: bool) -> Bytes {
    let size = |spec: &str, width, length| {
        [w(&[0x75c78e60]), text(spec), w(&[width, width, length])].concat()
    };
    let mut sizes = vec![size("a", 96, 14)];
    if rich {
        sizes.push(size("b", 160, 39));
        sizes.push([w(&[0xfa3efb95]), text("c"), w(&[640, 640, V, 2, 80, 180])].concat());
    } else {
        sizes.push(size("c", 640, 55));
    }
    if stripped {
        sizes.push([w(&[0xe0b0bc2e]), text("i"), bytes(&[1, 2, 3])].concat());
    }
    let mut result = [
        w(&[0xfb197a65, if rich { 2 } else { 0 }]),
        long(id),
        long(id + 2000),
        bytes(&[5, 6]),
        w(&[7200]),
        vector(sizes),
    ]
    .concat();
    if rich {
        let video = [
            w(&[0xde33b094, 1]),
            text("v"),
            w(&[320, 320, 23]),
            1.25_f64.to_le_bytes().to_vec(),
        ]
        .concat();
        result.extend(vector(vec![video, w(&[0xf85c413c, 98, 0, V, 0])]));
    }
    result.extend(w(&[2]));
    result
}
fn empty(id: i64) -> Bytes {
    [w(&[0x2331b22d]), long(id)].concat()
}
fn reply(photo: Bytes, users: Vec<Bytes>) -> Bytes {
    [w(&[0x20212ca8]), photo, vector(users)].concat()
}
fn user(id: i64, photo: i64) -> Bytes {
    [
        w(&[0xb1b8cc83, if id == 1000 { 1059 } else { 35 }, 0]),
        long(id),
        long(id + 1000),
        text("Updated"),
        w(&[0x82d1f706, 0]),
        long(photo),
        w(&[2]),
    ]
    .concat()
}
fn full(id: i64, flags: u32, photos: Vec<Bytes>) -> Bytes {
    [
        w(&[0x3b6d152e, 0x12c774ad, flags, 0]),
        long(id),
        w(&[0x2441c84b, 0]),
        photos.concat(),
        w(&[0x99622c0c, 0, 0, V, 0, V, 0]),
    ]
    .concat()
}
fn no_bots() -> Bytes {
    w(&[0x17d7f87b, V, 0, V, 0])
}
fn input_user(id: u32) -> Bytes {
    w(&[0xf21158c6, id, 0, id + 1000, 0])
}
fn input_photo(id: i64, reference: &[u8]) -> Bytes {
    [
        w(&[0x3bb3b94a]),
        long(id),
        long(id + 2000),
        bytes(reference),
    ]
    .concat()
}
fn small(id: i64) -> Value {
    json!({"dc":2,"id":id,"small":true,"width":80})
}
fn seed(peer: i64, sizes: Value) -> Value {
    json!({"op":"seed","rows":[{"peer":peer,"kind":"user","sizes":sizes}]})
}
fn cache(peer: i64) -> Value {
    json!({"op":"cache","kind":"user","namespace":0,"peer":peer})
}
fn read(peer: i64, field: &str) -> Value {
    json!({"op":"read","peer":peer,"field":field})
}
fn peer(id: i64) -> Value {
    json!({"op":"peer","peer":id})
}
fn sizes(id: i64, width: i32, progressive: bool) -> Value {
    let steps = if progressive {
        json!([80, 180])
    } else {
        json!([])
    };
    json!([[id, width, [], false, null], [id, 640, steps, false, null]])
}
fn complete(rows: Value) -> Value {
    json!([true, [rows], []])
}
fn clear(fallback: bool) -> Value {
    json!({"op":"account","fallback":fallback,"mapped":[]})
}
fn account_rpc() -> Bytes {
    w(&[0xb60f5918, 0xf7c1b13f])
}

#[test]
fn emoji_markup_copies_image_bytes_and_updates_primary_and_fallback_independently() {
    let first = photo(101, true, false);
    let second = photo(102, false, false);
    let data = json!([32, 17, 56, 23]);
    let upload = |fallback: bool| {
        json!({"op":"account","resource":{"id":11},"fallback":fallback,
        "markup":{"id":99,"colors":[0x112233,-3]},"mapped":[]})
    };
    let wire = |flags| {
        w(&[
            0x0388a3b5, flags, 0xf85c413c, 99, 0, V, 2, 0x112233, 0xfffffffd,
        ])
    };
    let primary = sizes(101, 96, true);
    let image = json!([101, ["a", "b", "c"], [1.25]]);
    let replies = json!({(UPLOAD):[reply(first.clone(),vec![]),reply(second.clone(),vec![])],
        (FULL):[full(1000,4,vec![first.clone()]),full(1000,0x400004,vec![first,second])],
        (BOTS):[no_bots(),no_bots()],(PART):[]});
    check([case(
        replies,
        json!([seed(1000,json!([])),cache(1000),{"op":"store","resource":{"id":11},"bytes":data},
        upload(false),peer(1000),read(1000,"primary"),read(1000,"fallback"),{"op":"files","peer":1000},
        upload(true),peer(1000),read(1000,"primary"),read(1000,"fallback")]),
        json!([
            complete(primary.clone()),
            primary,
            image,
            null,
            [data, data],
            complete(sizes(102, 96, false)),
            primary,
            image,
            [102, ["a", "c"], []]
        ]),
        json!({(UPLOAD):[wire(16),wire(24)],(FULL):[account_rpc(),account_rpc()],(BOTS):[w(&[0x4ea4c80f]),w(&[0x4ea4c80f])],(PART):[]}),
    )]);
}

#[test]
fn contact_sticker_custom_suggest_combined_and_clear_keep_distinct_photos() {
    let custom = photo(201, false, false);
    let refresh = full(41, 1 << 21, vec![custom.clone()]);
    let removed = reply(empty(203), vec![user(41, 204)]);
    let replies = json!({(CONTACT):[reply(custom,vec![]),reply(photo(202,false,false),vec![]),
        reply(photo(203,false,false),vec![]),removed,"CONTACT_PHOTO_REJECTED"],(FULL):[refresh,refresh,refresh],(PART):[]});
    let set = |mode: &str| {
        json!({"op":"contact","peer":41,"mode":mode,"resource":{"id":12},"mapped":[],
        "markup":{"id":71,"colors":[0x445566],"pack":51,"hash":61}})
    };
    let clear = json!({"op":"contact","peer":41,"mode":"custom","mapped":[]});
    let personal = read(41, "personal");
    let cached = json!([201, ["a", "c"], []]);
    let custom = sizes(201, 96, false);
    let combined = sizes(203, 96, false);
    let markup = w(&[0x0da082fe, 0x9de7a269, 51, 0, 61, 0, 71, 0, V, 1, 0x445566]);
    let wire = |flags| [w(&[0xe14c4a71, flags]), input_user(41), markup.clone()].concat();
    let remove = [w(&[0xe14c4a71, 16]), input_user(41)].concat();
    let get = [w(&[0xb60f5918]), input_user(41)].concat();
    check([case(
        replies,
        json!([
            seed(41, json!([])),
            cache(41),
            set("custom"),
            peer(41),
            personal,
            set("suggest"),
            peer(41),
            personal,
            set("both"),
            peer(41),
            personal,
            clear,
            peer(41),
            personal,
            clear,
            peer(41)
        ]),
        json!([
            complete(custom.clone()),
            custom,
            cached,
            complete(sizes(202, 96, false)),
            custom,
            cached,
            complete(combined.clone()),
            combined,
            cached,
            complete(json!([])),
            sizes(204, 80, false),
            null,
            [false, [], []],
            sizes(204, 80, false)
        ]),
        json!({(CONTACT):[wire(48),wire(40),wire(56),remove,remove],(FULL):[get,get,get],(PART):[]}),
    )]);
}

#[test]
fn clearing_primary_fallback_and_editable_bot_uses_separate_cache_paths() {
    let setup = json!({"op":"seed","rows":[{"kind":"user","peer":1000,"sizes":[small(311)]},
        {"kind":"bot","peer":42,"title":"Bot","hash":1042,"sizes":[small(312)]}]});
    let initial = |id: i64| json!({"op":"cache","peer":id,"namespace":0,"kind":"user","fallback":313,"personal":314});
    let bot = json!({"op":"mutate","peer":42,"mapped":[]});
    let bot_wire = [w(&[0x09e82039, 2]), input_user(42), w(&[0x1cd7bf0d])].concat();
    let done = complete(json!([]));
    check([case(
        json!({(UPDATE):[reply(empty(313),vec![]),reply(photo(315,true,false),vec![]),
        reply(empty(312),vec![]),reply(photo(316,false,false),vec![])],(FULL):[]}),
        json!([
            setup,
            initial(1000),
            initial(42),
            clear(true),
            peer(1000),
            read(1000, "fallback"),
            read(1000, "personal"),
            clear(false),
            peer(1000),
            read(1000, "personal"),
            bot,
            peer(42),
            bot,
            peer(42)
        ]),
        json!([
            done,
            [[311, 80, [], false, null]],
            null,
            [314, [], []],
            done,
            sizes(315, 96, true),
            [315, ["a", "b", "c"], [1.25]],
            done,
            [],
            done,
            sizes(316, 80, false)
        ]),
        json!({(UPDATE):[w(&[0x09e82039,1,0x1cd7bf0d]),w(&[0x09e82039,0,0x1cd7bf0d]),bot_wire,bot_wire],(FULL):[]}),
    )]);
}

#[test]
fn only_confirmed_primary_deletion_refreshes_the_account_and_errors_leave_it_unchanged() {
    let own = peer(1000);
    let cached = read(1000, "fallback");
    let initial =
        |id: i64| json!({"op":"cache","kind":"user","peer":1000,"namespace":0,"fallback":id});
    let omitted = json!({"op":"remove","fallback":false,"reference":{"id":403,"hash":2403}});
    let primary =
        json!({"op":"remove","fallback":false,"reference":{"id":401,"hash":2401,"bytes":[9,2]}});
    let fallback =
        json!({"op":"remove","fallback":true,"reference":{"id":402,"hash":2402,"bytes":[8,3]}});
    let refresh = json!({"op":"payloads","method":USERS});
    let first = [w(&[0x87cf7f2f]), vector(vec![input_photo(401, &[9, 2])])].concat();
    let second = [w(&[0x87cf7f2f]), vector(vec![input_photo(402, &[8, 3])])].concat();
    let get = w(&[0x0d91a548, V, 1, 0xf7c1b13f]);
    let cleared = reply(empty(404), vec![]);
    let original = json!([[401, 80, [], false, null]]);
    check([case(
        json!({(DELETE):[vector(vec![]),"DELETE_PHOTO_REJECTED",vector(vec![long(402)]),vector(vec![long(401)])],
        (UPDATE):[cleared,cleared],(USERS):[vector(vec![user(1000,404)]),"ACCOUNT_REFRESH_REJECTED"]}),
        json!([seed(1000,json!([small(401)])),initial(402),omitted,primary,own,primary,own,refresh,fallback,cached,refresh,
        primary,own,initial(405),{"op":"remove","fallback":true},cached,{"op":"remove","fallback":false},own]),
        json!([
            true,
            true,
            original,
            true,
            original,
            [],
            true,
            null,
            [],
            true,
            sizes(404, 80, false),
            true,
            null,
            true,
            sizes(404, 80, false)
        ]),
        json!({(DELETE):[first,first,second,first],(UPDATE):[w(&[0x09e82039,1,0x1cd7bf0d]),w(&[0x09e82039,0,0x1cd7bf0d])],(USERS):[get,get]}),
    )]);
}

fn cloud(id: i64, spec: &str, width: i32) -> Value {
    json!({"dc":2,"id":id,"hash":id+2000,"spec":spec,"width":width})
}

#[test]
fn selecting_existing_photo_copies_downloaded_sizes_and_keeps_saved_destination() {
    let a = cloud(601, "a", 96);
    let b = cloud(601, "b", 160);
    let c = cloud(601, "c", 640);
    let mut video = cloud(601, "v", 320);
    video["start"] = json!(1.25);
    let select = json!({"op":"existing","reference":{"id":601,"hash":2601,"bytes":[3,7]},
        "sizes":[a,c,b],"videos":[video]});
    let read_files = json!({"op":"cloud","resources":[cloud(602,"a",96),cloud(602,"b",160),cloud(602,"c",640),cloud(602,"v",320)]});
    let wire = [w(&[0x09e82039, 0]), input_photo(601, &[3, 7])].concat();
    let gallery = json!([602, ["a", "b", "c"], [1.25]]);
    let visible = json!([
        [602, 80, [], true, [1, 2, 3]],
        [602, 640, [], true, [1, 2, 3]]
    ]);
    let uploaded = reply(photo(602, true, true), vec![user(62, 603)]);
    check([case(
        json!({(UPDATE):[uploaded,"SELECT_PHOTO_REJECTED"]}),
        json!([
        seed(1000,json!([small(601)])),cache(1000),
        {"op":"store","resource":a,"bytes":[1,2,3]},{"op":"store","resource":c,"bytes":[4,5,6]},
        {"op":"store","resource":video,"bytes":[7,8]},{"op":"store","resource":cloud(602,"c",640),"bytes":[238]},
        select,read_files,peer(1000),{"op":"files","peer":1000},read(1000,"primary"),peer(62),select,peer(1000)]),
        json!([
            [true, [gallery]],
            [[1, 2, 3], null, [238], [7, 8]],
            visible,
            [[1, 2, 3], [4, 5, 6]],
            gallery,
            sizes(603, 80, false),
            [true, []],
            visible
        ]),
        json!({(UPDATE):[wire,wire]}),
    )]);
}

fn updates(chats: Vec<Bytes>) -> Bytes {
    [w(&[0x74ae4240, V, 0, V, 0]), vector(chats), w(&[7200, 0])].concat()
}
fn group(id: i64, photo: Option<i64>) -> Bytes {
    let avatar = match photo {
        Some(id) => [w(&[0x1c6e1c11, 0]), long(id), w(&[2])].concat(),
        None => w(&[0x37c1011c]),
    };
    [
        w(&[0x41cbf256, 0]),
        long(id),
        text("Group Updated"),
        avatar,
        w(&[2, 7200, 2]),
    ]
    .concat()
}

#[test]
fn group_mapper_stores_generated_sizes_and_only_matching_updates_clear_chat_photos() {
    let group_id = (1_i64 << 32) | 71;
    let channel_id = (2_i64 << 32) | 72;
    let setup = json!({"op":"seed","rows":[
        {"kind":"group","peer":group_id,"title":"Group","count":2,"date":1,"version":1,"sizes":[]},
        {"kind":"channel","peer":channel_id,"hash":1072,"title":"Channel","date":1,"version":1,"sizes":[small(703)]}]});
    let group_full = [
        w(&[0xe5d7d19c, 0x2633421b, 4, 71, 0]),
        text("Group About"),
        w(&[0x8763d3e1, 0, 71, 0]),
        photo(701, false, false),
        w(&[0x99622c0c, 0, V, 0, V, 0]),
    ]
    .concat();
    let channel = [
        w(&[0x7ad15240, 0x2100, 0, 72, 0, 1072, 0]),
        text("Channel Updated"),
        w(&[0x37c1011c, 7200]),
    ]
    .concat();
    let set = json!({"op":"mutate","peer":group_id,"resource":{"id":71},"markup":{"id":33,"colors":[]},"mapped":[[11],[21,22]]});
    let remove = |id: i64| json!({"op":"mutate","peer":id,"mapped":[]});
    let request = w(&[
        0x35ddd674, 71, 0, 0xbdcdaec0, 9, 0xf52ff27f, 0, 0, 0, 0, 0, 0xf85c413c, 33, 0, V, 0,
    ]);
    let blank = w(&[0x35ddd674, 71, 0, 0x1ca48f57]);
    let rows = sizes(701, 80, false);
    let image = json!([701, ["a", "c"], []]);
    let cached = read(group_id, "group");
    let failed = json!([false, [], []]);
    let done = complete(json!([]));
    check([case(
        json!({(GROUP):[updates(vec![group(71,Some(701))]),updates(vec![group(97,None)]),updates(vec![group(71,None)]),updates(vec![])],
        (CHAT):[group_full],(CHANNEL):[updates(vec![channel])]}),
        json!([setup,{"op":"cache","kind":"group","peer":group_id},
            {"op":"cache","kind":"channel","peer":channel_id,"namespace":0,"photo":703},
            set,{"op":"files","peer":group_id},cached,remove(group_id),cached,remove(group_id),cached,peer(group_id),
            set,remove(channel_id),read(channel_id,"channel"),peer(channel_id)]),
        json!([
            [true, [rows], [[71, rows]]],
            [[11], [21, 22]],
            image,
            failed,
            image,
            done,
            null,
            [],
            failed,
            done,
            null,
            []
        ]),
        json!({(GROUP):[request,blank,blank,request],(CHAT):[w(&[0xaeb00b34,71,0])],
            (CHANNEL):[w(&[0xf12e57c9,0xf35aec28,72,0,1072,0,0x1ca48f57])]}),
    )]);
}

fn part(parts: &[Bytes], data: &[u8]) -> (Bytes, Bytes) {
    let body = bytes(data);
    let payload = parts
        .iter()
        .find(|part| part.ends_with(&body))
        .expect("missing upload part");
    let id = payload[4..12].to_vec();
    let request = [w(&[0xb304a621]), id.clone(), w(&[0]), body].concat();
    let file = [w(&[0xf52ff27f]), id, w(&[1]), text("file.jpg"), text("")].concat();
    (request, file)
}

#[test]
fn real_image_and_video_uploads_bind_profile_to_both_file_ids_and_store_both_assets() {
    let image = vec![3_u8, 9, 5, 8];
    let video = vec![31_u8, 91, 51, 81, 21, 11];
    let still = json!({"id":51,"size":image.len()});
    let clip = json!({"id":52,"size":video.len()});
    let uploaded = photo(501, true, false);
    let yes = w(&[0x997275b5]);
    let input = json!({"replies":{(PART):[yes,yes],(UPLOAD):[reply(uploaded.clone(),vec![])],
        (FULL):[full(1000,4,vec![uploaded])],(BOTS):[no_bots()]},
        "actions":[seed(1000,json!([])),cache(1000),{"op":"store","resource":still,"bytes":image},
            {"op":"store","resource":clip,"bytes":video},{"op":"account","resource":still,"video":clip,"start":1.25,"fallback":false,"mapped":[]},
            peer(1000),read(1000,"primary"),{"op":"files","peer":1000},{"op":"cloud","resources":[cloud(501,"v",320)]}]});
    let actual = run(vec![input]).pop().unwrap();
    let parts: Vec<Bytes> = serde_json::from_value(actual["rpc"][PART].clone()).unwrap();
    let (image_part, image_file) = part(&parts, &image);
    let (video_part, video_file) = part(&parts, &video);
    assert_ne!(image_file, video_file);
    let request = [
        w(&[0x0388a3b5, 7]),
        image_file,
        video_file,
        1.25_f64.to_le_bytes().to_vec(),
    ]
    .concat();
    let rows = sizes(501, 96, true);
    let expected_parts = if parts[0] == image_part {
        vec![image_part, video_part]
    } else {
        vec![video_part, image_part]
    };
    assert_eq!(
        actual,
        json!({"trace":[complete(rows.clone()),rows,[501,["a","b","c"],[1.25]],[image,image],[video]],
        "rpc":{(PART):expected_parts,(UPLOAD):[request],(FULL):[account_rpc()],(BOTS):[w(&[0x4ea4c80f])]}})
    );
}

#[test]
fn editable_bot_prefers_a_returned_user_over_the_photo_and_preserves_it_on_failure() {
    let setup = json!({"op":"seed","rows":[{"kind":"bot","peer":42,"title":"Bot","hash":1042,"sizes":[small(312)]}]});
    let clear = json!({"op":"mutate","peer":42,"mapped":[]});
    let wire = [w(&[0x09e82039, 2]), input_user(42), w(&[0x1cd7bf0d])].concat();
    check([empty(312),photo(317,false,false)].map(|photo|{
        case(json!({(UPDATE):["PHOTO_INVALID",reply(photo,vec![user(42,318)])],(CONTACT):[],(FULL):[]}),
            json!([setup,cache(42),clear,peer(42),clear,peer(42)]),
            json!([[false,[],[]],[[312,80,[],false,null]],complete(json!([])),sizes(318,80,false)]),
            json!({(UPDATE):[wire,wire],(CONTACT):[],(FULL):[]}))
    }));
}

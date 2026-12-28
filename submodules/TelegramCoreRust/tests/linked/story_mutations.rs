use crate::common::batch;
use serde_json::{json, Value};
use std::collections::HashSet;

const PREVIEW: &str = "bots.deletePreviewMedia";
const EDIT: &str = "stories.editStory";
const HIDE: &str = "stories.togglePeerStoriesHidden";
const SEND: &str = "stories.sendStory";
const REACTION: &str = "stories.sendReaction";
const REFRESH: &str = "stories.getStoriesByID";
const YES: u32 = 0x997275b5;
const NO: u32 = 0xbc799737;
const EXPIRES: u32 = 2_100_000_000;
const BOT: i64 = 11;
const LARGE: i64 = 9_007_199_254_740_993;

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn bytes(value: &[u8]) -> Vec<u8> {
    let length = value.len();
    let mut result = if length < 254 {
        vec![length as u8]
    } else {
        let length = u32::try_from(length).unwrap().to_le_bytes();
        vec![254, length[0], length[1], length[2]]
    };
    result.extend(value);
    result.resize(result.len().next_multiple_of(4), 0);
    result
}

fn text(value: &str) -> Vec<u8> {
    bytes(value.as_bytes())
}

fn vector(rows: &[Vec<u8>]) -> Vec<u8> {
    let mut result = words(&[0x1cb5c415, rows.len() as u32]);
    result.extend(rows.iter().flatten().copied());
    result
}

fn user(id: i64) -> Vec<u8> {
    [words(&[0xf21158c6]), long(id), long(id + 1000)].concat()
}

fn input_peer(id: i64) -> Vec<u8> {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}

fn channel(id: i64) -> i64 {
    (2 << 32) | id
}

fn channel_input(id: i64, hash: i64) -> Vec<u8> {
    [words(&[0x27bcbbfc]), long(id), long(hash)].concat()
}

fn updates() -> Vec<u8> {
    [
        words(&[0x74ae4240]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0]),
    ]
    .concat()
}

fn photo_input(id: i64, hash: i64, reference: &[u8]) -> Vec<u8> {
    [
        words(&[0xe3af4434, 0, 0x3bb3b94a]),
        long(id),
        long(hash),
        bytes(reference),
    ]
    .concat()
}

fn document_input(id: i64, hash: i64, reference: &[u8]) -> Vec<u8> {
    [
        words(&[0xa8763ab5, 0, 0x1abfb575]),
        long(id),
        long(hash),
        bytes(reference),
    ]
    .concat()
}

fn preview_request(language: &str, media: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x2d0135b3]),
        user(BOT),
        text(language),
        vector(media),
    ]
    .concat()
}

fn coordinates(radius: Option<f64>) -> Value {
    json!({"x":5.0,"y":8.0,"width":15.0,"height":20.0,"rotation":30.0,"radius":radius})
}

fn coordinate_packet(radius: Option<f64>) -> Vec<u8> {
    let mut data = words(&[0xcfc9e002, u32::from(radius.is_some())]);
    let values = [5.0_f64, 8.0, 15.0, 20.0, 30.0];
    for value in values.into_iter().chain(radius) {
        data.extend(value.to_le_bytes());
    }
    data
}

fn file(id: i64, reference: Option<&[u8]>) -> Value {
    json!({"kind":"file","id":id,"hash":-id,"dc":2,"size":30,"reference":reference,"name":"fixture.mp4","mime":"video/mp4"})
}

fn photo(id: i64, reference: &[u8]) -> Value {
    json!({"kind":"photo","id":id,"representations":[
        {"dc":2,"id":id+1,"hash":-(id+1),"spec":"s","size":10,"reference":[1],"dimensions":[20,20]},
        {"dc":2,"id":id,"hash":-id,"spec":"m","size":30,"reference":reference,"dimensions":[40,40]}
    ]})
}

fn users(ids: &[i64]) -> Value {
    json!({"op":"users","ids":ids})
}

fn seed_channel(id: i64, group: bool) -> Value {
    json!({"op":"channel","peer":channel(id),"hash":-42,"title":"Fixture Channel","created":100,"version":1,"group":group,"hidden":false})
}

fn builtin(value: &str) -> Value {
    json!({"kind":"builtin","value":value})
}

fn seed_story(peer: i64, id: u32, reaction: Value, views: Value) -> Value {
    json!({"op":"seedStory","peer":peer,"id":id,"timestamp":7100,"expiration":EXPIRES,
        "text":"Original","flags":["public"],"folders":[],"reaction":reaction,"views":views})
}

fn copies(peer: i64, id: u32) -> Value {
    json!({"op":"copies","peer":peer,"id":id})
}

fn stored_story(id: u32, reaction: Value, views: Value) -> Value {
    json!([id, 7100, EXPIRES, "Original", true, [], reaction, views])
}

#[test]
fn default_preview_deletion_persists_on_rpc_error_and_uses_the_last_photo_representation_twice() {
    super::require_linked_backend();
    let references = [vec![9, 0, 255], (0..=253).collect::<Vec<u8>>()];
    let inputs = references.each_ref().map(|reference| json!({
        "media":{"photo":photo(51,reference),"video":file(61,None),"retained":file(62,Some(&[4])),"unsupported":{"kind":"unsupported"}},
        "replies":{(PREVIEW):["BOT_PREVIEW_INVALID"]},
        "actions":[users(&[BOT]),{"op":"seedPreview","peer":BOT,"items":[
            {"key":"photo","timestamp":7100},{"key":"video","timestamp":7101},
            {"key":"retained","timestamp":7102},{"key":"unsupported","timestamp":7103},
        ],"languages":["ar","ja"]},
        {"op":"deletePreview","peer":BOT,"items":["photo","video","unsupported"]},{"op":"preview","peer":BOT},
        {"op":"deletePreview","peer":99,"items":["retained"]},{"op":"preview","peer":BOT}],
    }));
    let remaining = json!({"items":[[62,7102]],"languages":["ar","ja"]});
    let expected = references.map(|reference| {
        let image = photo_input(51, -51, &reference);
        let packet = preview_request("", &[image.clone(), image, document_input(61, -61, &[])]);
        json!({"trace":[true,true,remaining,true,remaining],"requests":{(PREVIEW):[packet]}})
    });
    assert_eq!(batch("linked-story_mutations", &inputs), expected.to_vec());
}

#[test]
fn localized_preview_deletion_keeps_default_items_and_language_removal_removes_all_matching_codes()
{
    super::require_linked_backend();
    let preview = json!({"op":"preview","peer":BOT});
    let inputs = [json!({
        "media":{"photo":photo(51,&[9,0,255]),"video":file(61,Some(&[8,7]))},
        "replies":{(PREVIEW):[words(&[YES]),"BOT_PREVIEW_INVALID",words(&[NO])]},
        "actions":[users(&[BOT]),{"op":"seedPreview","peer":BOT,"items":[
            {"key":"photo","timestamp":7100},{"key":"video","timestamp":7101}],"languages":["fr","zh","fr"]},
        {"op":"deletePreview","peer":BOT,"language":"fr","items":["video"]},preview,
        {"op":"deletePreviewLanguage","peer":BOT,"language":"fr","items":["photo","video"]},preview,
        {"op":"deletePreviewLanguage","peer":BOT,"language":"absent","items":[]},preview,
        {"op":"deletePreviewLanguage","peer":99,"language":"zh","items":[]},preview],
    })];
    let before = json!({"items":[[51,7100],[61,7101]],"languages":["fr","zh","fr"]});
    let after = json!({"items":[[51,7100],[61,7101]],"languages":["zh"]});
    let image = photo_input(51, -51, &[9, 0, 255]);
    let document = document_input(61, -61, &[8, 7]);
    assert_eq!(
        batch("linked-story_mutations", &inputs),
        vec![json!({
            "trace":[true,true,before,true,after,true,after,true,after],
            "requests":{(PREVIEW):[preview_request("fr",std::slice::from_ref(&document)),
                preview_request("fr",&[image.clone(),image,document]),preview_request("absent",&[])]},
        })]
    );
}

fn upload_ids(result: &Value, count: usize) -> Vec<i64> {
    let ids = (0..count)
        .map(|index| {
            result["trace"][index]
                .as_i64()
                .expect("upload returned a stable ID")
        })
        .collect::<Vec<_>>();
    assert!(ids
        .iter()
        .all(|id| (2_000_000..i64::from(i32::MAX)).contains(id)));
    assert_eq!(ids.iter().copied().collect::<HashSet<_>>().len(), count);
    ids
}

#[test]
fn cancelling_a_pending_story_compacts_only_its_upload_group_and_preserves_payloads() {
    super::require_linked_backend();
    let target = channel(21);
    let url = "https://example.test/";
    let queue = |name: &str, random, group: Option<[i32; 3]>| {
        json!({
            "op":"upload","name":name,"text":name,"random":random,"target":{"kind":"peer","peer":target},
            "media":{"kind":"existing","key":"video"},"areas":[{"kind":"link","coordinates":coordinates(None),"url":url}],
            "entities":[{"kind":"bold","range":[0,5]}],"pin":true,"privacy":{"base":2,"peers":[8,9]},"protected":true,
            "period":3600,"forward":{"peer":7,"id":55,"modified":true},"folders":[5,2],"music":"music","upload":group,
        })
    };
    let inputs = [json!({
        "media":{"video":file(71,Some(&[1])),"music":file(72,None)},"replies":{(SEND):[]},"actions":[
            queue("First",101,Some([17,0,3])),queue("Middle",102,Some([17,1,3])),queue("Other",103,Some([19,5,6])),
            queue("Third",104,Some([17,2,3])),queue("Single",105,None),{"op":"pending"},
            {"op":"cancel","name":"Middle"},{"op":"pending"},{"op":"cancel","name":"Single"},{"op":"cancel","id":1},{"op":"pending"},
        ],
    })];
    let actual = batch("linked-story_mutations", &inputs);
    let ids = upload_ids(&actual[0], 5);
    let row = |index: usize, name: &str, random, group: Option<[i32; 3]>| {
        json!({
            "id":ids[index],"random":random,"target":["peer",target],"media":["file",5,["cloud",71,-71,[1]],"video/mp4",0,[]],
            "text":name,"areas":[{"type":3,"coordinates":{"x":5,"y":8,"width":15,"height":20,"rotation":30},"value":url}],
            "entities":[[0,5,"Bold"]],"stickers":[],"pin":true,"privacy":[2,[8,9]],"protected":true,
            "period":3600,"forward":[7,55,true],"folders":[5,2],"music":72,"upload":group,
        })
    };
    let before = [
        row(0, "First", 101, Some([17, 0, 3])),
        row(1, "Middle", 102, Some([17, 1, 3])),
        row(2, "Other", 103, Some([19, 5, 6])),
        row(3, "Third", 104, Some([17, 2, 3])),
        row(4, "Single", 105, None),
    ];
    let after = [
        row(0, "First", 101, Some([17, 0, 2])),
        row(2, "Other", 103, Some([19, 5, 6])),
        row(3, "Third", 104, Some([17, 1, 2])),
        row(4, "Single", 105, None),
    ];
    assert_eq!(
        actual,
        vec![
            json!({"trace":[ids[0],ids[1],ids[2],ids[3],ids[4],before,after,&after[..3]],
        "requests":{(SEND):[]}})
        ]
    );
}

#[test]
fn pending_story_prepares_local_image_and_video_models_with_stickers_and_cover_time() {
    super::require_linked_backend();
    let queue = |name: &str, media| {
        json!({"op":"upload","name":name,"target":{"kind":"self"},"media":media,
            "areas":[],"text":"","entities":[],"pin":false,"privacy":{"base":0,"peers":[]},"protected":false,
            "period":86400,"random":if name=="photo" { 101 } else { 102 },"folders":[],
        })
    };
    let inputs = [
        json!({"media":{"sticker":file(71,None)},"replies":{(SEND):[]},"actions":[
            queue("photo",json!({"kind":"image","dimensions":[64,96],"bytes":[9,0,255],"stickers":["sticker"]})),
            queue("video",json!({"kind":"video","dimensions":[720,1280],"duration":4.5,"resource":91,"stickers":["sticker"],"cover":1.25})),
            {"op":"pending"},
        ]}),
    ];
    let actual = batch("linked-story_mutations", &inputs);
    let ids = upload_ids(&actual[0], 2);
    let row = |index: usize, media| {
        json!({"id":ids[index],"random":101+index,"target":["self"],"media":media,
        "text":"","areas":[],"entities":[],"stickers":[71],"pin":false,"privacy":[0,[]],"protected":false,"period":86400,
        "forward":null,"folders":[],"music":null,"upload":null})
    };
    assert_eq!(
        actual,
        vec![json!({"trace":[ids[0],ids[1],[
        row(0,json!(["image",7,[[64,96,true]]])),
        row(1,json!(["file",8,["local",91],"video/mp4",0,[[4.5,720,1280,true,null,1.25,null,false]]])),
    ]],"requests":{(SEND):[]}})]
    );
}

#[test]
fn editing_preserves_ordered_areas_and_privacy_peers_and_rejects_unresolvable_fields_before_rpc() {
    super::require_linked_backend();
    let caption = "Caption 📌";
    let url = "https://example.test/link";
    let group = channel(21);
    let broadcast = channel(22);
    let inputs = [json!({
        "media":{"unsupported":{"kind":"unsupported"}},
        "replies":{(EDIT):[updates(),"STORY_NOT_MODIFIED","CHAT_WRITE_FORBIDDEN"]},
        "actions":[users(&[11,12]),seed_channel(21,true),seed_channel(22,false),seed_story(11,71,Value::Null,Value::Null),copies(11,71),
        {"op":"edit","peer":11,"id":71,"areas":[
            {"kind":"link","coordinates":coordinates(Some(4.0)),"url":url},
            {"kind":"channelMessage","coordinates":coordinates(None),"peer":broadcast,"namespace":0,"id":73}],
            "text":caption,"entities":[{"kind":"bold","range":[0,7]}],"privacy":{"base":1,"peers":[group,12,group,12]}},
        {"op":"edit","peer":11,"id":72,"areas":[],"privacy":{"base":3,"peers":[group,12]}},
        {"op":"edit","peer":11,"id":73,"areas":[{"kind":"channelMessage","coordinates":coordinates(None),"peer":channel(99),"namespace":0,"id":78}]},
        {"op":"edit","peer":11,"id":74,"privacy":{"base":0,"peers":[broadcast]}},
        {"op":"edit","peer":11,"id":75,"media":{"kind":"existing","key":"unsupported"}},
        {"op":"edit","peer":11,"id":76,"text":"Denied"},
        copies(11,71)],
    })];
    let link = [
        words(&[0x37381085]),
        coordinate_packet(Some(4.0)),
        text(url),
    ]
    .concat();
    let post = [
        words(&[0x2271f2bf]),
        coordinate_packet(None),
        words(&[0xf35aec28]),
        long(22),
        long(-42),
        words(&[73]),
    ]
    .concat();
    let exclude_users = [words(&[0x90110467]), vector(&[user(12)])].concat();
    let exclude_chats = [words(&[0xe94f0f86]), vector(&[long(21)])].concat();
    let include_users = [words(&[0x131cc67f]), vector(&[user(12)])].concat();
    let include_chats = [words(&[0x840649cf]), vector(&[long(21)])].concat();
    let first = [
        words(&[0x2c63a72b, 14]),
        input_peer(11),
        words(&[71]),
        vector(&[link, post]),
        text(caption),
        vector(&[words(&[0xbd610bc9, 0, 7])]),
        vector(&[exclude_users, exclude_chats, words(&[0x0d09e07b])]),
    ]
    .concat();
    let second = [
        words(&[0x2c63a72b, 12]),
        input_peer(11),
        words(&[72]),
        vector(&[]),
        vector(&[include_users, include_chats]),
    ]
    .concat();
    let denied = [
        words(&[0x2c63a72b, 2]),
        input_peer(11),
        words(&[76]),
        text("Denied"),
        vector(&[]),
    ]
    .concat();
    let row = stored_story(71, Value::Null, Value::Null);
    assert_eq!(
        batch("linked-story_mutations", &inputs),
        vec![json!({
            "trace":[true,true,true,[row,row],["completed",71],["completed",72],["completed",null],["completed",null],
                ["completed",null],["completed",null],[row,row]],
            "requests":{(EDIT):[first,second,denied]},
        })]
    );
}

#[test]
fn channel_visibility_is_saved_even_when_transport_rejects_the_update() {
    super::require_linked_backend();
    let target = channel(21);
    let inputs = [false, true].map(|group| {
        json!({"replies":{(HIDE):["CHANNEL_PRIVATE",words(&[YES])]},"actions":[
            seed_channel(21,group),{"op":"hidden","peer":target},
            {"op":"hide","peer":target,"hidden":true},{"op":"hidden","peer":target},
            {"op":"hide","peer":target,"hidden":false},{"op":"hidden","peer":target},
            {"op":"hide","peer":channel(99),"hidden":true},{"op":"hidden","peer":channel(99)},
        ]})
    });
    let payloads = [YES, NO].map(|value| {
        [
            words(&[0xbd0415c4]),
            channel_input(21, -42),
            words(&[value]),
        ]
        .concat()
    });
    assert_eq!(
        batch("linked-story_mutations", &inputs),
        vec![
            json!({
                "trace":[true,false,true,true,true,false,true,null],
                "requests":{(HIDE):payloads},
            });
            2
        ]
    );
}

#[test]
fn notification_markers_distinguish_story_and_message_collections_with_the_same_key() {
    super::require_linked_backend();
    let check = json!({"op":"markers","rows":[
        {"kind":"story","peer":LARGE,"id":61},{"kind":"message","peer":LARGE,"id":61,"namespace":0},
        {"kind":"story","peer":LARGE,"id":62},{"kind":"message","peer":11,"id":61,"namespace":0},
        {"kind":"message","peer":LARGE,"id":61,"namespace":1},
    ]});
    let inputs = [json!({"replies":{},"actions":[check,
        {"op":"setMarker","kind":"story","peer":LARGE,"id":61},check,
        {"op":"markerCache","peer":LARGE,"id":61,"collection":28},{"op":"markerCache","peer":LARGE,"id":61,"collection":32},
        {"op":"setMarker","kind":"message","peer":LARGE,"id":61,"namespace":0},
        {"op":"setMarker","kind":"story","peer":LARGE,"id":61},check,
        {"op":"markerCache","peer":LARGE,"id":61,"collection":28},{"op":"markerCache","peer":LARGE,"id":61,"collection":32},
    ]})];
    assert_eq!(
        batch("linked-story_mutations", &inputs),
        vec![json!({
            "trace":[[false,false,false,false,false],true,[true,false,false,false,false],[],null,
                true,true,[true,true,false,false,true],[],[]],"requests":{},
        })]
    );
}

#[test]
fn rejected_custom_reaction_restores_both_story_copies_and_refreshes_only_the_affected_story() {
    super::require_linked_backend();
    let target = channel(21);
    let original = builtin("❤");
    let mut heart = original.clone();
    heart["count"] = json!(2);
    heart["chosen"] = json!(0);
    let mut thumbs = builtin("👍");
    thumbs["count"] = json!(3);
    let views = json!({"seen":8,"reacted":2,"forwards":1,"peers":[],"reactions":[heart,thumbs],"hasList":true});
    let inputs = [
        json!({"replies":{(REACTION):["REACTION_INVALID"]},"routes":{(REFRESH):"STORY_ID_INVALID"},"actions":[
            seed_channel(21,false),seed_story(target,71,original,views),copies(target,71),
            {"op":"reaction","peer":target,"id":71,"reaction":{"kind":"custom","id":LARGE}},
            {"op":"waitRequest","method":REFRESH},copies(target,71),{"op":"reactionPending","peer":target,"id":71},
            {"op":"reaction","peer":target,"id":0,"reaction":builtin("👍")},
            {"op":"reaction","peer":target,"id":71,"reaction":{"kind":"stars"}},copies(target,71),
        ]}),
    ];
    let views = json!([
        8,
        2,
        1,
        [],
        true,
        [[["builtin", "❤"], 2, 0], [["builtin", "👍"], 3, null]]
    ]);
    let row = stored_story(71, json!(["builtin", "❤"]), views);
    let send = [
        words(&[0x7fd736b2, 0]),
        channel_input(21, -42),
        words(&[71, 0x8935fc73]),
        long(LARGE),
    ]
    .concat();
    let refresh = [
        words(&[0x5774ca74]),
        channel_input(21, -42),
        vector(&[words(&[71])]),
    ]
    .concat();
    assert_eq!(
        batch("linked-story_mutations", &inputs),
        vec![json!({
            "trace":[true,true,[row,row],true,true,[row,row],false,true,true,[row,row]],
            "requests":{(REACTION):[send],(REFRESH):[refresh]},
        })]
    );
}

#[test]
fn reaction_tracking_supersedes_old_requests_and_skips_refresh_after_deletion() {
    super::require_linked_backend();
    let inputs = [
        json!({"replies":{},"actions":[
            {"op":"trackRequest","name":"first","peer":11,"id":71,"reaction":builtin("❤")},
            {"op":"trackRequest","name":"newest","peer":11,"id":71,"reaction":builtin("👍")},
            {"op":"trackRequest","name":"unseen","peer":11,"id":72},
            {"op":"trackDeleted","peer":11,"id":72},{"op":"trackRefresh","peer":11,"id":72},
            {"op":"trackFinish","name":"unseen","success":false,"refresh":true},
            {"op":"trackBegin","name":"first","previous":null},{"op":"trackBegin","name":"newest","previous":builtin("❤")},
            {"op":"trackRefresh","peer":11,"id":71},{"op":"trackFinish","name":"newest","success":true,"refresh":true},
            {"op":"trackPending","peer":11,"id":71},{"op":"trackDeleted","peer":11,"id":71},
            {"op":"trackFinish","name":"first","success":false,"refresh":true},{"op":"trackPending","peer":11,"id":71},
        ]}),
        json!({"replies":{},"actions":[
            {"op":"trackRequest","name":"known","peer":11,"id":71,"reaction":builtin("❤")},
            {"op":"trackRequest","name":"unknown","peer":11,"id":72,"reaction":builtin("❤")},
            {"op":"trackBegin","name":"known","previous":null},{"op":"trackBegin","name":"unknown"},
            {"op":"trackFinish","name":"known","success":false,"refresh":true},
            {"op":"trackFinish","name":"unknown","success":false,"refresh":false},
            {"op":"trackPending","peer":11,"id":71},{"op":"trackPending","peer":11,"id":72},
        ]}),
    ];
    let accepted = json!([["builtin", "👍"], ["known", ["builtin", "👍"]], false]);
    assert_eq!(
        batch("linked-story_mutations", &inputs),
        vec![
            json!({"trace":[null,accepted,true,accepted,false],"requests":{}}),
            json!({"trace":[[["builtin","❤"],["known",null],true],[["builtin","❤"],["unknown"],false],false,false],"requests":{}}),
        ]
    );
}

#[test]
fn reconciliation_coalesces_one_repeat_and_ignores_stale_or_mismatched_completions() {
    super::require_linked_backend();
    let inputs = [json!({"replies":{},"actions":[
        {"op":"reconcileBegin","peer":11,"id":71,"name":"first"},{"op":"reconcilePending","peer":11,"id":71},
        {"op":"reconcileBegin","peer":11,"id":71,"name":"overlap1"},{"op":"reconcileBegin","peer":11,"id":71,"name":"overlap2"},
        {"op":"reconcileFinish","peer":11,"id":71,"uuid":"00000000-0000-0000-0000-000000000000"},
        {"op":"reconcileFinish","peer":11,"id":71,"name":"first"},{"op":"reconcilePending","peer":11,"id":71},
        {"op":"reconcileBegin","peer":11,"id":71,"name":"second"},
        {"op":"reconcileFinish","peer":11,"id":71,"name":"first"},{"op":"reconcilePending","peer":11,"id":71},
        {"op":"reconcileFinish","peer":11,"id":71,"name":"second"},{"op":"reconcilePending","peer":11,"id":71},
    ]})];
    let actual = batch("linked-story_mutations", &inputs);
    let first = actual[0]["trace"][0]
        .as_str()
        .expect("first reconciliation token");
    let second = actual[0]["trace"][7]
        .as_str()
        .expect("second reconciliation token");
    assert_eq!(first.len(), 36);
    assert_eq!(second.len(), 36);
    assert_ne!(first, second);
    assert_eq!(
        actual,
        vec![
            json!({"trace":[first,true,null,null,false,true,false,second,false,true,false,false],"requests":{}})
        ]
    );
}

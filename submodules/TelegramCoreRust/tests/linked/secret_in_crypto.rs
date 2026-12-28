use serde_json::{json, Value};

const MESSAGE: &str = "11223344";
const FROM_PARTICIPANT: &str = "\
0903000000000000578bd07dbc7234e90d7af63cfd38fe62b096614466065f5f2b82466fc88a474de4879294\
b4de19d8244d4a46c2974b15";
const FROM_CREATOR: &str = "\
0903000000000000d6a5515aac8b46e09ddc753f4991d55195debf34e05bd2a77c0205d6ead0847bf828ca79\
d7d17d57a2bd45613fb937a6";
const WIDEST_PADDING: &str = "\
0903000000000000e1e0a07571f5db0c59c30acddda7017ef45e1c49a9e223ecad0ae1c2677a1c1e9d0252a4\
e47ac4d696baad14bcc9b1b843d56fa100f9d7084a1891cc6ab179a3ae85cdb6084b6309751a8de0b1dae286\
8b442533ccd67d8414c75aba7fd037629e2aadb20fe6f767a59ea92506427e57ac8e70eecc4d8cf70e203fbd\
c71131a8f89ecaea6895f838f76189bbad622c6d90c0eb2dc40953f5e1bb55e7073d6dc6dbcce38f7bb03a55\
8c7751e467eeb1a777184ba447dbae396eb8280b8b549905c3e6ec0e64819ccdc8449d3c8453b97ba382fe0e\
fb9fca177ff366b7ae554a936749d2564e88c55485d2b68a9f85528a812c103e9059505db18200f9b92dcaa9\
c1af0b080eabb5fee37e50e6f7dabfc18d5c59700917c7cf7e2f34e2630e201c7f0879d49c9079ee24945027\
0f566461b1f9ee23e70266df13e3f6ebe4183937cf485e1966d94a53764971b86d2b658e5702ee5e8f6aaf6c\
4e564d8f27981b671e7c20831212b688c884b1d209a9c7544f86d1d0ee58f91e15e4f1de0b4448e7fe1200a4\
9740cae38274a8f1734d4cfb580ae241d43001652d5066cf862c138fa49ff19921f35119e718a612742b6ca0\
78577b8bbc19415952e4fcaab68f47ba8d7d076b4c947c908d9d6f450b806cbbab1599f7d33867491c9aa8ed\
ac07445876b35b0d542933111b76914a90bec26653b13384555cbf2948fbc61660e51e0245e72339ffc9a9ba\
bcebae55fcefb3071b6249109e3532389464e0ce4b0cec43c81f86ef42f8c19a600aab478b5b76ae23e286f1\
b57bd8a536692c73c0088e4d28c95f8c7a4e6e0041d022c19fa46b5e66e64eb97779b8a8dbf7d1d4ddcdf47c\
424f9d7d71acde28e19f0a26e6af4076302c86e718f91772996422aada15bbfe3e6c7bd5c4f7b17ace85af83\
35087eba54bc64aace3e0917da8f4ea88fadf9f59933386c6ba06aaffb1d2d5d7480ba33bc811d60184ff2db\
87bfb8bba2468f473e71fe4d426be77912b623f25df2e006c842b94019347f425f6f2f9b6c459aabda4d8840\
56211f56dcdd1894fc7e623d5b62ab10a2affd38eb9b6599992bf7650e5cd4ec24f447af29ae2382cb48dc50\
7c3bf7f941bd12b38bf263396c6139dcd521e75c09cc3b433c86a538a48ac6ea9692de1a78859b1ff0cba4c1\
b0ed12c066e55ba45c7bce4d65954610f5e01524c386d60153d5ee06b9fcbe3643610d8f97ffd6b7a37f60d9\
2e95524edb77f1472a7671cb9a88bbbab4c1a26fe088e96887a58eb4d5ec804e3cc15df683cdb1413818e6a3\
af6bf9764d2a9fb21128f2d56ffd75ddef22d5d37632048ad1901731e6b861c7ed830b81b1e81ba679ed3727\
c83813f2193a98789d1cfd64753e39977a90897c0a8cadc099a068986b544f332511f1b1a0b494c1f4c4a163\
874d34cde5bd4ee21ae41c07d8b5805a0d21157eb59a34e219e6d93a83b64096fce3ec3de30a6342ee02df00\
0c29a86600c018a9";
const NARROW_PADDING: &str = "\
0903000000000000ef56b7b0196fbbdfaa2a5726e34dc4ccb3313dc21f98ad4afd769f227ea0e83b6e25b0e8\
704795b732ee11cb19734df5";
const OVERSIZED_PADDING: &str = "\
09030000000000005282ee83f6ad83e99f5548eaa69a0161932e8f94a3be9b7bccd2bddf4e30ac244cc635c5\
5766910e86fa3f35a72efe3b3cbf42f8d4c56e7d3d794c7e66a0cdbb3d2dd858c013c12a2d81b60e221b2df5\
34ef8b06a2808249bb1c24df08446b24cd140b6324402e23e120721385cec220abdd8e489c2627d4d31991ea\
67369e60db96636d4a67f86f9fdeb1d63845e8bc61f6015b6940890b703c2bca5f22519e5ec95ebf9e7b3300\
065f06e76289d536fc9251b51b7bbfd7503751f5588eb4e01df3379fe3acb6a188aa598bc67799044fd54e6a\
26f249b0b89050700f69e0975c4b8191ff648b7b9003e873121e5f84e6ca50d25674f354cdc5c05749d78d89\
38a60a3e0a30c37a56a15c7a200729596db04a565e288a00b69ddb136cbb36704310e9e479b65a4ad467f347\
3127f89800d78899d4d0a696b4e90deefbe8d9134a6d7857187d418872139812a3a692383558b8158bfe1e66\
c53e756c365843a0f0c4643ae141c756383b0b8ebe18f7f2d4f9a14bb10aa1f2ea1965af5dc5100ad610043f\
7269e7e00698eed9c51086d0a2041fbf10503493376b6e69e732df7dcf9b3850e392a4738d050ed9094bc3f5\
6c11407baaccd7364ec6ec1712e89dcaa8fe0fd7977e4e14249137f9ff6dc80bcd6e3b7f994b485662e58b48\
43c88bdb9290308c6113f9e31b5c67aab34274e3b108b6a9e9531d5bd934a0176a2c8b670612e6b974b4f51c\
737cc11f3932e24ba07adff0eba9d40039f5c46fbde0b653cbe61e8ed240c23a9e112439ebf087cb97bbfca7\
6288820ae9d3a531001c13c6a88f2903a13455ae916cafff371a536d2b6e775cfd5cd527fd8e9f2df0f04501\
8f5167d73b5e06c12db426f90d52f510dc87c86db309cc896beee8ab1911c98582d630cbb132d805b12213fe\
882d9108b61f2aafa7b3f01c97097c0cf4abb804f0d7563e7065e6996218f8eb07a1cf379c80f657052a4d90\
415ca05198b81956e5afccd2ec7c144f732caba3b2c7a7070c8e9f9334433ec24141a78f5f2144c20b8d5dff\
ec953fbc55311114135641c0c24001ab91d64d53e63d168b5b684a3748e164ed274eb1dce88146333d7eb6be\
d3c3d25a7dcc2b258ecc46c36b6150dc496735adabe009477f7a967fd299ed1a9f54dd34d618e1c69ed40bee\
0c9a558db75b4ba7545a8ff43f2c6849e2a1526182dc50bc5041e131d6b3771479f568b9a7df1eb49625b13e\
b76f657ea19a40a60935a79046a16679fc56d0aa3571b86b122a7c40a827cb6530d1bc2c5bfa0f9e0d154234\
843b8bf00bb2e84ba25aa514857c60af2c7151e2d6bf4ead4064e1bdb57ca631631921b6a3b05f16791e5b34\
fcce3c862510e0f3332fcab6c0317df08ed4140306f9aa274717c24b585edcd50198e59e8c411f0df8ad5ef9\
d68b9e1e739574a471fce01d71b9e43615ad64ecf4a93c9d6f946fbc062fa223af119466d67aacc0040bc7be\
4c92666a407ecd0959b933761bec296fe68ad5f7e08c5a26";
const EMPTY_PAYLOAD: &str = "\
0903000000000000c730e78b220e82d216bbf5967c7d9810d3b9c1a0558c7d4d577c0a2732c59bd2";
const NEGATIVE_LENGTH: &str = "\
0903000000000000f7a12222407be38c3059b8393e8b499f38ad3789fd5e013327df71267500d7c3682c8ccd\
e8b7702a6edc1fdbfae95cf9";
const OVERLONG_LENGTH: &str = "\
0903000000000000e3fdab47940df236291a8f0a1ba7342151374d22a1e16014ed7e2bec05d9732e5a38342f\
17390f180ec69c5a35c18435";
const OVERLONG_LENGTH_BAD_KEY: &str = "\
090300000000000000000000000000000000000000000000de13769678d47dfb46d4819b752856dfb5c011ec\
4337141e570e66a3956f07b9";
const BAD_MESSAGE_KEY: &str = "\
090300000000000000000000000000000000000000000000fb3384ecfa865931da7dcceb0943ec4fe9a7cd0b\
0616aec55ea54f808b9821d8";
const V1_ALIGNED: &str = "\
0903000000000000b237ed17b3fdb6055be98b44a8e033c12fea06972c50bec64b38e30a4764d700";
const V1_PADDED: &str = "\
090300000000000019dca3db4256a4cb6ab713dcf15589a8b55226ae31a57a10c0986df0c7477280";
const V1_PADDING_16: &str = "\
0903000000000000b237ed17b3fdb6055be98b44a8e033c12fea06972c50bec64b38e30a4764d70063d4459c\
417d967e8184b84862777d9c";
const V1_PADDING_25: &str = "\
090300000000000019dca3db4256a4cb6ab713dcf15589a8b55226ae31a57a10c0986df0c7477280baa31468\
1b77e6a2983525e2d4d63a9f";
const V1_EMPTY: &str = "\
0903000000000000e7450a285173431b3e52c5c25299e4737d1b55fba58f00292be1ea35ea4f722d";
const V1_NEGATIVE: &str = "\
09030000000000007f242897ae50db3bda67b9a8f11cb499ffb5774a6e85e56e53d029b160fbc3cc";
const V1_OVERLONG: &str = "\
0903000000000000b4dbc58f73cceaaca2962b75b8e567247cad1b2f88d82f810ebd616aa1d00396";
const V1_BAD_MESSAGE_KEY: &str = "\
090300000000000000000000000000000000000000000000c40a4eff5a07cd3d9333069ae28c973c";
const C_NEXT: &str = "\
0903000000000000f80d072b2323f58b112105b88b23eab7a89455ec4e25fb10c2e8f02a31b32f3340e5f11b\
70e0369a66d793546a5e8899f280ebc0f6cac0768ccb9b80a3b5d41024bcba7c4273771f0f109f8c6eb0101d";
const C_LEGACY: &str = "\
09030000000000008be59f488b296b25a39f28d9321fda209957a77dd948aeb4c2e1cf0059b9234539ad3c94\
0b39c3f7023f9f48c55b5e8b44400c986ea908d3ef74fb344c689da0";
const C_UNANSWERED: &str = "\
0903000000000000dc29fd39e7fbee0c369aa9afd6c68361e7ec1cc4a162879f117a0d4706258ffb42cbd2b0\
1bad83880295ffa180c386bc5a2fd37aada1a06bac59cd605ab7444b149b4d6f4a25da4672a7c250b0cc6a2f";
const C_NEGATIVE_OUT: &str = "\
090300000000000065720c776e7f7843bb5fb2941059b65fa0b10280a50632fbbde005364bb5ffe17ef210ad\
48dc9c9c3206e54926a6af0ba477a74301a9a2da441e710778c16189023f8556ba85c6da04f8ee3a7fb30912";
const C_EVEN_IN: &str = "\
0903000000000000c37332dd5f256aa2c3d5730f27466903a2dcbd85337f87c62e939a9a5a8a194cb8a632af\
d742f7b415ca20924b242de9f955395adacb6b1e4b0965e47ae83ab0a4f98638a0a0344036c27ae9bd24850b";
const C_ODD_OUT: &str = "\
09030000000000003f4ff21bdd556503757eb79dcc136ea7be93657d7e08913826d3cd2f84c996c079b73ec1\
8998ac126e789857a30f5c6dfdbd66acda8babdcb93624047dc43f6e25a83925a91d7f42471a7345a644c616";
const C_OLD_LAYER: &str = "\
09030000000000008edff762eca748b6d49417fb1231073e85c0c0ba0ff8aa3d623465f1ad6e95d07987611c\
927d24d047aa00c363b030a8ff7a245a509bfa7dc6398bb361b667dc4a4dd780d9a1f4b31f8a23ad0844b11e";
const C_UNWRAPPED: &str = "\
09030000000000003ea02f0a164facaca1e220dd4f656e6f900b5e572d59f45b5a628d11775679f756c5bb3d\
17692ca23ee460a09e56247f";
const C_ONLY_SIGNATURE: &str = "\
09030000000000004f02d3780d42a50f5130e570deffa7197a46754ec12c1059d1c79f63658c5d7a44fe4ff6\
d795d22f80bd1c7f9a0f25bb";
const C_NO_LAYER: &str = "\
0903000000000000fd09ff626353ef7b8dff1775222d6ffad714076c851c8eee13ccd4752c128ef5263c7344\
72e0e293f8398292c3eab7716abfcdbd9466caf51cc3c04cec0370b9";
const C_NO_IN: &str = "\
09030000000000007a161d1b1b2a56dfeb89b5bb388f5909f0c20e40d6cb93d3ebaf672e3b1fbebe57432279\
58363e34392256bbf8a0cf2b102350007980dafb32985b05e8d75e5e";
const C_NO_OUT: &str = "\
09030000000000009f9f2140c9cdb9075eb6efa7edd4b94d4874d79c58d3b6e88f8fbbb11e88d8e8420248c2\
b0d41a18c846aa99152e35360c76d4f1d706af38fdd1725d605e963a";
const C_SHORT: &str = "\
090300000000000015037023c690daf6d86deed19d4b37e119aab67813fcac642dc0fb16c78f2663e94eaf9d\
33a1301a55ade14d53e9fda9";
const C_FILE: &str = "\
0903000000000000ffae41898aad405c6cbef7ee23a69648f734273d17d048c32a847a60c767b235432f357c\
d5bcbc48688b59526c6e0580ad154dfc7d89a7e25c40e93efc86ba0ba0e2470a9993035446719e9423c2c788";
const P_NEXT: &str = "\
0903000000000000d6f687dd0be10a207a577fa7bb032b3611b29d03ca82cb72ad606a1fdc7d01c06ad9a2be\
c8e3ae54966d1e1262bbd39ca23a499284864d20900996c8127e5e40b321c555e55395cf0fb63b07b84d938f";
const P_ODD_IN: &str = "\
0903000000000000c8473875ce6d798fae85ea9c261f52f0756df689c49176aa063c3e3b08f1650b832f9fa7\
5875ee6b301ba7fe7e2ae8470015dbf6628cad326920421ef832f63cab8e930549b6f0c2e3c6d791a0bbddb2";
const P_EVEN_OUT: &str = "\
09030000000000004426ead8ee8c6295f295e348a9d83ed4dc55f819446f3e92337a10b8ec1e03707695b517\
69ecd15e6f9b5b85b5407f38693dcb23c0bf43f07e0a5f043cddd563490cd2b264a331f72bbc1b9132945210";
const P_FIRST: &str = "\
0903000000000000b24439e640f43af6cc534a081446aca9a88f38ede571289bae8df4677ffd116f8575df4c\
b5131a9734114001d1e39fc45b3e9c9a1d6f461bdd7126222cda90b9acf990922130f2e5e62b61987063ed12";
const P_NEGATIVE_OUT: &str = "\
090300000000000092c9393e43cee7a73ec0128080f002162f45988b5dd92c769a4a81b5e0b187add6811f59\
80db4cb7e17221be9c724344fac885aded641b9796c33c6b89ce1b34a4fa7a6ffa2a5d52a8c01fa7cab6b3e4";
const B_LEGACY_SEQUENCED: &str = "\
09030000000000002e7d22eb17d8f068921810fffc3244e7d1cb6a9626971268b069e7a3d884faaf580cc779\
6bc17ee4484fcf314e983d7331d7fe8c9b8d3339bd1644ee5b070c0a0a7de66c4e4b20651ecb1e000b47187e";
const B_UNSUPPORTED_OLD: &str = "\
09030000000000007a286b1dd8c8568d52ab83b3ff0cff39607cdf056c1adc27b115a2233ebe52b91814abdf\
225406e0c47e2a8e80cf6217f782e38e033cdbef33052c27f57dc90169455342683555afb258e285eb866019";
const B_UPGRADE: &str = "\
0903000000000000d18573e2ec254212901a10455e42c8e80a16325a4f75c17fb5f8f793157b6fd86f9e850a\
d350724e79305b90953e29f7de7d5be068193d24fe2c97b481b53fc2e37d5cc80b215e3e9c758a31e3164016";
const B_FOLLOWING: &str = "\
09030000000000009c65c5354219ad8003b8377a325a73512dbea987631ce87fc28b07c0256fd6d2d4a27e64\
321b550e2ba7438f1ee760b6d39f93e9811591042a3d282005f0828026c4333539d2ee9f0b5f04d4d6ddb81c";
const B_LAYER_17: &str = "\
0903000000000000c91990d488f0b632b4694f37fb120e6c3fefe7192dbf2a9d6a0689960ab4ae7e09df8876\
00adc93f1438442d915858e25313e08eeb687886e7ab3c497aea9b4acf44516f0fb9e2d5806660152c08c45b";
const B_FUTURE: &str = "\
0903000000000000b4b5569dd698a9cbd0691e60567fbb06912ec9e2e58e55863296f39bc83e6f15a510b02c\
83ab56a1722815793d43a040a54d8c47628dcf638f2e8ab80bd3a4449566576a94e7fd159cee3de86e3ca61e";

fn run(chat: Value, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let mut input = json!({"steps": steps});
    if !chat.is_null() {
        input["chat"] = chat;
    }
    let mut results = crate::common::batch("linked-secret_in_crypto", &[input]);
    results.pop().unwrap().as_array().unwrap().clone()
}

fn pattern(count: usize) -> String {
    (0..count)
        .map(|index| format!("{:02x}", (index * 7 + 1) % 256))
        .collect()
}
fn decrypt(mode: &str, data: &str) -> Value {
    json!({"do": "decrypt", "mode": mode, "data": data})
}
fn encrypt(mode: &str, data: &str, literal: bool) -> Value {
    json!({"do": "encrypt", "mode": mode, "data": data, "literal": literal})
}

#[test]
fn version_two_decryption_accepts_only_the_peer_direction_and_bounded_padding() {
    let narrow = &FROM_PARTICIPANT[..FROM_PARTICIPANT.len() - 2];
    let cases: Vec<(&str, &str, Value)> = vec![
        ("creator", FROM_PARTICIPANT, json!(pattern(16))),
        ("participant", FROM_PARTICIPANT, json!(null)),
        ("participant", FROM_CREATOR, json!(pattern(16))),
        ("creator", FROM_CREATOR, json!(null)),
        ("v1", FROM_PARTICIPANT, json!(null)),
        ("creator", WIDEST_PADDING, json!(pattern(12))),
        ("creator", NARROW_PADDING, json!(null)),
        ("creator", OVERSIZED_PADDING, json!(null)),
        ("creator", EMPTY_PAYLOAD, json!(null)),
        ("creator", NEGATIVE_LENGTH, json!(null)),
        ("creator", OVERLONG_LENGTH, json!(null)),
        ("creator", OVERLONG_LENGTH_BAD_KEY, json!(null)),
        ("creator", BAD_MESSAGE_KEY, json!(null)),
        ("creator", narrow, json!(null)),
        ("creator", &FROM_PARTICIPANT[..70], json!(null)),
        ("v1", &FROM_PARTICIPANT[..70], json!(null)),
    ];
    let steps = cases
        .iter()
        .map(|(mode, data, _)| decrypt(mode, data))
        .collect();
    let results = run(Value::Null, steps);
    for (index, (mode, _, expected)) in cases.iter().enumerate() {
        assert_eq!(&results[index], expected, "{index} {mode}");
    }
}

#[test]
fn version_one_decryption_allows_at_most_sixteen_bytes_of_padding() {
    let narrow = &V1_ALIGNED[..V1_ALIGNED.len() - 2];
    let cases: Vec<(&str, Value)> = vec![
        (V1_ALIGNED, json!(pattern(12))),
        (V1_PADDED, json!(pattern(3))),
        (V1_PADDING_16, json!(pattern(12))),
        (V1_PADDING_25, json!(null)),
        (V1_EMPTY, json!(null)),
        (V1_NEGATIVE, json!(null)),
        (V1_OVERLONG, json!(null)),
        (V1_BAD_MESSAGE_KEY, json!(null)),
        (narrow, json!(null)),
    ];
    let steps = cases.iter().map(|(data, _)| decrypt("v1", data)).collect();
    let results = run(Value::Null, steps);
    for (index, (_, expected)) in cases.iter().enumerate() {
        assert_eq!(&results[index], expected, "{index}");
    }
}

#[test]
fn encryption_writes_the_fingerprint_and_only_the_peer_can_read_version_two() {
    let results = run(
        Value::Null,
        vec![
            encrypt("v1", &pattern(12), true),
            encrypt("v1", &pattern(3), false),
            encrypt("creator", &pattern(16), false),
            encrypt("participant", &pattern(3), false),
        ],
    );
    assert_eq!(
        results[0],
        json!({"prefix": "0903000000000000", "padding": 16, "data": V1_ALIGNED,
            "v1": pattern(12), "creator": null, "participant": null})
    );
    assert_eq!(
        results[1],
        json!({"prefix": "0903000000000000", "padding": 16,
            "v1": pattern(3), "creator": null, "participant": null})
    );
    for (row, reader, silent, plain, lengths) in [
        (
            &results[2],
            "participant",
            "creator",
            pattern(16),
            vec![32, 48, 64, 80],
        ),
        (
            &results[3],
            "creator",
            "participant",
            pattern(3),
            vec![32, 48, 64],
        ),
    ] {
        assert_eq!(row["prefix"], json!("0903000000000000"));
        assert!(lengths.contains(&row["padding"].as_i64().unwrap()));
        assert_eq!(row[reader], json!(plain));
        assert_eq!(row[silent], json!(null));
        assert_eq!(row["v1"], json!(null));
    }
}

fn keys() -> Value {
    let key: String = (0..256).map(|index| format!("{index:02x}")).collect();
    json!([[777, key, null, 0]])
}
fn sequence(role: i32, base_in: i32) -> Value {
    json!({"role": role, "kind": "sequence", "layer": 144, "local": 144, "remote": 144,
        "in": base_in, "out": 0, "top": null, "keys": keys()})
}
fn operations(bodies: &[&str]) -> Value {
    let ops: Vec<Value> = bodies
        .iter()
        .enumerate()
        .map(|(index, body)| {
            json!({"guid": 10 + index, "date": 100 + index, "type": 0, "fp": 777, "body": body})
        })
        .collect();
    json!({"do": "addEncrypted", "ops": ops})
}
fn process() -> Value {
    json!({"do": "processEncrypted"})
}
fn dump() -> Value {
    json!({"do": "dump", "parts": ["encrypted", "incoming", "state"]})
}
fn without_keys(state: &Value) -> Value {
    let mut state = state.clone();
    state.as_object_mut().unwrap().remove("keys");
    state
}

#[test]
fn a_creator_files_valid_sequence_numbers_and_drops_malformed_contents() {
    let mut add = operations(&[
        C_NEXT,
        C_LEGACY,
        C_UNANSWERED,
        C_NEGATIVE_OUT,
        C_EVEN_IN,
        C_ODD_OUT,
        C_OLD_LAYER,
        C_UNWRAPPED,
        C_ONLY_SIGNATURE,
        C_NO_LAYER,
        C_NO_IN,
        C_NO_OUT,
        C_SHORT,
        &"ab".repeat(40),
        C_NEXT,
        C_FILE,
    ]);
    add["ops"][14]["fp"] = json!(888);
    add["ops"][14]["type"] = json!(1);
    add["ops"][15]["file"] = json!([1, 2, 3, 4, 5]);
    let results = run(sequence(0, 3), vec![add, process(), dump()]);
    assert_eq!(results[0], json!(true));
    assert_eq!(
        results[1]["encrypted"],
        json!([[14, 24, 114, 1, 888, C_NEXT.len() / 2, null]])
    );
    assert_eq!(
        results[1]["incoming"],
        json!([
            [3, 101, 46, [0, 0], MESSAGE, null],
            [4, 102, 101, [-1, 1], MESSAGE, null],
            [5, 100, 144, [0, 2], MESSAGE, null],
            [8, 115, 73, [1, 5], MESSAGE, [1, 2, 3, 4, 5]]
        ])
    );
    assert_eq!(
        without_keys(&results[1]["state"]),
        without_keys(&sequence(0, 3))
    );
}

#[test]
fn a_participant_requires_the_mirrored_sequence_parity() {
    let results = run(
        sequence(1, 0),
        vec![
            operations(&[P_NEXT, P_ODD_IN, P_EVEN_OUT, P_FIRST, P_NEGATIVE_OUT]),
            process(),
            dump(),
        ],
    );
    assert_eq!(results[0], json!(true));
    assert_eq!(results[1]["encrypted"], json!([]));
    assert_eq!(
        results[1]["incoming"],
        json!([
            [0, 103, 144, [0, 0], MESSAGE, null],
            [1, 100, 144, [1, 1], MESSAGE, null]
        ])
    );
}

#[test]
fn a_basic_chat_moves_to_sequence_numbers_on_the_first_newer_layer() {
    let results = run(
        json!({"role": 0, "kind": "basic", "keys": keys()}),
        vec![
            json!({"do": "noop", "count": 2}),
            operations(&[
                C_UNWRAPPED,
                B_LEGACY_SEQUENCED,
                B_UNSUPPORTED_OLD,
                B_UPGRADE,
                B_FOLLOWING,
                C_UNWRAPPED,
            ]),
            process(),
            dump(),
        ],
    );
    assert_eq!(results[0], json!(true));
    assert_eq!(results[1]["encrypted"], json!([]));
    assert_eq!(
        results[1]["incoming"],
        json!([
            [0, 100, 8, null, "aabbccdd", null],
            [1, 101, 8, [0, 1], MESSAGE, null],
            [5, 103, 73, [0, 2], MESSAGE, null],
            [6, 104, 101, [0, 3], MESSAGE, null]
        ])
    );
    assert_eq!(
        without_keys(&results[1]["state"]),
        json!({"role": 0, "kind": "sequence", "layer": 73, "local": null, "remote": null,
            "in": 3, "out": 2, "top": null})
    );

    for (body, stored, active) in [(B_LAYER_17, 46, 46), (B_FUTURE, 200, 144)] {
        let results = run(
            json!({"role": 0, "kind": "basic", "keys": keys()}),
            vec![operations(&[body]), process(), dump()],
        );
        assert_eq!(
            results[1]["incoming"],
            json!([[0, 100, stored, [0, 0], MESSAGE, null]])
        );
        assert_eq!(results[1]["state"]["layer"], json!(active));
        assert_eq!(results[1]["state"]["in"], json!(0));
        assert_eq!(results[1]["state"]["out"], json!(0));
    }
}

#[test]
fn chats_without_an_active_key_exchange_discard_or_keep_encrypted_messages() {
    for chat in [
        json!({"role": 0, "kind": "terminated", "keys": keys()}),
        json!({"role": 1, "kind": "accepting", "keys": keys()}),
    ] {
        let body = if chat["role"] == json!(0) {
            C_NEXT
        } else {
            P_NEXT
        };
        let results = run(chat, vec![operations(&[body]), process(), dump()]);
        assert_eq!(results[0], json!(false));
        assert_eq!(results[1]["encrypted"], json!([]));
        assert_eq!(results[1]["incoming"], json!([]));
    }
    let results = run(Value::Null, vec![operations(&[C_NEXT]), process(), dump()]);
    assert_eq!(results[0], json!(false));
    assert_eq!(
        results[1]["encrypted"],
        json!([[0, 10, 100, 0, 777, C_NEXT.len() / 2, null]])
    );
}

#[test]
fn api_messages_take_the_key_fingerprint_from_the_first_eight_bytes() {
    let words = |parts: &[u32]| -> Vec<u8> { parts.iter().flat_map(|x| x.to_le_bytes()).collect() };
    let bytes = |data: &[u8]| -> Vec<u8> {
        let mut out = vec![data.len() as u8];
        out.extend_from_slice(data);
        out.resize(out.len().next_multiple_of(4), 0);
        out
    };
    let hex = |data: Vec<u8>| -> String { data.iter().map(|x| format!("{x:02x}")).collect() };
    let header = |constructor: u32, payload: &[u8]| {
        [
            words(&[constructor]),
            11i64.to_le_bytes().to_vec(),
            77i32.to_le_bytes().to_vec(),
            1234i32.to_le_bytes().to_vec(),
            bytes(payload),
        ]
        .concat()
    };
    let payload = [9, 3, 0, 0, 0, 0, 0, 0, 0xaa, 0xbb];
    let file = [
        words(&[0xa8008cd8]),
        1i64.to_le_bytes().to_vec(),
        2i64.to_le_bytes().to_vec(),
        5_000_000_000i64.to_le_bytes().to_vec(),
        4i32.to_le_bytes().to_vec(),
        5i32.to_le_bytes().to_vec(),
    ]
    .concat();
    let messages = [
        [header(0xed18c118, &payload), file].concat(),
        [header(0xed18c118, &payload), words(&[0xc21f497e])].concat(),
        header(0x23734b06, &[1, 2, 3]),
        header(0x23734b06, &[]),
    ];
    let steps = messages
        .into_iter()
        .map(|message| json!({"do": "fromApi", "bytes": hex(message)}))
        .collect();
    let results = run(Value::Null, steps);
    let secret = results[0][0].clone();
    assert_eq!(
        results,
        vec![
            json!([
                secret,
                77,
                11,
                1234,
                0,
                777,
                "0903000000000000aabb",
                [1, 2, 5_000_000_000i64, 4, 5]
            ]),
            json!([secret, 77, 11, 1234, 0, 777, "0903000000000000aabb", null]),
            json!([secret, 77, 11, 1234, 1, 0, "010203", null]),
            json!([secret, 77, 11, 1234, 1, 0, "", null]),
        ]
    );
    assert_eq!(secret, json!(3));
}

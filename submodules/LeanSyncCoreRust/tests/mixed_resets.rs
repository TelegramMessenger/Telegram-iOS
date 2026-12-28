mod common;

type Step<'a> = (&'a str, &'a str);

fn check(steps: &[Step<'_>]) {
    let script = steps
        .iter()
        .map(|(input, _)| *input)
        .collect::<Vec<_>>()
        .join(";");
    let inputs = [0, 1].map(|policy| format!("{policy};main:70:37:100:1000;{script}"));
    let traces = common::run("Step4Retain", &inputs.each_ref().map(String::as_str));
    for (input, trace) in inputs.iter().zip(traces) {
        let frames: Vec<_> = trace.split('|').collect();
        assert_eq!(frames.len(), steps.len(), "{input}: {trace}");
        for (index, ((event, expected), actual)) in steps.iter().zip(frames).enumerate() {
            assert_eq!(&actual, expected, "step {index} ({event}) in {input}");
        }
    }
}

const RESET_PEER: Step<'static> = ("m:h:reset:7", "[]");
const WANT_HISTORY: &str = "m:h:want:view:7.5.r.30.40.10.r";
const SEE_HISTORY: &str = "see:history";
const SEE_ACCOUNT: &str = "see:account";

#[test]
fn repeated_peer_resets_keep_an_active_confirmation_and_ignore_cancelled_callbacks() {
    check(&[
        (
            "m:h:want:view:8.-.r.10.20.10.-",
            "[hsend/0/8.-.r10-20x10/9/-10/10/21/9/10-20]",
        ),
        ("m:h:private:0", "[htimer/1/20000]"),
        (
            WANT_HISTORY,
            "[hsend/2/7.5.r30-40x10/29/-10/10/41/29/30-40]",
        ),
        (
            "m:h:page:2:38,34:-:-:0",
            "[hread/3/7.5.r30-40x10/30-38/38.34/10]",
        ),
        ("m:h:cand:3:37,31", "[hconfirm/4/7.5.r30-40x10/31.37/10]"),
        RESET_PEER,
        RESET_PEER,
        (
            SEE_HISTORY,
            "n5 W2 R[4:7.5.r30-40x10:confirming0] B[] P[8.-.r10-20x10:1]",
        ),
        ("m:h:conf:4:37", "[hcommit/5/7.5.r30-40x10/10/30-38/37]"),
        ("m:h:ok:5", "[htimer/6/20000]"),
        (
            "m:h:reset:7",
            "[hsend/7/7.5.r30-40x10/29/-10/10/41/29/30-40]",
        ),
        RESET_PEER,
        ("m:h:conf:4:31", "[]"),
        ("m:h:timer:6", "[]"),
        ("m:h:conf:7:33", "[]"),
        (
            SEE_HISTORY,
            "n8 W2 R[7:7.5.r30-40x10:request0] B[] P[8.-.r10-20x10:1]",
        ),
        (
            "m:h:page:7:39,32:-:-:0",
            "[hread/8/7.5.r30-40x10/30-39/39.32/10]",
        ),
        ("m:h:cand:8:38,35", "[hconfirm/9/7.5.r30-40x10/35.38/10]"),
        ("m:h:unwant:view:7.5.r.30.40.10.r", "[hcancel/9]"),
        RESET_PEER,
        ("m:h:conf:9:38", "[]"),
        (SEE_HISTORY, "n10 W1 R[] B[] P[8.-.r10-20x10:1]"),
        (
            WANT_HISTORY,
            "[hsend/10/7.5.r30-40x10/29/-10/10/41/29/30-40]",
        ),
        (
            "m:h:page:10:40,33:-:-:0",
            "[hread/11/7.5.r30-40x10/30-40/40.33/10]",
        ),
        ("m:h:cand:11:39,36", "[hconfirm/12/7.5.r30-40x10/36.39/10]"),
        RESET_PEER,
        ("m:h:conf:9:38", "[]"),
        ("m:h:conffail:9:t", "[]"),
        ("m:h:ok:12", "[]"),
        (
            SEE_HISTORY,
            "n13 W2 R[12:7.5.r30-40x10:confirming0] B[] P[8.-.r10-20x10:1]",
        ),
        ("m:h:conf:12:36", "[hcommit/13/7.5.r30-40x10/10/30-40/36]"),
        ("m:h:conf:12:39", "[]"),
        ("m:h:ok:5", "[]"),
        (
            SEE_HISTORY,
            "n14 W2 R[13:7.5.r30-40x10:committing] B[] P[8.-.r10-20x10:1]",
        ),
        ("m:h:ok:13", "[htimer/14/20000]"),
        (
            "m:h:timer:1",
            "[hsend/15/8.-.r10-20x10/9/-10/10/21/9/10-20]",
        ),
        (
            SEE_HISTORY,
            "n16 W2 R[15:8.-.r10-20x10:request0] B[] P[7.5.r30-40x10:14]",
        ),
    ]);
}

#[test]
fn repeated_account_resets_accept_only_current_completions_while_history_retries() {
    check(&[
        ("m:a:store:10.1.20.2", "[]"),
        ("m:a:launched", "[poll/0]"),
        ("m:a:inputs:0:10.1.20.2:-", "[send/1/diff/10.1.20.2/-]"),
        ("m:a:ans:1:long:100", "[waitreset/2/1]"),
        ("m:a:timer:2", "[resetacct/3/100]"),
        (
            WANT_HISTORY,
            "[hsend/0/7.5.r30-40x10/29/-10/10/41/29/30-40]",
        ),
        ("m:h:page:0:38:-:-:0", "[hread/1/7.5.r30-40x10/30-38/38/10]"),
        ("m:h:cand:1:37", "[hconfirm/2/7.5.r30-40x10/37/10]"),
        ("m:a:reset:3:100.2.30.3", "[poll/4]"),
        ("m:a:inputs:4:100.2.30.3:-", "[send/5/diff/100.2.30.3/-]"),
        ("m:a:ans:5:long:200", "[waitreset/6/2]"),
        ("m:a:reset:6:999.9.99.9", "[]"),
        ("m:a:timer:6", "[resetacct/7/200]"),
        ("m:a:reset:3:999.9.99.9", "[]"),
        ("m:a:timer:6", "[]"),
        (
            SEE_ACCOUNT,
            "catchingUp 100.2.30.3 r2 - n8 [fetch()@reset7.200]",
        ),
        ("m:h:conf:2:37", "[hcommit/3/7.5.r30-40x10/10/30-38/37]"),
        ("m:h:conf:2:32", "[]"),
        ("m:h:raced:3", "[htimer/4/200]"),
        RESET_PEER,
        (SEE_HISTORY, "n5 W1 R[] B[7.5.r30-40x10:4:1] P[]"),
        ("m:a:reset:7:200.3.40.4", "[poll/8]"),
        ("m:a:reset:7:999.9.99.9", "[]"),
        (SEE_ACCOUNT, "catchingUp 200.3.40.4 r2 - n9 [fetch()@read8]"),
        (
            "m:h:timer:4",
            "[hsend/5/7.5.r30-40x10/29/-10/10/41/29/30-40]",
        ),
        ("m:h:page:5:39:-:-:0", "[hread/6/7.5.r30-40x10/30-39/39/10]"),
        ("m:h:cand:6:35", "[hconfirm/7/7.5.r30-40x10/35/10]"),
        ("m:a:inputs:8:200.3.40.4:-", "[send/9/diff/200.3.40.4/-]"),
        ("m:h:conf:2:37", "[]"),
        ("m:h:conffail:2:def", "[]"),
        (
            SEE_HISTORY,
            "n8 W1 R[7:7.5.r30-40x10:confirming1] B[7.5.r30-40x10:-:1] P[]",
        ),
        ("m:h:conf:7:35", "[hcommit/8/7.5.r30-40x10/10/30-39/35]"),
        ("m:h:ok:8", "[htimer/9/20000]"),
        (SEE_HISTORY, "n10 W1 R[] B[] P[7.5.r30-40x10:9]"),
        ("m:a:reset:9:999.9.99.9", "[]"),
        (
            "m:a:ans:9:empty:50:5:81",
            "[commit/10/diff/200.3.40.4/s81/g/m0/u0/d-/200.3.50.5]",
        ),
        ("m:a:commit:10:ok:-:0", "[endchain/11/]"),
        ("m:a:ended:11:0", "[account/idle]"),
        (SEE_ACCOUNT, "idle 200.3.50.5 r0 - n12 []"),
    ]);
}

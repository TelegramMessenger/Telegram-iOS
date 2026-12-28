import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

precedence = "core_chan::retry_uses_the_newly_stored_hash_while_the_pushed_peer_is_still_cached"
identity = "core_chan::exclusion_discards_only_the_pushed_peer_that_started_the_request"
method = "updates.getChannelDifference"


controls = {
    precedence: (1, ["prefer-push"]),
    identity: (3, ["erase-new", "compare-hash", "retain-old"]),
    "core_chan::a_stored_hash_takes_priority_and_an_unrelated_push_cannot_supply_one": (3, ["cross-channel"]),
    "story_folders::dropping_the_folder_list_during_a_rename_keeps_the_write_and_suppresses_its_callback": (2, ["late-callback", "lost-write"]),
    "story_folders::album_order_validates_locally_and_only_a_matching_reply_invalidates_the_album_cache": (1, ["erase-sibling", "accept-wrong-id"]),
    "story_viewers::a_held_viewer_page_blocks_only_its_own_list_and_merges_once_when_released": (1, ["duplicate-page"]),
    "story_more_lists::a_hashtag_search_applies_updates_that_arrive_while_its_page_loads": (1, ["late-reaction"]),
    "netmore_manager::idle_timers_arm_on_completion_and_cancellation_and_dispose_on_reuse_and_release": (1, ["orphan-timer"]),
    "netmore_manager::canceled_requests_stay_silent_while_a_false_reply_still_completes": (1, ["late-success"]),
    "netmore_manager::disposing_a_request_with_no_worker_leaves_a_live_target_free_to_complete": (1, ["starve-other-target"]),
}


def replay(suite):
    inputs = [json.loads(line) for line in sys.stdin]
    records = Path(os.environ["TRACE_FILE"]).read_text().splitlines()
    [(index, values)] = [(i, row[2]) for i, line in enumerate(records)
                         if (row := json.loads(line))[0] == suite and row[1] == inputs]
    [actual] = values
    fault = os.environ["FAULT"]
    if fault == "prefer-push" and index == 0:
        for offset in (4, 8):
            packet = actual[offset][method][1]
            if packet[20:28] != [1, 0, 0, 0, 0, 0, 0, 0]:
                raise ValueError(packet)
            packet[20:28] = [66, 0, 0, 0, 1, 0, 0, 0]
    if (fault, index) in [("erase-new", 1), ("compare-hash", 2)]:
        if actual[2] != actual[1] or actual[2][0] != 1:
            raise ValueError(actual)
        actual[2] = None
    if fault == "retain-old" and index == 0:
        if actual[1] is not None:
            raise ValueError(actual)
        actual[1] = actual[0]
    if fault == "cross-channel" and index == 2:
        actual[0][method] = json.loads(records[0])[2][0][0][method]
    if fault == "late-callback" and index == 1:
        actual[0]["callbacks"] = [True]
    if fault == "lost-write" and index == 1:
        actual[0]["after"] = actual[0]["before"]
    if fault == "erase-sibling":
        actual[-2][2] = None
    if fault == "accept-wrong-id":
        actual[-6] = True
    if fault == "duplicate-page":
        requests = actual["requests"]["stories.getStoryViewsList"]
        requests.append(requests[1])
    if fault == "late-reaction":
        actual[3]["items"][0][3] = None
    if fault == "orphan-timer":
        actual[5]["disposed"][2] = False
    if fault == "late-success":
        actual[-1].append(["value", "cancel", True])
    if fault == "starve-other-target":
        actual[-1] = []
    print(json.dumps(actual))


def check(root, binary):
    directory = root / "controls"
    directory.mkdir()
    with tempfile.TemporaryDirectory(dir=directory) as temp:
        adapter = Path(temp) / "replay"
        adapter.write_text("#!" + sys.executable + "\n" + Path(__file__).read_text())
        adapter.chmod(0o700)
        for test, (count, faults) in controls.items():
            trace = root / "ordinary/observations/linked" / test.replace("::", ".")
            if len(trace.read_text().splitlines()) != count:
                raise ValueError(trace)
            for fault in ["unchanged", *faults]:
                env = {k: v for k, v in os.environ.items() if not k.startswith("TELEGRAM_CORE_")}
                env.update(TELEGRAM_CORE_CANDIDATE=str(adapter), TRACE_FILE=str(trace), FAULT=fault)
                run = subprocess.run([binary, "--exact", test], env=env, text=True,
                                     stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
                (directory / (test.split("::")[1] + "." + fault)).write_text(run.stdout)
                if fault == "unchanged":
                    if run.returncode or f"test {test} ... ok" not in run.stdout:
                        raise ValueError(run.stdout)
                elif run.returncode != 101 or f"test {test} ... FAILED" not in run.stdout or "assertion `left == right` failed" not in run.stdout:
                    raise ValueError(run.stdout)
                print(test, fault, run.returncode)


if __name__ == "__main__":
    if len(sys.argv) == 2:
        replay(sys.argv[1])
    else:
        check(Path(sys.argv[1]).resolve(strict=True), Path(sys.argv[2]).resolve(strict=True))

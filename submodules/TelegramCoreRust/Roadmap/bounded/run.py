import json
import os
from pathlib import Path
import sys

from snapshot import verify, require
from measure import launch, finish

names = {
    "ads": "messages_ads::cached_ads_survive_empty_and_failed_fetches_with_controlled_subscriptions",
    "callback": "callback::callback_phases_register_before_reply_delivery",
    "both": "call::hold_both",
    "discard": "call::hold_discard",
    "cleaned": "folder::startup_after_cleanup",
    "queued": "folder::startup_after_pull_queued",
    "slow": "call::slow_context_subscriber_preserves_future_subscriber_order",
    "coalesced": "folder::folder_pull_survives_coalescing_with_the_foreign_entry",
    "auto": "messages_ads::an_empty_or_failed_answer_leaves_the_cached_ads_published",
    "misc": "callback::polls_callback_password_and_misc_edges",
    "folder": "folder::foreign_entry_in_the_folder_log_is_dropped_before_the_pull",
    "original": "call::a_call_that_cannot_be_confirmed_is_abandoned",
    "events": "call::immediate_confirmation_reports_every_publication",
    "fresh": "call::confirmation_failures_on_fresh_managers",
}
controls = ["ads", "callback", "both", "discard", "cleaned", "queued"]
group = ["slow", "coalesced", "auto", "misc", "folder", "original", "events", "fresh"]
phases = {"control": [controls], "focus": [group, group + controls[:2], group + controls[2:4]],
          "capture": [["events"] * 6 for _ in range(3)]}


def cases(phase):
    for i, labels in enumerate(phases[phase]):
        yield [(f"{phase}-{i}-{j}-{label}", label) for j, label in enumerate(labels)]


def run(root, phase):
    verify()
    codes = []
    os.environ["SWIFT_BACKTRACE"] = "enable=yes,threads=crashed,registers=none,images=none,interactive=no"
    for batch in cases(phase):
        jobs = [launch(root, directory, [str(root / "bounded"), "--exact", names[label]]) for directory, label in batch]
        codes.extend(finish(job) for job in jobs)
    return int(any(codes))


if __name__ == "__main__":
    sys.exit(run(Path(sys.argv[1]).resolve(strict=True), sys.argv[2]))

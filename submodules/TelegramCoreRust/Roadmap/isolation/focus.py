import json
from pathlib import Path
import sys

from snapshot import verify, require
from measure import launch, finish
from reconcile import cargo_rows

schedules = {
    "original": "call::a_call_that_cannot_be_confirmed_is_abandoned",
    "events": "call::immediate_confirmation_reports_every_publication",
    "gated": "call::confirmation_failures_after_confirming_is_published",
    "fresh": "call::confirmation_failures_on_fresh_managers",
    "folders": "folder::foreign_entry_in_the_folder_log_is_dropped_before_the_pull",
    "queued": "folder::startup_after_pull_queued",
    "cleaned": "folder::startup_after_cleanup",
    "tl": "serialization::request_encryption_serializes_the_supplied_field_length",
    "width": "lifecycle::provider_exports_the_minimal_unsigned_field_before_serialization",
    "create": "lifecycle::creating_a_secret_chat_sends_the_public_value_of_the_stored_secret",
}


def run(root):
    verify()
    binary = str(root / "probes")
    jobs = []
    for round in range(1, 4):
        group = [launch(root, f"{label}-{round}", [binary, "--exact", name]) for label, name in schedules.items()]
        for job in group:
            jobs.append(finish(job))
    require(not any(jobs), "focused schedule failed")


if __name__ == "__main__":
    run(Path(sys.argv[1]).resolve(strict=True))

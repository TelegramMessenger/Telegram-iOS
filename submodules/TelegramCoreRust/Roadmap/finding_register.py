import csv
from pathlib import Path
import sys

from verify_current import catalog_hash, digest, require

links = {
    9: [
        ("viewing_reactions::stars_queued_in_a_second_chat_duplicate_the_first_chats_waiting_send", "518 519",
         "While the first send waits, a second chat produces a second first-chat packet under another random ID."),
        ("viewing_reactions::stars_queued_in_a_second_chat_pay_the_first_chat_again_under_a_new_random_id", "619 620 621",
         "With the first send already forced, queuing another chat still produces two first-chat packets with distinct IDs."),
    ],
    10: [("r7_calls::conference_message_that_cannot_be_encoded_is_sent_unencrypted", "194 201 202 204",
          "Valid text yields one encrypted packet. The unpaired surrogate yields a plain packet containing the original prefix.")],
    11: [("r7_peers::cached_join_requests_keep_order_but_read_folder_link_flags_from_dates", "168",
          "The decoded request order is 6 then 5 and both nonzero dates yield true. The malformed unequal-length case remains open.")],
    12: [
        ("laste_crash::an_album_refused_with_an_unindexed_expired_file_reference_traps", "47",
         "The album traps with the exact Swift invalid-range diagnostic."),
        ("laste_crash::a_single_forward_refused_with_an_unindexed_expired_file_reference_traps", "47",
         "The single forward traps with the same diagnostic."),
        ("laste_crash::the_same_album_and_forward_retry_once_and_fail_for_an_invalid_file_reference", "71 74 76 77",
         "The INVALID control sends twice, and the forward stores failed flags and the error string."),
    ],
    13: [("acct_login::an_authorization_update_authorizes_the_postbox_without_switching_the_account_record", "9 11",
          "Authorized Postbox state coexists with an absent current account in the sampled manager state. See the two separate transaction-ordered observations.")],
    14: [("z4_engine_misc::engine_pending_story_signals_and_music_listen", "112 113",
          "Both operations complete with no music-listen packet. No server outcome is exercised.")],
}


def register(root, evidence, output):
    require(digest(root / "catalog.csv") == catalog_hash, "catalog changed")
    with evidence.open() as stream:
        ids = {r["test"]: r for r in csv.DictReader(stream) if r["phase"] == "ordinary" and r["target"] == "linked"}
    with (root / "catalog.csv").open() as stream, output.open("w", newline="") as out:
        writer = csv.writer(out, lineterminator="\n")
        writer.writerow(["row", "document", "line", "text", "test", "rust", "assertions", "observation", "trace_sha256"])
        found = set()
        for index, row in enumerate(csv.DictReader(stream), 1):
            if row["kind"] != "document":
                continue
            line = int(row["line"])
            head = [index, row["source"], line, row["obligation"]]
            if row["source"] != "FINDINGS.md" or line not in links:
                writer.writerow([*head, "", "", "", "unreviewed", ""])
                continue
            found.add(line)
            for test, checks, observation in links[line]:
                run = ids[test]
                require(run["status"] == "ok" and set(checks.split()) <= set(run["assertion_candidates"].split()), test)
                require(len(run["trace_sha256"]) == 64, test)
                writer.writerow([*head, test, run["rust"], checks, observation, run["trace_sha256"]])
        require(found == set(links), "missing confirmed finding")


if __name__ == "__main__":
    register(*(Path(arg) for arg in sys.argv[1:]))

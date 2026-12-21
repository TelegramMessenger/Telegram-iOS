"""Tests for ClaimCallersCheck.

Run: python3 -m unittest discover -s build-system/Make/tests -v
"""

import os
import shutil
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))

import ClaimCallersCheck  # noqa: E402

LIST = ClaimCallersCheck.LIST_PATH
CORE = 'submodules/TelegramCore/Sources/State/'

# One call of each claim-bearing move, as TelegramCore writes it.
CALLS = {
    'closeHistoryRange': 'transaction.closeHistoryRange(peerId: p, threadId: nil, namespace: n, space: .everywhere, range: 1 ... 5)\n',
    '.UpperHistoryBlock': 'let _ = transaction.addMessages(messages, location: .UpperHistoryBlock)\n',
    '.InOrder': 'let _ = transaction.addMessages(messages, location: .InOrder)\n',
    '.Fill(': 'let _ = transaction.addMessages(messages, location: .Fill(space, threadId: nil, range: 1 ... 5))\n',
    'setMessageHistoryAnchor': 'transaction.setMessageHistoryAnchor(peerId: p, namespace: n, anchor: .id(5))\n',
    'setHistoryAnchor': 'setHistoryAnchorFromDialogTop(transaction: transaction, peerId: p, topMessageId: 5)\n',
    'raiseHistoryAnchor': 'raiseHistoryAnchorOverMainHoles(transaction: transaction, peerId: p, to: 5)\n',
    'withUpdatedSynchronizedUntilMessageId': 'transaction.setPeerChatState(p, state: state.withUpdatedSynchronizedUntilMessageId(5))\n',
    'synchronizedUntilMessageId:': 'transaction.setPeerChatState(p, state: ChannelState(pts: 1, invalidatedPts: nil, synchronizedUntilMessageId: top))\n',
    'raiseMessageHistoryThreadFillMark': 'let _ = transaction.raiseMessageHistoryThreadFillMark(peerId: p, threadId: 1, namespace: n, closed: c, to: 5)\n',
    'raiseHistoryThreadFillMark': 'raiseHistoryThreadFillMark(transaction: transaction, peerId: p, threadId: 1, closed: c, answerIds: ids)\n',
    'markHistoryStart': 'transaction.markHistoryStart(peerId: p, namespace: n, threadId: nil, id: 5)\n',
    'storeSentMessageInPlace': 'transaction.storeSentMessageInPlace(id, sequenced: true)\n',
    'clearHistoryToTop': 'transaction.clearHistoryToTop(p, namespace: n, top: 5, forEachMedia: nil)\n',
}


class TreeTestCase(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.mkdtemp()
        self.listing()

    def tearDown(self):
        shutil.rmtree(self.root)

    def write(self, path, text):
        full = os.path.join(self.root, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, 'w', encoding='utf-8', newline='') as f:
            f.write(text)

    def listing(self, *entries):
        # Line 1 is a comment and line 2 is blank, so the first entry is on line 3.
        self.write(LIST, '# Claim-bearing callers.\n\n' + ''.join('{} {} {}\n'.format(*entry) for entry in entries))

    def errors(self):
        return ClaimCallersCheck.check(self.root, use_git=False)

    def assertPasses(self):
        self.assertEqual(self.errors(), [])

    def assertFailsWith(self, *fragments):
        errors = self.errors()
        self.assertTrue(errors, 'expected the check to fail')
        text = '\n'.join(errors)
        for fragment in fragments:
            self.assertIn(fragment, text)


class UnlistedCallers(TreeTestCase):
    def test_an_unlisted_caller_of_close_history_range_fails(self):
        self.write(CORE + 'Holes.swift', CALLS['closeHistoryRange'])
        self.assertFailsWith(CORE + 'Holes.swift:1', 'closeHistoryRange', LIST)

    def test_a_listed_caller_passes(self):
        self.write(CORE + 'Holes.swift', CALLS['closeHistoryRange'])
        self.listing(('closeHistoryRange', CORE + 'Holes.swift', 1))
        self.assertPasses()

    def test_a_listed_caller_with_more_calls_than_listed_fails(self):
        self.write(CORE + 'Holes.swift', CALLS['closeHistoryRange'] * 2)
        self.listing(('closeHistoryRange', CORE + 'Holes.swift', 1))
        self.assertFailsWith(CORE + 'Holes.swift', 'closeHistoryRange', '2')

    def test_a_listed_caller_whose_count_drops_fails(self):
        self.write(CORE + 'Holes.swift', CALLS['closeHistoryRange'])
        self.listing(('closeHistoryRange', CORE + 'Holes.swift', 2))
        self.assertFailsWith(LIST + ':3', CORE + 'Holes.swift', 'closeHistoryRange')

    def test_a_listed_caller_with_no_call_left_fails(self):
        self.write(CORE + 'Holes.swift', 'let x = 1\n')
        self.listing(('closeHistoryRange', CORE + 'Holes.swift', 1))
        self.assertFailsWith(LIST + ':3', 'delete this line')

    def test_a_listed_file_that_no_longer_exists_fails(self):
        self.listing(('closeHistoryRange', CORE + 'Gone.swift', 1))
        self.assertFailsWith(LIST + ':3', CORE + 'Gone.swift')

    def test_the_same_move_and_file_listed_twice_fails(self):
        self.write(CORE + 'Holes.swift', CALLS['closeHistoryRange'])
        self.listing(('closeHistoryRange', CORE + 'Holes.swift', 1), ('closeHistoryRange', CORE + 'Holes.swift', 1))
        self.assertFailsWith(LIST + ':4', 'twice')

    def test_an_unknown_move_in_the_list_fails(self):
        self.listing(('removeHole', CORE + 'Holes.swift', 1))
        self.assertFailsWith(LIST + ':3', 'removeHole')

    def test_a_malformed_line_fails(self):
        self.write(LIST, '# Claim-bearing callers.\n\nclearHistoryToTop ' + CORE + 'Holes.swift\n')
        self.assertFailsWith(LIST + ':3')

    def test_entries_out_of_order_fail(self):
        self.write(CORE + 'A.swift', CALLS['.InOrder'])
        self.write(CORE + 'B.swift', CALLS['.InOrder'])
        self.listing(('.InOrder', CORE + 'B.swift', 1), ('.InOrder', CORE + 'A.swift', 1))
        self.assertFailsWith(LIST + ':4', 'order')

    def test_a_missing_list_fails(self):
        os.remove(os.path.join(self.root, LIST))
        self.assertFailsWith(LIST)


class EachMoveIsCountedPerFile(TreeTestCase):
    def test_every_move_is_counted(self):
        self.assertEqual(set(CALLS), set(ClaimCallersCheck.MOVE_NAMES))
        for move, call in sorted(CALLS.items()):
            with self.subTest(move=move):
                self.write(CORE + 'Site.swift', call * 2)
                self.listing()
                self.assertFailsWith(CORE + 'Site.swift:1', move)
                self.listing((move, CORE + 'Site.swift', 2))
                self.assertPasses()
                self.listing((move, CORE + 'Site.swift', 3))
                self.assertFailsWith(CORE + 'Site.swift', move)

    def test_counts_are_per_file_and_per_move(self):
        self.write(CORE + 'A.swift', CALLS['.InOrder'] + CALLS['.UpperHistoryBlock'] + CALLS['.UpperHistoryBlock'])
        self.write(CORE + 'B.swift', CALLS['.InOrder'])
        self.listing(
            ('.InOrder', CORE + 'A.swift', 1),
            ('.InOrder', CORE + 'B.swift', 1),
            ('.UpperHistoryBlock', CORE + 'A.swift', 2),
        )
        self.assertPasses()

    def test_the_census_lists_what_it_finds(self):
        self.write(CORE + 'A.swift', CALLS['.InOrder'] + CALLS['markHistoryStart'])
        self.assertEqual(
            ClaimCallersCheck.census(self.root, use_git=False),
            {('.InOrder', CORE + 'A.swift'): 1, ('markHistoryStart', CORE + 'A.swift'): 1},
        )


class WhatIsNotAClaim(TreeTestCase):
    def test_comments_and_strings_do_not_count(self):
        self.write(CORE + 'A.swift', (
            '// transaction.closeHistoryRange(peerId: p)\n'
            '/* location: .InOrder */\n'
            'let s = "location: .UpperHistoryBlock, clearHistoryToTop("\n'
            'let t = """\n'
            '    markHistoryStart(\n'
            '    """\n'
        ))
        self.assertPasses()

    def test_code_inside_string_interpolation_counts(self):
        self.write(CORE + 'A.swift', 'let s = "\\(transaction.storeSentMessageInPlace(id, sequenced: true))"\n')
        self.assertFailsWith(CORE + 'A.swift:1', 'storeSentMessageInPlace')

    def test_the_clear_history_enum_case_and_a_views_remove_hole_do_not_count(self):
        self.write(CORE + 'A.swift', (
            'operations.append(.clearHistory(peerId, threadId: nil))\n'
            'transaction.clearHistory(peerId, threadId: nil, minTimestamp: nil, maxTimestamp: nil, namespaces: .all, forEachMedia: nil)\n'
            'view.removeHole(hole)\n'
            'let location: AddMessagesLocation = .Random\n'
            'let order: SortOrder = .InOrderOfArrival\n'
        ))
        self.assertPasses()

    def test_declarations_do_not_count(self):
        self.write(CORE + 'HistoryAnchors.swift', (
            'func setHistoryAnchor(transaction: Transaction, peerId: PeerId, anchor: MessageHistoryAnchor) {\n'
            '}\n'
            'func raiseHistoryAnchor(transaction: Transaction, peerId: PeerId, to id: MessageId.Id) {\n'
            '}\n'
            'public func withUpdatedSynchronizedUntilMessageId(_ id: Int32?) -> ChannelState {\n'
            '}\n'
            'public let synchronizedUntilMessageId: Int32?\n'
            'public init(pts: Int32, invalidatedPts: Int32?, synchronizedUntilMessageId: Int32?) {\n'
            '}\n'
        ))
        self.assertPasses()

    def test_a_channel_state_without_an_anchor_or_copying_its_own_does_not_count(self):
        self.write(CORE + 'A.swift', (
            'let a = ChannelState(pts: pts, invalidatedPts: nil, synchronizedUntilMessageId: nil)\n'
            'return ChannelState(pts: pts, invalidatedPts: self.invalidatedPts, synchronizedUntilMessageId: self.synchronizedUntilMessageId)\n'
        ))
        self.assertPasses()

    def test_tests_and_postbox_are_out_of_scope(self):
        self.write('submodules/TelegramCore/Tests/StateSync/A.swift', CALLS['closeHistoryRange'])
        self.write('submodules/Postbox/Sources/Postbox.swift', CALLS['clearHistoryToTop'])
        self.write('Telegram/SiriIntentsTests/A.swift', CALLS['.InOrder'])
        self.assertPasses()

    def test_a_listed_out_of_scope_path_fails(self):
        self.write('submodules/TelegramCore/Tests/StateSync/A.swift', CALLS['closeHistoryRange'])
        self.listing(('closeHistoryRange', 'submodules/TelegramCore/Tests/StateSync/A.swift', 1))
        self.assertFailsWith(LIST + ':3', 'not checked')

    def test_app_modules_are_in_scope(self):
        self.write('submodules/TelegramUI/Sources/A.swift', CALLS['.InOrder'])
        self.assertFailsWith('submodules/TelegramUI/Sources/A.swift:1', '.InOrder')


class Run(TreeTestCase):
    def test_run_returns_zero_on_a_clean_tree(self):
        self.assertEqual(ClaimCallersCheck.run(self.root, use_git=False), 0)

    def test_run_returns_one_on_a_problem(self):
        self.write(CORE + 'A.swift', CALLS['.InOrder'])
        stderr = sys.stderr
        sys.stderr = open(os.devnull, 'w')
        try:
            self.assertEqual(ClaimCallersCheck.run(self.root, use_git=False), 1)
        finally:
            sys.stderr.close()
            sys.stderr = stderr


if __name__ == '__main__':
    unittest.main()

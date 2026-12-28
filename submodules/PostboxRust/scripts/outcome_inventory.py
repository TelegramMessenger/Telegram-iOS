import csv
from io import StringIO
import re
import sys

from behavior_scope import root, rows
from verify_public_api import POSTBOX_ROOT, parse_swift_public_decls, strip_comments_and_strings

markers = {
    'return': r'\breturn\b',
    'absence': r'\b(?:nil|false)\b',
    'error': r'\b(?:throw|catch|putError|assert|assertionFailure|precondition|preconditionFailure|fatalError)\b',
    'decision': r'\b(?:if|guard|switch|case|default)\b|\?\?',
    'mutation': r'\b(?:insert|remove|append|set|update|replace|removeAll|swap|modify)\b|\s=(?!=)',
    'storage': r'\b(?:valueBox|begin|commit|beforeCommit|rollback|restart|close|sync|fsync|rename|unlink)\b',
    'delivery': r'\b(?:afterCommit|putNext|putCompletion|async|dispose|start|completion|callback|signal|wait|subscribe)\b',
}
register = root / 'resources/api-outcomes.csv'


def inventory():
    declarations = {}
    for source in rows('sources'):
        path = source['source']
        raw = (POSTBOX_ROOT / path).read_text()
        lines = strip_comments_and_strings(raw).splitlines()
        for declaration in parse_swift_public_decls(path, raw):
            if not declaration['is_executable']:
                continue
            first = declaration['line']
            end = declaration['end_line']
            sites = [' '.join(str(i) for i in range(first, end + 1) if re.search(pattern, lines[i - 1]))
                     for pattern in markers.values()]
            key = (path, str(first), declaration['symbol'])
            if key in declarations:
                raise ValueError(key)
            declarations[key] = (source['task'], end, sites)
    out = StringIO()
    writer = csv.writer(out, lineterminator='\n')
    writer.writerow(['domain', 'file', 'line', 'symbol', 'end', 'assertion_case', 'guard', *markers])
    for evidence in rows('api_evidence'):
        key = tuple(evidence[k] for k in ['file', 'line', 'symbol'])
        domain, end, sites = declarations.pop(key)
        case = evidence['rust_case'] or evidence['invariant_case']
        guard = 'current_bugs.clearing_notice_cache_with_pending_keys_is_rejected' if key[2] == 'NoticeTable.clearMemoryCache' else ''
        if not case:
            raise ValueError(f'Missing outcome link for {key}')
        writer.writerow([domain, *key, end, case, guard, *sites])
    if declarations:
        raise ValueError('Missing executable declarations')
    return out.getvalue()


def check_inventory():
    if register.read_text() != inventory():
        raise ValueError('Review source outcome inventory changes')


if __name__ == '__main__':
    if sys.argv[1:] == ['--print']:
        print(inventory(), end='')
    else:
        check_inventory()

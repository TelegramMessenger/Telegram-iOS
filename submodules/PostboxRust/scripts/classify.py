import csv
from collections import Counter,defaultdict

reviews = {
'BinarySearch.swift':[(27,27,'control flow','End of an infinite loop whose only exits return directly.'),(51,51,'control flow','End of an infinite loop whose only exits return directly.')],
'Postbox.swift':[(2144,2153,'invalid version','Future schema version triggers a Debug assertion.'),(2168,2178,'no producer','Registered standalone 21 to 22 upgrade returns nil instead of a replacement path.'),(2182,2194,'invalid version','Missing upgrade triggers a Debug assertion.'),(2825,2829,'unused','Private takeNextViewId has no caller.')],
'ChatListTable.swift':[(367,374,'unused','No calls to private topGroupMessageIndex.')],
'ChatListViewState.swift':[(1076,1082,'unused','Debug mapEntry helper has no active caller.'),(1373,1381,'unused','Private ordered entry lookup has no caller.'),(1387,1389,'unused','Private ordered first property is unused.'),(1408,1423,'unused','No calls to this ordered entry update method.')],
'MessageHistoryTable.swift':[(166,179,'unused','Unused private messagesGroupedByPeerId overload.'),(2642,2650,'unused','Unused private extractIntermediateEntryIsMessage.')],
'ItemCacheMetaTable.swift':[(27,48,'unused','Private get and set have no active callers.'),(57,67,'no producer','Only the unused setter inserts an updated collection ID.')],
'ItemCacheTable.swift':[(52,66,'unused','Private access index key helpers have no active caller.')],
'OrderedItemListTable.swift':[(36,48,'unused','Unused index to ID bounds.'),(58,70,'unused','Unused ID to index bounds.')],
'ViewTracker.swift':[(264,265,'no producer','PeerView.reset returns false.')],
'Coding.swift':[(1031,1114,'unused','Private positionOnStringKey and Int16 positionOnKey overloads have no callers.')],
'PostboxUpgrade_14to15.swift':[(11,17,'unused','Migration uses the shared keyValueForChatListPinningIndex instead of this private helper.')],
'PostboxUpgrade_18to19.swift':[(15,22,'unsafe migration','PrivatePeerId conversion is only used for populated history.'),(55,108,'unsafe migration','Advancing the eight-byte key at offsets 8 and 12 violates ValueBoxKey.setInt32 preconditions.')],
'MessageHistoryViewState.swift':[(314,357,'unused','Private month indexing has no caller.'),(431,446,'unused','No calls to this private insertion overload.'),(528,542,'unused','No calls to this mutable entry overload.'),(631,669,'unused','No caller for private anchor distance comparison.')],
'GlobalMessageTagsView.swift':[(250,255,'control flow','The same later boundary must be both less than and greater than the new index.'),(441,474,'unused','The only reference to groupedIndices is in a block comment at line 414.')],
'MediaBox.swift':[(16,28,'unused','Private ResourceDataContext is never created.'),(372,374,'unused','No calls to private pathForId.')],
}
for version in (15,16):
    reviews[f'PostboxUpgrade_{version}to{version+1}.swift']=[(101,204,'unused','Private notification and read-state parsers have no caller in this migration.')]
for operation in ['Encoding','Decoding']:
    reviews[f'AdaptedPostboxSingleValue{operation}Container.swift']=[(1,999,'stub','The parent singleValueContainer factory unconditionally traps, and methods are placeholders.')]

for start,end in [(71,80),(148,148),(167,167),(191,191),(359,569),(676,742),(763,987),(1029,1766)]:
    reviews['Postbox.swift'].append((start,end,'lifetime guard','These missed returns require a released Postbox during a live Transaction. The transaction closure retains it.'))
reviews['ChatListViewState.swift'].extend([
    (314,358,'duplicate repair','Both scans require duplicate keys or entities in a single space. Investigate separate from archive-move trap.'),
    (1759,1777,'debug guard','Duplicate merged indices end with assert(false).')])
reviews['SqliteValueBox.swift']=[
    (28,39,'fault injection','Transaction failure with strict handling enabled terminates the child.'),
    (448,479,'debug guard','Failed writable open can delete the store and always ends in a precondition failure.'),
    (561,614,'race or fault','Database replacement during open or failed fallback. Needs a controlled filesystem or a test seam.'),
    (842,843,'timeout','Opening must remain blocked past the lock diagnostic threshold.'),
    (1879,1880,'unsafe API','Completing the BLOB callback requires a raw destination pointer.'),
    (1899,1902,'unsafe API','Read and write closures require raw buffers.') ]
reviews['MappedFile.swift']=[(40,46,'unsafe API','Mapped range transfer requires raw pointers.')]
reviews['Postbox.swift'] += [(2058,2059,'fixed key length','The initializer requires 32 bytes and receives Data(count: 32).'),(2065,2066,'fault injection','Persisted key readback mismatch.')]
reviews['StoryStatesTable.swift']=[(126,127,'debug guard','The peer key decoder rejects the prefix emitted by the writer.')]
reviews['IpcPipe.swift']=[(4,14,'descriptor dependent','Nested open passes a descriptor as flags. Delivery depends on descriptor allocation.')]
reviews['MessageHistoryMetadataTable.swift']=[(529,530,'incompatible shape','The writer produces 25 bytes and this branch requires 21.')]
reviews['GlobalMessageTagsView.swift'] += [(23,56,'private comparison','Insertion compares the new entry with both boundaries at line 267. Sorting uses indices directly. Check which boundary variants can occur.')]
reviews['MessageHistoryViewState.swift'].append((561,562,'order dependent','Selecting a later candidate requires the earlier index to appear first in dictionary iteration across spaces.'))
reviews['MessageHistoryThreadsTable.swift']=[(426,426,'random selection','The random index must repeat a previously visited position. This changes across runs.')]
def expand(encoded):
    for part in encoded.split():
        endpoints=part.split('-')
        yield from range(int(endpoints[0]),int(endpoints[-1])+1)

def compress(numbers):
    runs=[]
    for n in sorted(numbers):
        if runs and runs[-1][1]+1==n:
            runs[-1][1]=n
        else:
            runs.append([n,n])
    return ' '.join(str(a) if a==b else f'{a}-{b}' for a,b in runs)

annotations={}
with open('resources/reviews.csv') as f:
    for row in csv.DictReader(f):
        for number in expand(row['line_ranges']):
            identity=(row['source'],number)
            if identity in annotations:
                raise ValueError(f'Duplicate review {identity}')
            annotations[identity]=(row['category'],row['evidence'])
counts=Counter()
with open('reports/misses.csv') as source,open('reports/reachability.csv','w') as output:
    writer=csv.writer(output,lineterminator='\n')
    writer.writerow(['task','source','classification','lines','line_ranges','evidence_or_next_check'])
    for row in csv.DictReader(source):
        name=row['source'].split('/')[-1]
        groups=defaultdict(list)
        traps=set(expand(row['unhit_explicit_traps']))
        for number in expand(row['line_ranges']):
            key=('open','Review input, state and build conditions. Reachability is unresolved.')
            for start,end,kind,note in reviews.get(name,[]):
                if start<=number<=end:
                    key=(kind,note)
                    break
            else:
                if number in traps:
                    key=('explicit trap','Direct fatalError, assertionFailure or preconditionFailure in the Debug build.')
            key=annotations.get((row['source'],number),key)
            groups[key].append(number)
        if sum(map(len,groups.values())) != int(row['missed'] or 0):
            raise ValueError(name)
        for (label,note),numbers in groups.items():
            counts[label]+=len(numbers)
            writer.writerow([row['task'],row['source'],label,len(numbers),compress(numbers),note])
print('Missed lines by review status',dict(counts))

def line_set(filename, column):
    result = set()
    with open(filename) as f:
        for row in csv.DictReader(f):
            group = list(expand(row['line_ranges']))
            if len(group) != int(row[column] or 0):
                raise ValueError(f"Incorrect count for {row['source']} in {filename}")
            for number in group:
                identity = (row['source'], number)
                if identity in result:
                    raise ValueError(f"Duplicate line {identity} in {filename}")
                result.add(identity)
    return result

raw = line_set('reports/misses.csv', 'missed')
reviewed = line_set('reports/reachability.csv', 'lines')
if raw != reviewed:
    raise ValueError(f'Line ledger mismatch {sorted(raw ^ reviewed)[:10]}')
with open('reports/coverage.csv') as f:
    summary = {row['source']: int(row['missed_lines'] or 0) for row in csv.DictReader(f)}
if Counter(name for name, _ in reviewed) != Counter({name: size for name, size in summary.items() if size}):
    raise ValueError('Per-source review totals differ from reports/coverage.csv')
print(f'{len(reviewed)} missed lines accounted for exactly once')

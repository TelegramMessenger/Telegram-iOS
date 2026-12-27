import csv
from cases import matrices
from pathlib import Path

domains = [
'coding_matrix coding_boundaries single_checks adapted codec coding codeaudit values codegaps phase3_storage_format',
'storage_matrix database_checks durability encryption queries recovery storage storegaps storeedge sqlnext walnext snapshotnext storeaudit phase1_storage phase2_media_storage_b',
'convert early legacy upgrades phase3_migrations',
'preference_matrix view_checks external maintenance open states txextra postgaps viewgaps refreshgaps corelast openedge opaudit phase3_public_api',
'hole_boundaries hole_matrix anchor holes watchers holegaps interestedge',
'index_checks global index tagextra tags timing taggaps taglast tagaudit rulegaps phase2_index_counters_c',
'unread_matrix counters reindex unread badgegaps countlast countaudit',
'chats folders pages replaychats chatgaps chatlast chataudit phase1_chat_tx',
'queue_matrix queue_boundaries ops queuegaps',
'peer_matrix peer_boundaries drafts identity peers peergaps peerlast peeraudit',
'media_checks content fetch files media mediaextra partial protected purge references retention mediagaps filegaps medialast mediaedge mediaaudit leasenext partialnext fileaudit phase1_media phase2_media_a',
'story_matrix story_boundaries stories storygaps',
'list_matrix list_boundaries cache lists listgaps viewlast',
'message_matrix message_boundaries history_checks groups history holdback messages ranges replay spaces tableextra threads windows historygaps messagegaps threadgaps messagelast historylast valueedge messageaudit historyaudit phase1_hist_mig phase2_history_misc_d',
'collections misc'
]
tasks = {module:f'D{n:02}' for n, names in enumerate(domains,1) for module in names.split()}
with open('resources/corpus.csv') as f:
    rows = list(csv.DictReader(f))
matrix = matrices()
with open('resources/behaviors.csv','w') as f:
    out = csv.writer(f,lineterminator='\n')
    out.writerow(['id','case_ids','primary_task','behavior','rust_source','expectations','status'])
    identities = {'detects_broken_observations'}
    for row in rows:
        if not row['test'] or row['test'] in identities:
            raise ValueError(f"Duplicate or missing behavior ID {row['test']}")
        identities.add(row['test'])
        module, _, name = row['test'].rpartition('.')
        task = tasks[module] if module else 'D01' if row['cases']=='C01' else 'D04'
        source = f'tests/domains/{module}.rs' if module else 'tests/conformance.rs'
        expectations = 'tests/domains/preferences.rs' if row['cases'] == 'P01' else source
        choices = matrix.pop(row['test'], None)
        if not Path(source).is_file() or (not choices and name not in Path(source).read_text()):
            raise ValueError(row['test'])
        description = ' '.join(f'{k}={v}' for k,v in choices.items()) if choices else name.replace('_',' ')
        out.writerow([row['test'],row['cases'],task,description,source,expectations,'passed-swift'])
    if matrix:
        raise ValueError(f'Missing {len(matrix)} generated tests')
    out.writerow(['detects_broken_observations','H01','F04','detects broken observations','tests/conformance.rs','comparator controls','passed-rust'])

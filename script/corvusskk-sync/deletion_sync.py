"""Persistent deletion records with observed-delete restoration, independent of clocks."""
import json
from pathlib import Path
import re

ID = re.compile(r'[A-Za-z0-9_-]{1,120}\Z')
HEADER = '# CorvusSKK WordSync 2\n'


def canonical(candidate):
    """Decode only CorvusSKK's literal concat escaping; never evaluate expressions."""
    match = re.fullmatch(r'\(\s*concat\s+"(.*)"\s*\)', candidate)
    if not match:
        return candidate
    text = re.sub(r'"\s+"', '', match[1])
    result, i = [], 0
    while i < len(text):
        if text[i] != '\\':
            result.append(text[i])
            i += 1
            continue
        i += 1
        if i == len(text):
            break
        if re.match(r'[0-3][0-7]{2}', text[i:i+3]) and len(text[i:i+3]) == 3:
            value = int(text[i:i+3], 8)
            if 32 <= value <= 126:
                result.append(chr(value))
            i += 3
        else:
            char = text[i]
            if char == 's':
                result.append(' ')
            elif char not in 'abtnvfred ':
                result.append(char)
            i += 1
    return ''.join(result)


def encoded(candidate):
    if '/' not in candidate and ';' not in candidate:
        return candidate
    escaped = candidate.replace('\\', '\\\\').replace('"', '\\"').replace('/', '\\057').replace(';', '\\073')
    return '(concat "' + escaped + '")'


def pair(key, token):
    return key, canonical(token.split(';', 1)[0])


def identities(dictionary):
    return {pair(key, token) for section in dictionary for key, entry in section.items()
            for token in entry['candidates']}


def validate(event):
    if event.get('version') != 2 or event.get('kind') not in ('delete', 'restore'):
        raise ValueError('Unsupported word operation')
    if not ID.fullmatch(event.get('id', '')) or not ID.fullmatch(event.get('device', '')):
        raise ValueError('Invalid word operation identity')
    for name in ('key', 'candidate'):
        value = event.get(name)
        if not isinstance(value, str) or not value or any(ord(c) < 32 for c in value):
            raise ValueError('Invalid word operation text')
    if any(c.isspace() for c in event['key']) or event.get('section') not in (0, 1):
        raise ValueError('Invalid word operation reading or section')
    if event['kind'] == 'restore':
        clears = event.get('clears')
        if not isinstance(clears, list) or not clears or any(not isinstance(x, str) or not ID.fullmatch(x) for x in clears):
            raise ValueError('Restoration must identify the observed deletions')
    return event


def journal_events(directory, device):
    path = Path(directory) / 'deletions.log'
    if not path.exists():
        return {}, 0
    events, incomplete = {}, 0
    # The Lua writer only appends complete, END-delimited ASCII records.
    # Sharing this read with the writer avoids blocking typing.
    for raw in path.read_bytes().splitlines(keepends=True):
        if not raw.strip():
            continue
        fields = raw.decode('ascii', errors='strict').strip().split('\t')
        if (not raw.endswith(b'\n') or fields[-1] != 'END'
                or not ((fields[0] == 'D' and len(fields) == 6) or (fields[0] == 'R' and len(fields) == 7))):
            incomplete += 1
            continue
        kind, event_id, key, candidate, section = fields[:5]
        event = {'version': 2, 'id': event_id, 'device': device, 'kind': 'delete' if kind == 'D' else 'restore',
                 'key': bytes.fromhex(key).decode('utf-8'),
                 'candidate': bytes.fromhex(candidate).decode('utf-8'), 'section': int(section)}
        if kind == 'R':
            event['clears'] = fields[5].split(',')
        validate(event)
        if event_id in events and events[event_id] != event:
            raise ValueError('Conflicting deletion journal identity')
        events[event_id] = event
    return events, incomplete


def effects(events):
    deletes, cleared = {}, {}
    for event in events.values():
        identity = (event['key'], event['candidate'])
        if event['kind'] == 'delete':
            deletes.setdefault(identity, set()).add(event['id'])
        else:
            cleared.setdefault(identity, set()).update(event['clears'])
    return {identity: ids - cleared.get(identity, set()) for identity, ids in deletes.items()
            if ids - cleared.get(identity, set())}


def filter_dictionary(dictionary, blocked):
    result = [{}, {}]
    for section in (0, 1):
        for key, entry in dictionary[section].items():
            candidates = [token for token in entry['candidates'] if pair(key, token) not in blocked]
            if not candidates:
                continue
            blocks = {}
            for okuri, tokens in entry['blocks'].items():
                kept = [token for token in tokens if pair(key, token) not in blocked]
                if kept:
                    blocks[okuri] = kept
            result[section][key] = {'candidates': candidates, 'blocks': blocks}
    return result


def restored_dictionary(events, blocked):
    result = [{}, {}]
    for event_id in sorted(events):
        event = events[event_id]
        identity = (event['key'], event['candidate'])
        if event['kind'] != 'restore' or identity in blocked:
            continue
        entry = result[event['section']].setdefault(event['key'], {'candidates': [], 'blocks': {}})
        token = encoded(event['candidate'])
        if token not in entry['candidates']:
            entry['candidates'].append(token)
    return result


def save_event(directory, event):
    import corvus_sync as c
    validate(event)
    path = Path(directory) / (event['id'] + '.json')
    if path.exists():
        if json.loads(c.read_stable(path)) != event:
            raise ValueError('An immutable word operation was changed')
        return
    c.atomic_write(path, (json.dumps(event, ensure_ascii=True, sort_keys=True) + '\n').encode())


def reconcile(directory, shared, device):
    import corvus_sync as c
    directory, shared = Path(directory), Path(shared)
    cache = directory/'operations-cache'
    cache.mkdir(exist_ok=True)
    events, incomplete = journal_events(directory, device)
    paths = list(cache.glob('*.json'))
    paths += list((shared/'machines').glob('*/events/*.json'))
    for path in sorted(paths):
        event = validate(json.loads(c.read_stable(path)))
        if event['id'] in events and events[event['id']] != event:
            raise ValueError('Conflicting immutable word operations')
        events[event['id']] = event
    for event in events.values():
        save_event(cache, event)
        if event['device'] == device:
            save_event(shared/'machines'/device/'events', event)
    # Plain data, not executable Lua. Include acknowledgements with their identity.
    rows = [HEADER.rstrip('\n')]
    for event_id in sorted(events):
        event = events[event_id]
        key = event['key'].encode().hex()
        candidate = event['candidate'].encode().hex()
        if event['kind'] == 'delete':
            rows.append(f"D\t{event_id}\t{key}\t{candidate}\t{event['section']}")
        else:
            rows.append(f"R\t{event_id}")
            for deletion in sorted(set(event['clears'])):
                rows.append(f"A\t{deletion}\t{key}\t{candidate}")
    c.atomic_write(directory/'effective-operations.tsv', ('\n'.join(rows)+'\n').encode('ascii'))
    return events, effects(events), incomplete


def install_hook(config_path):
    """Prepare a wrapper around the user's existing Lua; caller restarts the manager."""
    import corvus_sync as c
    import os
    config_path = Path(config_path)
    config = json.loads(config_path.read_text('utf-8-sig'))
    directory = config_path.parent
    local = Path(config['local'])
    init = local/'init.lua'
    marker = '-- CorvusSKK WordSync managed hook v2\n'
    if init.exists() and not c.read_stable(init).decode('utf-8-sig').startswith(marker):
        previous = local/'init.before-word-sync.lua'
        if previous.exists():
            raise ValueError('An unmanaged init.lua and its backup both exist; inspect them first')
        c.atomic_write(previous, c.read_stable(init))
    previous = local/'init.before-word-sync.lua'
    base = previous if previous.exists() else Path(os.environ['WINDIR'])/'IME'/'IMCRVSKK'/'init.lua'
    if not base.is_file():
        raise FileNotFoundError('The original CorvusSKK Lua script is missing')
    reconcile(directory, Path(config['shared']), config['machine_id'])
    def quoted(value):
        # Lua string literals support decimal byte escapes; ASCII output handles all paths.
        return '"' + ''.join('\\%03d' % b for b in str(value).replace('\\','/').encode()) + '"'
    wrapper = marker + 'dofile(' + quoted(base) + ')\n'
    wrapper += 'CORVUS_SYNC_DIRECTORY = ' + quoted(directory) + '\n'
    wrapper += 'CORVUS_SYNC_DEVICE = ' + quoted(config['machine_id']) + '\n'
    wrapper += 'dofile(' + quoted(directory/'SyncHook.lua') + ')\n'
    changed = c.atomic_write(init, wrapper.encode('ascii'))
    return {'hook_updated': changed, 'init': str(init)}

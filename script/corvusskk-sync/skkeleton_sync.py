"""Local skkeleton working dictionary and a distinct Corvus WordSync v2 peer."""
import argparse
import fcntl
import json
import os
from pathlib import Path
import re
import shutil
import tempfile
import time
import uuid

import corvus_sync as c
import deletion_sync as d

HERE = Path(__file__).resolve().parent
ROOT = Path.home() / '.local/share/skkeleton-sync'
SOURCE = Path.home() / '.cache/dpp/repos/github.com/vim-skk/skkeleton/denops/skkeleton'
USER = Path.home() / '.skk/user_dict/skk-jisyo_skkeleton.utf8'
EMPTY = ('\n'.join(c.HEADERS) + '\n').encode()


def parse_user(data):
    text = data.decode('utf-8-sig')
    if not text.endswith('\n'):
        raise ValueError('Incomplete skkeleton dictionary')
    # A purge can leave a key with no candidates. Never infer deletions from it.
    lines = [line for line in text.splitlines() if not re.fullmatch(r'\S+ //', line)]
    return c.parse('\n'.join(lines).encode())


def prepare_runtime(root, source):
    """Install hooks in a private copy. Do not edit dpp's managed checkout."""
    changes = {
        'candidate.ts': [
            ('const candidateStrip = candidate?.replace(/;.*/, "");',
             'const candidateStrip = sync.literal(candidate ?? "");'),
        ],
        'dictionary.ts': [
            ('return Array.from(merged);', 'return sync.lookup(type, word, Array.from(merged));'),
            ('return Array.from(collector.entries())', 'sync.complete(collector, prefix, feed);\n    return Array.from(collector.entries())'),
            ('this.#userDictionary.purgeCandidate(type, word, candidate);',
             'sync.purge(type, word, candidate);\n    this.#userDictionary.purgeCandidate(type, word, candidate);'),
        ],
        'function/dictionary.ts': [
            ('const input = await fn.input', 'const restore = sync.registration(state.mode, state.word);\n    const input = await fn.input'),
            ('state.candidates = [input];', 'restore(input);\n    state.candidates = [input];'),
        ],
    }
    if not (source / 'main.ts').is_file():
        raise ValueError('Install skkeleton with :DppInstall first')
    with tempfile.TemporaryDirectory(dir=root) as tmp:
        plugin = Path(tmp) / 'runtime/denops/skkeleton'
        shutil.copytree(source, plugin)
        shutil.copyfile(HERE / 'word_sync.ts', plugin / 'word_sync.ts')
        for name, replacements in changes.items():
            path = plugin / name
            text = path.read_text()
            for before, after in replacements:
                if text.count(before) != 1:
                    raise ValueError(f'Unsupported skkeleton version in {name}')
                text = text.replace(before, after)
            prefix = '../' if '/' in name else './'
            path.write_text(f'import * as sync from "{prefix}word_sync.ts";\n' + text)
        previous = Path(tmp) / 'previous'
        runtime = root / 'runtime'
        if runtime.exists():
            runtime.rename(previous)
        try:
            (Path(tmp) / 'runtime').rename(runtime)
        except Exception:
            if previous.exists():
                previous.rename(runtime)
            raise


def setup(root, user, shared, source):
    if not (shared / 'machines').is_dir():
        raise ValueError('Use an existing CorvusSKK WordSync folder containing machines/')
    config = root / 'config.json'
    if config.exists():
        if Path(json.loads(config.read_text())['shared']) != shared:
            raise ValueError('Refusing to change the existing sharing location')
        prepare_runtime(root, source)
        return
    # A broken cloud link must not be treated as an empty new dictionary.
    data = user.read_bytes() if user.exists() or user.is_symlink() else EMPTY
    parse_user(data)
    prepare_runtime(root, source)
    user.parent.mkdir(parents=True, exist_ok=True)
    c.atomic_write(root / 'initial.utf8', data)
    if user.is_symlink():
        c.atomic_write(root / 'previous-link.txt', os.readlink(user).encode())
        if user.read_bytes() != data:
            raise ValueError('Dictionary changed during migration')
        # Replace only the symlink, even if the target already has identical bytes.
        with tempfile.TemporaryDirectory(dir=user.parent) as tmp:
            staged = Path(tmp) / user.name
            staged.write_bytes(data)
            staged.replace(user)
    elif not user.exists():
        c.atomic_write(user, data)
    settings = {'device': 'skkeleton-' + uuid.uuid4().hex, 'shared': str(shared)}
    c.atomic_write(config, json.dumps(settings).encode())


def sync(root, user):
    config = json.loads((root / 'config.json').read_text())
    device = config['device']
    shared = Path(config['shared'])
    if not d.ID.fullmatch(device) or not (shared / 'machines').is_dir():
        raise ValueError('Missing WordSync share or invalid device')
    if user.is_symlink() or not user.is_file():
        raise ValueError('Expected a local skkeleton dictionary')
    raw = user.read_bytes()
    own = parse_user(raw)
    snapshot = shared / 'machines' / device / 'userdict.txt'
    last = root / 'last-published.txt'
    events, blocked, incomplete = d.reconcile(root, shared, device)
    if incomplete:
        raise ValueError('Incomplete WordSync operation')
    if last.exists():
        before = d.identities(c.parse(last.read_bytes()))
        after = d.identities(own)
        if len(after) < len(before) / 2 and (before - after) - blocked.keys():
            raise ValueError('Unexpected loss of dictionary entries')
    peers = [c.parse(path.read_bytes()) for path in sorted((shared / 'machines').glob('*/userdict*.txt'))
             if path.parent.name != device]
    incoming = c.merge(d.restored_dictionary(events, blocked), *peers)
    # Only data goes to the editor. No Lua, Vimscript or SKK expressions run.
    words = [{key: list(dict.fromkeys(d.encoded(d.pair(key, token)[1]) for token in entry['candidates']))
              for key, entry in section.items()} for section in incoming]
    cache = {
        'words': words,
        'blocked': [[k, d.encoded(v), sorted(ids)] for (k, v), ids in sorted(blocked.items())],
        'seen': [eid for eid, event in events.items() if event['device'] == device],
    }
    if user.read_bytes() != raw:
        raise ValueError('Dictionary changed during sync; retry later')
    published = c.serialize(d.filter_dictionary(own, blocked))
    if c.parse(published) != d.filter_dictionary(own, blocked):
        raise ValueError('WordSync export did not round-trip')
    c.atomic_write(snapshot, published)
    c.atomic_write(snapshot.parent / 'protocol.json', b'{"version":2,"deletion_operations":true}\n')
    c.atomic_write(last, published)
    c.atomic_write(root / 'incoming.json', json.dumps(cache, ensure_ascii=False).encode())
    result = dict(time=int(time.time()), peers=len(peers), blocked=len(blocked), **c.counts(own))
    c.atomic_write(root / 'status.json', json.dumps(result).encode())
    return result


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--install', type=Path, metavar='ONEDRIVE_CORVUSSKK')
    parser.add_argument('--refresh-runtime', action='store_true')
    args = parser.parse_args()
    os.umask(0o077)
    ROOT.mkdir(parents=True, exist_ok=True)
    with (ROOT / 'lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if args.install:
            setup(ROOT, USER, args.install.resolve(), SOURCE)
        elif args.refresh_runtime:
            prepare_runtime(ROOT, SOURCE)
        print(json.dumps(sync(ROOT, USER)))

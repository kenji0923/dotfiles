"""CorvusSKK word sharing: local working dictionaries and one writer per snapshot.

Standard library only. Normal sync never writes userdict.txt.
Parser and ordering follow CorvusSKK common/parseskkdic.cpp and DlgDicMake.cpp.
"""
from __future__ import annotations
import argparse
import ctypes
from ctypes import wintypes
import hashlib
import json
import os
from pathlib import Path
import re
import time
import uuid

RECOVERY_VERSION = 2

HEADERS = (';; okuri-ari entries.', ';; okuri-nasi entries.')
BLOCK = re.compile(r'\[([^\[\]/]+)(/[^\[\]]+?/)\]/')


def merge_entry(target, source):
    # Preserve exact annotations and escaped expressions without evaluating them.
    known = set(target['candidates'])
    for candidate in source['candidates']:
        if candidate not in known:
            target['candidates'].append(candidate)
            known.add(candidate)
    for okuri, candidates in source['blocks'].items():
        dest = target['blocks'].setdefault(okuri, [])
        known = set(dest)
        for candidate in candidates:
            if candidate not in known:
                dest.append(candidate)
                known.add(candidate)


def parse(data: bytes):
    text = data.decode('utf-16' if data.startswith((b'\xff\xfe', b'\xfe\xff')) else 'utf-8-sig')
    result, section, headers = [{}, {}], None, set()
    for number, line in enumerate(text.splitlines(), 1):
        if line in HEADERS:
            section = HEADERS.index(line)
            headers.add(section)
            continue
        if not line or line.startswith(';'):
            continue
        match = re.fullmatch(r'([^\s]+) +(/.*?/)', line)
        if section is None or not match or '\x00' in line:
            raise ValueError(f'Invalid dictionary line {number}')
        key, body = match.groups()
        blocks = {}
        if section == 0:
            for block in BLOCK.finditer(body):
                blocks.setdefault(block[1], []).extend(block[2][1:-1].split('/'))
            body = BLOCK.sub('', body)
        tokens = body[1:-1].split('/')
        if not tokens or any(not token for token in tokens):
            raise ValueError(f'Empty candidate on line {number}')
        entry = result[section].setdefault(key, {'candidates': [], 'blocks': {}})
        merge_entry(entry, {'candidates': tokens, 'blocks': blocks})
    if headers != {0, 1}:
        raise ValueError('Both dictionary section headers are required')
    return result


def merge(*dictionaries):
    result = [{}, {}]
    for dictionary in dictionaries:
        for section in (0, 1):
            for key, entry in dictionary[section].items():
                dest = result[section].setdefault(key, {'candidates': [], 'blocks': {}})
                merge_entry(dest, entry)
    return result


def serialize(dictionary, compiled=False):
    lines = []
    for section in (0, 1):
        lines.append(HEADERS[section])
        keys = dictionary[section]
        if compiled:
            keys = sorted(keys, key=lambda s: s.encode('utf-16-be'), reverse=section == 0)
        for key in keys:
            entry = dictionary[section][key]
            body = '/' + '/'.join(entry['candidates']) + '/'
            if not compiled:
                for okuri, candidates in entry['blocks'].items():
                    body += '[' + okuri + '/' + '/'.join(candidates) + '/]/'
            lines.append(key + ' ' + body)
    return b'\xff\xfe' + ('\r\n'.join(lines) + '\r\n').encode('utf-16-le')


def counts(dictionary):
    return {'headwords': sum(map(len, dictionary)),
            'candidates': sum(len(e['candidates']) for s in dictionary for e in s.values())}


def digest(data):
    return hashlib.sha256(data).hexdigest()


def read_stable(path):
    """Deny writers while reading CorvusSKK's truncate-and-write dictionary."""
    path = Path(path)
    if os.name != 'nt':
        return path.read_bytes()
    import msvcrt
    kernel = ctypes.WinDLL('kernel32', use_last_error=True)
    kernel.CreateFileW.argtypes = [wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD,
                                  ctypes.c_void_p, wintypes.DWORD, wintypes.DWORD, wintypes.HANDLE]
    kernel.CreateFileW.restype = wintypes.HANDLE
    for _ in range(30):
        handle = kernel.CreateFileW(str(path), 0x80000000, 1, None, 3, 0x80, None)
        if handle != ctypes.c_void_p(-1).value:
            with os.fdopen(msvcrt.open_osfhandle(handle, os.O_RDONLY | os.O_BINARY), 'rb') as stream:
                return stream.read()
        error = ctypes.get_last_error()
        if error not in (5, 32, 33):
            raise ctypes.WinError(error)
        time.sleep(0.1)
    raise OSError(f'File remains busy: {path.name}')


def atomic_write(path, data):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists() and read_stable(path) == data:
        return False
    temporary = path.with_name('.' + path.name + '.' + uuid.uuid4().hex + '.tmp')
    try:
        with temporary.open('xb') as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        for attempt in range(30):
            try:
                os.replace(temporary, path)
                return True
            except PermissionError:
                if attempt == 29:
                    raise
                time.sleep(0.1)
    finally:
        temporary.unlink(missing_ok=True)


INSTALLER_REVISION = 3
INSTALLATION_FILES = ('corvus_sync.py', 'deletion_sync.py', 'SyncHook.lua', 'Sync.ps1', 'Sync.pyw')


def current_package_identity():
    """ERROR_NO_PACKAGE (15700) identifies an ordinary, non-virtualized process."""
    length = ctypes.c_uint32()
    return ctypes.windll.kernel32.GetCurrentPackageFullName(ctypes.byref(length), None)


def installation_preflight(directory=None):
    """Read-only checks, invoked as a script instead of fragile PowerShell -c text."""
    import sys
    if sys.version_info < (3, 10):
        raise ValueError('Python 3.10 or later is required.')
    if os.name != 'nt':
        raise ValueError('The CorvusSKK installer requires Windows.')
    if current_package_identity() != 15700:
        raise ValueError('Run this installer from ordinary Windows PowerShell, '
                         'outside a packaged application (AppData would be redirected).')
    directory = Path(directory) if directory is not None else Path(__file__).parent
    for name in INSTALLATION_FILES:
        path = directory / name
        if not path.is_file() or not path.stat().st_size:
            raise ValueError(f'Installer file is missing or empty: {name}. '
                             'Wait for OneDrive to finish synchronizing and retry.')
        if path.suffix in ('.py', '.pyw'):
            compile(read_stable(path), str(path), 'exec')
    return {'ok': True, 'installer_revision': INSTALLER_REVISION,
            'recovery_version': RECOVERY_VERSION, 'python': sys.version.split()[0]}


def recover(source, output):
    """Merge valid snapshots, preserving rejected history without relaxing live parsing."""
    source, output = Path(source), Path(output)
    files = sorted((p for p in source.glob('userdict*')
                    if p.is_file() and p.resolve() != output.resolve()),
                   key=lambda p: p.stat().st_mtime, reverse=True)
    current = source / 'userdict.txt'
    if current in files:
        files.remove(current)
        files.insert(0, current)
    unique, parsed, ignored, rejected = set(), [], [], []
    for path in files:
        data = read_stable(path)
        empty_or_zero = not data or not data.strip(b'\x00')
        fingerprint = digest(data)
        try:
            if empty_or_zero:
                raise ValueError('Empty or entirely zero-filled file')
            dictionary = parse(data)
        except ValueError as error:
            # A damaged historical copy need not block recovery from valid files.
            # Never silently discard the current dictionary's newest registrations.
            if path == current:
                raise ValueError(f'{path.name}: current dictionary is invalid; '
                                 f'original files remain in place: {error}') from error
            preserved = output.with_name(output.name + '.rejected') / fingerprint / path.name
            atomic_write(preserved, data)
            rejected.append({'file': path.name, 'bytes': len(data), 'sha256': fingerprint,
                             'reason': str(error), 'preserved_copy': str(preserved.absolute())})
            if empty_or_zero:
                ignored.append(path.name)
            continue
        if fingerprint not in unique:
            parsed.append(dictionary)
            unique.add(fingerprint)
    report_path = output.with_name(output.name + '.report.json')
    report = {'recovery_version': RECOVERY_VERSION, 'source_files': len(files),
              'unique_sources': len(unique), 'empty_or_zero_files': ignored,
              'rejected_files': rejected, 'report_file': str(report_path.absolute())}
    if not parsed:
        report['ok'] = False
        atomic_write(report_path, (json.dumps(report, ensure_ascii=True, indent=2) + '\n').encode())
        raise ValueError('No valid recovery sources; original files remain in place. '
                         f'Report: {report_path}')
    result = merge(*parsed)
    data = serialize(result)
    if parse(data) != result:
        raise ValueError('Recovered dictionary verification failed')
    report.update(ok=True, **counts(result))
    # Write the audit trail before publishing a usable recovery result.
    atomic_write(report_path, (json.dumps(report, ensure_ascii=True, indent=2) + '\n').encode())
    atomic_write(output, data)
    return report


def sync(config_path):
    import deletion_sync as deletion
    config_path = Path(config_path)
    directory = config_path.parent
    config = json.loads(config_path.read_text(encoding='utf-8-sig'))
    local, shared = Path(config['local']), Path(config['shared'])
    if local.is_symlink() or local.resolve() != local.absolute():
        raise ValueError('Working dictionary must be a real local directory')
    if not shared.is_dir():
        raise FileNotFoundError('Shared directory is unavailable')
    state_path = directory / 'state.json'
    state = json.loads(state_path.read_text('utf-8')) if state_path.exists() else {}
    events, blocked, incomplete = deletion.reconcile(directory, shared, config['machine_id'])
    own_data = read_stable(local / 'userdict.txt')
    own = parse(own_data)
    own_size = counts(own)['headwords']
    previous_path = directory / 'last-local-userdict.txt'
    if state.get('own_headwords', 0) > 100 and own_size < state['own_headwords'] * 0.5:
        disappeared = (deletion.identities(parse(read_stable(previous_path))) - deletion.identities(own)) if previous_path.exists() else set()
        if not disappeared or not disappeared.issubset(blocked):
            raise ValueError('Dictionary shrank by more than half without matching deletion records')
    own_folder = shared / 'machines' / config['machine_id']
    filtered_own = deletion.filter_dictionary(own, blocked)
    published = atomic_write(own_folder / 'userdict.txt', own_data if filtered_own == own else serialize(filtered_own))
    init = local / 'init.lua'
    installed_hook = init.exists() and read_stable(init).decode('utf-8-sig').startswith('-- CorvusSKK WordSync managed hook v2\n')
    if installed_hook:
        atomic_write(own_folder / 'protocol.json', b'{"version":2,"deletion_operations":true}\n')
    peers = []
    legacy_peers = set()
    for path in sorted((shared / 'machines').glob('*/userdict*.txt')):
        if path.parent.name == config['machine_id']:
            continue
        peers.append((path, read_stable(path)))
        protocol = path.parent / 'protocol.json'
        if not protocol.exists() or json.loads(read_stable(protocol)).get('version', 0) < 2:
            legacy_peers.add(path.parent.name)
    compiled_path = local / 'skkdict.txt'
    baseline_path = directory / 'base-skkdict.txt'
    baseline = read_stable(baseline_path)
    current = read_stable(compiled_path)
    if state.get('compiled_hash') and digest(current) != state['compiled_hash']:
        parse(current)
        baseline = current
        atomic_write(baseline_path, baseline)
    signature = digest(baseline + b''.join(str(p).encode() + data for p, data in peers)
                       + read_stable(directory / 'effective-operations.tsv'))
    updated = False
    if signature != state.get('inputs_hash') or digest(current) != state.get('compiled_hash'):
        combined = merge(deletion.restored_dictionary(events, blocked),
                         *(parse(data) for _, data in peers), parse(baseline))
        combined = deletion.filter_dictionary(combined, blocked)
        generated = serialize(combined, compiled=True)
        if counts(parse(generated)) != counts(combined):
            raise ValueError('Generated dictionary verification failed')
        updated = atomic_write(compiled_path, generated)
        current = generated
    state.update(own_headwords=own_size, compiled_hash=digest(current), inputs_hash=signature, protocol=2)
    atomic_write(previous_path, own_data)
    atomic_write(state_path, (json.dumps(state, indent=2) + '\n').encode())
    return {'published': published, 'compiled_updated': updated, 'peer_files': len(peers),
            'protocol': 2, 'hook_installed': installed_hook, 'deleted_candidates': len(blocked),
            'operation_count': len(events), 'incomplete_journal_records': incomplete,
            'legacy_peer_count': len(legacy_peers), **counts(own)}



def manager_command(command, argument=''):
    """Maintenance only; commands/framing from CorvusSKK 3.2.3 Server.cpp."""
    pipes = [p for p in os.listdir('\\\\.\\pipe\\')
             if re.fullmatch(r'corvusskk-[0-9a-f-]{36}', p)]
    if len(pipes) != 1:
        raise ValueError(f'Expected one CorvusSKK manager, found {len(pipes)}')
    kernel = ctypes.WinDLL('kernel32', use_last_error=True)
    kernel.CallNamedPipeW.argtypes = [wintypes.LPCWSTR, ctypes.c_void_p, wintypes.DWORD,
                                     ctypes.c_void_p, wintypes.DWORD,
                                     ctypes.POINTER(wintypes.DWORD), wintypes.DWORD]
    kernel.CallNamedPipeW.restype = wintypes.BOOL
    request = (command + '\n' + argument + '\x00').encode('utf-16-le')
    incoming = ctypes.create_string_buffer(1024 * 1024)
    outgoing = ctypes.create_string_buffer(request)
    received = wintypes.DWORD()
    ok = kernel.CallNamedPipeW('\\\\.\\pipe\\' + pipes[0], outgoing, len(request),
                               incoming, len(incoming), ctypes.byref(received), 5000)
    if not ok:
        raise ctypes.WinError(ctypes.get_last_error())
    answer = incoming.raw[:received.value].decode('utf-16-le').rstrip('\x00')
    if not answer.startswith('T\n'):
        raise ValueError('Manager rejected the request')
    return answer


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='action', required=True)
    commands.add_parser('preflight')
    recovery = commands.add_parser('recover')
    recovery.add_argument('source')
    recovery.add_argument('output')
    synchronizer = commands.add_parser('sync')
    synchronizer.add_argument('config')
    hook = commands.add_parser('install-hook')
    hook.add_argument('config')
    manager = commands.add_parser('manager')
    manager.add_argument('command', choices=['R', 'X'])
    args = parser.parse_args()
    if args.action == 'preflight':
        result = installation_preflight()
    elif args.action == 'recover':
        result = recover(args.source, args.output)
    elif args.action == 'sync':
        result = sync(args.config)
    elif args.action == 'install-hook':
        import deletion_sync
        result = deletion_sync.install_hook(args.config)
    else:
        result = {'reply': manager_command(args.command).strip()}
    print(json.dumps(result, ensure_ascii=True))


if __name__ == '__main__':
    main()

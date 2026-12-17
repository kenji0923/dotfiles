import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

import corvus_sync as c
import deletion_sync as d
from test_corvus_sync import sample


def event(name, kind='delete', clears=None, key='よみ', candidate='語', device='a'):
    value = dict(version=2, id=name, device=device, kind=kind, key=key, candidate=candidate, section=1)
    if kind == 'restore':
        value['clears'] = clears
    return value


class OperationTests(unittest.TestCase):
    def test_causal_order_and_concurrent_delete(self):
        delete = event('d1')
        restore = event('r1', 'restore', ['d1'])
        later = event('d2')
        # Reordering delivery, wall clocks, and stale snapshots do not affect the result.
        for events in ([delete, restore], [restore, delete]):
            self.assertEqual(d.effects({e['id']:e for e in events}), {})
        events = {e['id']:e for e in (restore, later, delete)}
        self.assertEqual(d.effects(events), {('よみ','語'):{'d2'}})
        events['r2'] = event('r2','restore',['d1','d2'])
        self.assertEqual(d.effects(events), {})

    def test_two_machines_stale_copies_cache_restore_and_new_delete(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            shared = root/'shared'
            shared.mkdir()
            configs = []
            for device in ('a','b'):
                runtime = root/device
                local = runtime/'local'
                local.mkdir(parents=True)
                original = sample(nasi='よみ /語;注/別語/\n')
                (local/'userdict.txt').write_bytes(original)
                (local/'skkdict.txt').write_bytes(original)
                (runtime/'base-skkdict.txt').write_bytes(original)
                config = runtime/'config.json'
                config.write_text(json.dumps(dict(local=str(local),shared=str(shared),machine_id=device)))
                configs.append(config)
                c.sync(config)
            d.save_event(shared/'machines'/'a'/'events', event('d1'))
            for config in configs:
                result = c.sync(config)
                self.assertEqual(result['deleted_candidates'],1)
                local = config.parent/'local'
                self.assertIn('語;注', c.parse((local/'userdict.txt').read_bytes())[1]['よみ']['candidates'])
                self.assertEqual(c.parse((local/'skkdict.txt').read_bytes())[1]['よみ']['candidates'], ['別語'])
                self.assertEqual(c.parse((shared/'machines'/config.parent.name/'userdict.txt').read_bytes())[1]['よみ']['candidates'], ['別語'])
            # Disappearing OneDrive event must not forget a deletion already received.
            (shared/'machines'/'a'/'events'/'d1.json').unlink()
            self.assertEqual(c.sync(configs[1])['deleted_candidates'],1)
            # Restoration is self-contained even when all snapshots have lost the word.
            for config in configs:
                (config.parent/'local'/'userdict.txt').write_bytes(sample(nasi='よみ /別語/\n'))
            d.save_event(shared/'machines'/'b'/'events', event('r1','restore',['d1'],device='b'))
            for config in configs:
                self.assertEqual(c.sync(config)['deleted_candidates'],0)
                self.assertIn('語',c.parse((config.parent/'local'/'skkdict.txt').read_bytes())[1]['よみ']['candidates'])
            d.save_event(shared/'machines'/'a'/'events', event('d2'))
            for config in configs:
                self.assertEqual(c.sync(config)['deleted_candidates'],1)
                self.assertNotIn('語', c.parse((config.parent/'local'/'skkdict.txt').read_bytes())[1]['よみ']['candidates'])

    def test_annotation_escapes_and_okuri_blocks(self):
        data = c.parse(sample(ari='おくr /送;注/贈/[る/送/贈/]/\n',
                              nasi='よみ /(concat "a\\057b\\073c");注/残/\n'))
        blocked = {('おくr','送'): {'d1'}, ('よみ','a/b;c'): {'d2'}}
        result = d.filter_dictionary(data,blocked)
        self.assertEqual(result[0]['おくr']['blocks'], {'る':['贈']})
        self.assertEqual(result[1]['よみ']['candidates'], ['残'])
        self.assertEqual(d.canonical(d.encoded('a/b;c\\"')), 'a/b;c\\"')

    def test_journal_partial_tail_and_immutable_identity(self):
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp)
            key,word='よみ'.encode().hex(),'語'.encode().hex()
            (root/'deletions.log').write_bytes(
                f'\nD\ta-1\t{key}\t{word}\t1\tEND\n\nR\ta-2\t{key}\t{word}\t1\ta-1\tEND\nD\tpartial'.encode())
            events,incomplete=d.journal_events(root,'a')
            self.assertEqual(len(events),2)
            self.assertEqual(incomplete,1)
            self.assertEqual(d.effects(events),{})
            d.save_event(root,event('d1'))
            with self.assertRaises(ValueError):
                d.save_event(root,event('d1',candidate='異なる語'))

    def test_mass_deletion_requires_matching_operations(self):
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp)
            local=root/'local'
            shared=root/'shared'
            local.mkdir(); shared.mkdir()
            original=sample(nasi=''.join(f'key{i} /word{i}/\n' for i in range(110)))
            for path in (local/'userdict.txt',local/'skkdict.txt',root/'base-skkdict.txt'):
                path.write_bytes(original)
            config=root/'config.json'
            config.write_text(json.dumps(dict(local=str(local),shared=str(shared),machine_id='a')))
            c.sync(config)
            (local/'userdict.txt').write_bytes(sample())
            with self.assertRaises(ValueError):
                c.sync(config)
            for i in range(110):
                d.save_event(shared/'machines'/'a'/'events',event(f'd{i}',key=f'key{i}',candidate=f'word{i}'))
            self.assertEqual(c.sync(config)['headwords'],0)

    def test_lua_native_callbacks(self):
        executable = Path(os.environ.get('WINDIR','C:/Windows'))/'System32/IME/IMCRVSKK/lua.exe'
        if not executable.exists():
            found=shutil.which('lua')
            if not found:
                self.skipTest('Lua is not installed')
            executable=Path(found)
        here=Path(__file__).parent
        with tempfile.TemporaryDirectory() as temp:
            result=subprocess.run([str(executable),str(here/'test_hook.lua'),temp,str(here/'SyncHook.lua')],
                                  capture_output=True,text=True,encoding='utf-8')
            self.assertEqual(result.returncode,0,result.stdout+result.stderr)
            events,_=d.journal_events(Path(temp),'test')
            self.assertTrue(any(e['kind']=='restore' for e in events.values()))


if __name__ == '__main__':
    unittest.main()

"""A local, synthetic WordSync share. Never use the real user dictionary."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

import corvus_sync as c
import deletion_sync as d
if os.name == 'posix':
    import skkeleton_sync as sk


@unittest.skipUnless(os.name == 'posix', 'WSL only')
class SkkeletonTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = root = Path(temp.name)
        self.shared = root / 'share'
        self.peer = self.shared / 'machines/windows/userdict.txt'
        self.peer.parent.mkdir(parents=True)
        self.peer.write_bytes(c.serialize(c.parse(sk.EMPTY + 'よみ /共有;注釈/\n'.encode())))
        self.user = root / 'local.utf8'
        self.user.write_bytes(sk.EMPTY + 'くう //\nじぶん /自分/\n'.encode())
        (root / 'config.json').write_text(json.dumps({'device': 'wsl', 'shared': str(self.shared)}))

    def test_exchange_and_invalid_input(self):
        result = sk.sync(self.root, self.user)
        self.assertEqual(result['headwords'], 1)
        self.assertEqual(result['blocked'], 0)
        own = self.shared / 'machines/wsl/userdict.txt'
        before = own.read_bytes()
        self.assertEqual(c.parse(before)[1]['じぶん']['candidates'], ['自分'])
        self.assertNotIn('よみ', c.parse(before)[1])
        self.assertIn('共有', (self.root / 'incoming.json').read_text())
        self.assertIn('くう //', self.user.read_text())
        self.user.write_bytes(sk.EMPTY + b'partial')
        with self.assertRaises(ValueError):
            sk.sync(self.root, self.user)
        self.assertEqual(before, own.read_bytes())

    @unittest.skipUnless(shutil.which('deno'), 'Deno required')
    def test_operations(self):
        sk.sync(self.root, self.user)
        target = self.root / 'runtime/denops/skkeleton'
        target.mkdir(parents=True)
        shutil.copy(sk.HERE / 'word_sync.ts', target)
        def run(js):
            subprocess.run(['deno', 'eval', '--no-lock',
                            'import * as s from "./word_sync.ts";' + js], cwd=target, check=True)
        run("""
            const check = () => s.lookup("okurinasi","よみ",["共有;注記"]);
            if (!check().length) throw Error("missing");
            s.purge("okurinasi","よみ","共有;注記");
            if (check().length) throw Error("purge");
            s.registration("okurinasi","よみ")("共有");
            if (!check().length) throw Error("restore");
            s.purge("okurinasi","よみ","共有");
        """)
        self.assertEqual(sk.sync(self.root, self.user)['blocked'], 1)
        events = list((self.shared / 'machines/wsl/events').glob('*.json'))
        self.assertEqual(len(events), 3)
        active = d.effects({p.stem: json.loads(p.read_bytes()) for p in events})
        d.save_event(self.peer.parent / 'events', {
            'kind': 'restore', 'id': 'remote', 'device': 'windows', 'version': 2,
            'key': 'よみ', 'candidate': '共有', 'section': 1,
            'clears': list(active[('よみ', '共有')]),
        })
        self.assertEqual(sk.sync(self.root, self.user)['blocked'], 0)
        run('if(!s.lookup("okurinasi","よみ",[]).length) throw Error("remote restore")')

    def test_round_trip_with_corvus(self):
        win = self.root / 'corvus'
        win.mkdir()
        local = win / 'local'
        local.mkdir()
        (local / 'userdict.txt').write_bytes(self.peer.read_bytes())
        (local / 'skkdict.txt').write_bytes(sk.EMPTY)
        (win / 'base-skkdict.txt').write_bytes(sk.EMPTY)
        config = win / 'config.json'
        config.write_text(json.dumps({'machine_id': 'windows', 'local': str(local),
                                      'shared': str(self.shared)}))
        sk.sync(self.root, self.user)
        c.sync(config)
        def contains_word():
            return 'じぶん' in c.parse((local / 'skkdict.txt').read_bytes())[1]
        self.assertTrue(contains_word())
        key = 'じぶん'.encode().hex()
        word = '自分'.encode().hex()
        (win / 'deletions.log').write_text(f'D\tdelete1\t{key}\t{word}\t1\tEND\n')
        c.sync(config)
        self.assertFalse(contains_word())
        self.assertEqual(sk.sync(self.root, self.user)['blocked'], 1)
        (self.root / 'deletions.log').write_text(f'R\trestore1\t{key}\t{word}\t1\tdelete1\tEND\n')
        self.assertEqual(sk.sync(self.root, self.user)['blocked'], 0)
        c.sync(config)
        self.assertTrue(contains_word())

    def test_migration(self):
        if not sk.SOURCE.exists():
            self.skipTest('skkeleton is not installed')
        old = self.root / 'old'
        self.user.rename(old)
        self.user.symlink_to(old)
        (self.root / 'config.json').unlink()
        sk.setup(self.root, self.user, self.shared, sk.SOURCE)
        config = (self.root / 'config.json').read_bytes()
        self.assertFalse(self.user.is_symlink())
        self.assertEqual(old.read_bytes(), self.user.read_bytes())
        sk.setup(self.root, self.user, self.shared, sk.SOURCE)
        self.assertEqual(config, (self.root / 'config.json').read_bytes())

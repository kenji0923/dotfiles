import copy
import json
from pathlib import Path
import tempfile
import unittest
import corvus_sync as c

def sample(ari='', nasi=''):
    return (c.HEADERS[0] + '\n' + ari + c.HEADERS[1] + '\n' + nasi).encode('utf-8')

class DictionaryTests(unittest.TestCase):
    def test_merge_preserves_candidates_annotations_and_okuri(self):
        a = c.parse(sample('おくr /送;注/贈/[る/送/]/\n', 'きごう /(concat "a\\057b")/\n'))
        b = c.parse(sample('おくr /贈/送;別注/[る/贈/]/[れ/送/]/\n', 'きごう /記号/\n'))
        original = copy.deepcopy(a)
        result = c.merge(a, b)
        self.assertEqual(a, original)
        self.assertEqual(result[0]['おくr']['candidates'], ['送;注', '贈', '送;別注'])
        self.assertEqual(result[0]['おくr']['blocks'], {'る': ['送', '贈'], 'れ': ['送']})
        self.assertEqual(c.parse(c.serialize(result)), result)
        self.assertEqual(c.merge(result, a, b), result)

    def test_compiled_order_matches_windows_utf16(self):
        data = c.parse(sample('あa /A/\nいb /B/\n', '\ue000 /私用/\n\U00020000 /補助/\nあ /A/\n'))
        text = c.serialize(data, compiled=True).decode('utf-16')
        self.assertLess(text.index('いb'), text.index('あa'))
        self.assertLess(text.index('\U00020000'), text.index('\ue000'))

    def test_corruption_is_rejected(self):
        for data in (b'\0'*30, b'', sample(nasi='bad line\n'), sample(nasi='a //\n')):
            with self.assertRaises(ValueError):
                c.parse(data)

    def test_sync_is_one_writer_and_keeps_live_userdict_untouched(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            local, shared = root/'local', root/'shared'
            local.mkdir()
            shared.mkdir()
            own = sample(nasi='じぶん /自分/\n')
            base = sample(nasi='きほん /基本/\n')
            (local/'userdict.txt').write_bytes(own)
            (local/'skkdict.txt').write_bytes(base)
            (root/'base-skkdict.txt').write_bytes(base)
            peer = shared/'machines'/'peer'/'userdict.txt'
            peer.parent.mkdir(parents=True)
            peer.write_bytes(sample(nasi='あいて /相手/\n'))
            config = root/'config.json'
            config.write_text(json.dumps({'local':str(local),'shared':str(shared),'machine_id':'self'}))
            result = c.sync(config)
            self.assertTrue(result['compiled_updated'])
            self.assertEqual((local/'userdict.txt').read_bytes(), own)
            self.assertEqual((shared/'machines'/'self'/'userdict.txt').read_bytes(), own)
            merged = c.parse((local/'skkdict.txt').read_bytes())
            self.assertIn('あいて', merged[1])
            self.assertIn('きほん', merged[1])
            before = (local/'skkdict.txt').stat().st_mtime_ns
            self.assertFalse(c.sync(config)['compiled_updated'])
            self.assertEqual((local/'skkdict.txt').stat().st_mtime_ns, before)
            # An official dictionary reimport is preserved, including new base words.
            (local/'skkdict.txt').write_bytes(sample(nasi='しんき /新規/\n'))
            c.sync(config)
            self.assertIn('しんき', c.parse((local/'skkdict.txt').read_bytes())[1])
            # A broken peer must not replace a usable compiled dictionary.
            before = (local/'skkdict.txt').read_bytes()
            peer.write_bytes(b'\0'*100)
            with self.assertRaises(ValueError):
                c.sync(config)
            self.assertEqual((local/'skkdict.txt').read_bytes(), before)

    def test_recovery_reports_unrecoverable_zero_file(self):
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp)
            (root/'userdict.txt').write_bytes(sample(nasi='いま /今/\n'))
            (root/'userdict-old.txt').write_bytes(sample(nasi='むかし /昔/\n'))
            (root/'userdict-broken.txt').write_bytes(b'\0'*100)
            output=root/'recovered.txt'
            result=c.recover(root,output)
            self.assertEqual(result['headwords'],2)
            self.assertEqual(result['empty_or_zero_files'],['userdict-broken.txt'])

    def test_recovery_quarantines_invalid_conflicts_without_changing_originals(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            originals = {
                'userdict.txt': sample(nasi='いま /今/\n'),
                'userdict-old.txt': sample(nasi='むかし /昔/\n'),
                'userdict-kshu-tp16s-73.txt': b'\xd9' + b'\x00' * 127,
                'userdict-truncated.txt': sample(nasi='よみ /途切れた候補\n'),
                'userdict-zero.txt': b'\x00' * 64,
            }
            for name, data in originals.items():
                (root/name).write_bytes(data)
            output = root/'recovered.txt'
            result = c.recover(root, output)
            self.assertEqual(result['headwords'], 2)
            self.assertEqual(result['unique_sources'], 2)
            self.assertEqual(result['recovery_version'], 2)
            rejected = {item['file']: item for item in result['rejected_files']}
            self.assertEqual(set(rejected), {
                'userdict-kshu-tp16s-73.txt', 'userdict-truncated.txt', 'userdict-zero.txt'})
            for name, item in rejected.items():
                self.assertEqual(Path(item['preserved_copy']).read_bytes(), originals[name])
                self.assertEqual(item['sha256'], c.digest(originals[name]))
            for name, data in originals.items():
                self.assertEqual((root/name).read_bytes(), data)
            self.assertEqual(json.loads(Path(result['report_file']).read_text('utf-8')), result)
            self.assertEqual(c.counts(c.parse(output.read_bytes()))['candidates'], 2)
            # Recovery does not relax the parser used for normal synchronization.
            with self.assertRaises(UnicodeDecodeError):
                c.parse(originals['userdict-kshu-tp16s-73.txt'])

    def test_recovery_never_discards_a_damaged_current_dictionary(self):
        for damaged in (b'\xd9' + b'\x00'*10, b'\x00'*10, b''):
            with self.subTest(damaged=damaged), tempfile.TemporaryDirectory() as temp:
                root = Path(temp)
                (root/'userdict.txt').write_bytes(damaged)
                (root/'userdict-valid-backup.txt').write_bytes(sample(nasi='ほぞん /保存/\n'))
                output = root/'recovered.txt'
                previous = sample(nasi='まえ /前/\n')
                output.write_bytes(previous)
                with self.assertRaisesRegex(ValueError, 'current dictionary is invalid'):
                    c.recover(root, output)
                self.assertEqual(output.read_bytes(), previous)
                self.assertEqual((root/'userdict.txt').read_bytes(), damaged)

    def test_recovery_requires_a_valid_source_and_preserves_previous_output(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            damaged = b'\xd9' + b'\x00'*10
            (root/'userdict-bad.txt').write_bytes(damaged)
            output = root/'recovered.txt'
            previous = sample(nasi='まえ /前/\n')
            output.write_bytes(previous)
            with self.assertRaisesRegex(ValueError, 'No valid recovery sources'):
                c.recover(root, output)
            self.assertEqual(output.read_bytes(), previous)
            report = json.loads(output.with_name(output.name+'.report.json').read_text())
            self.assertFalse(report['ok'])
            self.assertEqual(Path(report['rejected_files'][0]['preserved_copy']).read_bytes(), damaged)


if __name__ == '__main__':
    unittest.main()

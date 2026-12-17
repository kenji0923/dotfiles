"""Installer integration tests using Windows PowerShell, including its native quoting."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import corvus_sync as c
from test_corvus_sync import sample

SOURCE = Path(__file__).parent
POWERSHELL = Path(os.environ.get('WINDIR', 'C:/Windows'))/'System32/WindowsPowerShell/v1.0/powershell.exe'


@unittest.skipUnless(os.name == 'nt', 'Windows installer tests')
class InstallationTests(unittest.TestCase):
    def copy_bundle(self, root):
        bundle = root/'同期 tools with spaces'
        bundle.mkdir()
        for name in (*c.INSTALLATION_FILES, 'Install.ps1', 'README.md'):
            shutil.copyfile(SOURCE/name, bundle/name)
        return bundle

    def require_native_session(self):
        if c.current_package_identity() != 15700:
            self.skipTest('Run integration tests from an unpackaged Windows session')
        if not POWERSHELL.is_file():
            self.skipTest('Windows PowerShell is not installed')

    def powershell(self, script, *args):
        return subprocess.run(
            [str(POWERSHELL), '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', str(script), *map(str,args)],
            capture_output=True, encoding='utf-8', errors='replace', timeout=60,
            creationflags=subprocess.CREATE_NO_WINDOW)

    def test_preflight_identifies_incomplete_bundle_and_packaged_environment(self):
        with tempfile.TemporaryDirectory() as temp:
            bundle = self.copy_bundle(Path(temp))
            with patch.object(c, 'current_package_identity', return_value=15700):
                self.assertEqual(c.installation_preflight(bundle)['installer_revision'], 3)
                (bundle/'SyncHook.lua').write_bytes(b'')
                with self.assertRaisesRegex(ValueError, 'SyncHook.lua'):
                    c.installation_preflight(bundle)
            with patch.object(c, 'current_package_identity', return_value=122):
                with self.assertRaisesRegex(ValueError, 'outside a packaged application'):
                    c.installation_preflight(bundle)

    def test_windows_powershell_checkonly_with_spaces_and_unicode(self):
        self.require_native_session()
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            bundle = self.copy_bundle(root)
            result = self.powershell(bundle/'Install.ps1', '-CheckOnly')
            self.assertEqual(result.returncode, 0, result.stdout+result.stderr)
            self.assertIn('"installer_revision": 3', result.stdout)
            self.assertIn('Preflight checks passed', result.stdout)
            # A genuinely incomplete bundle must fail with the actual missing name.
            (bundle/'SyncHook.lua').unlink()
            result = self.powershell(bundle/'Install.ps1', '-CheckOnly')
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('SyncHook.lua', result.stdout+result.stderr)
            self.assertNotIn('ModuleNotFoundError', result.stdout+result.stderr)

    def test_fresh_install_before_first_registration(self):
        self.first_install(fresh=True)

    def test_windows_powershell_first_install_with_corrupt_conflict(self):
        self.first_install(fresh=False)

    def first_install(self, fresh):
        self.require_native_session()
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            bundle = self.copy_bundle(root)
            shared = root/'共有 folder'
            local = root/'Roaming'/'CorvusSKK'
            shared.mkdir()
            local.mkdir(parents=True)
            own = sample(nasi='よみ /語/\n')
            base = c.serialize(c.parse(sample(nasi='きほん /基本/\n')), compiled=True)
            for location in (shared, local):
                (location/'userdict.txt').write_bytes(own)
                (location/'skkdict.txt').write_bytes(base)
                (location/'config.xml').write_text(
                    '<skk><section name="userdict"><key name="backupdir" value="old"/>'
                    '<key name="backupgen" value="1"/></section></skk>', 'utf-8')
            (shared/'userdict-old.txt').write_bytes(sample(nasi='むかし /昔/\n'))
            damaged = b'\xd9'+b'\x00'*127
            (shared/'userdict-kshu-tp16s-73.txt').write_bytes(damaged)
            if fresh:
                for path in shared.glob('*.txt'):
                    path.unlink()
                (local/'skkdict.txt').unlink()
                (local/'userdict.txt').unlink()
            wrapper = root/'run-isolated.ps1'
            # Only application/process/task access is isolated. The real installer,
            # Python, recovery, file copies, configuration switch, and hooks all run.
            wrapper.write_text(r"""
param([string]$Installer,[string]$Fixture,[string]$Shared)
$ErrorActionPreference = 'Stop'
$env:APPDATA = Join-Path $Fixture 'Roaming'
$env:LOCALAPPDATA = Join-Path $Fixture 'Local'
function Get-ScheduledTask { [CmdletBinding()]param([string]$TaskName) return $null }
function Get-Process { [CmdletBinding()]param([Parameter(Position=0)][string]$Name) return @() }
function Disable-ScheduledTask { throw 'A real task must not be touched by this test.' }
function Enable-ScheduledTask { throw 'A real task must not be touched by this test.' }
function Register-ScheduledTask { throw 'A real task must not be touched by this test.' }
function Start-Process { throw 'A real application must not be started by this test.' }
& $Installer -SharedRoot $Shared -NoSchedule
""", 'utf-8-sig')
            result = self.powershell(wrapper, bundle/'Install.ps1', root, shared)
            self.assertEqual(result.returncode, 0, result.stdout+result.stderr)
            self.assertIn('Installed. Local dictionary:', result.stdout)
            self.assertIn('recovery revision 2', result.stdout)
            runtime = root/'Local'/'CorvusSKKSync'
            config = json.loads((runtime/'config.json').read_text('utf-8-sig'))
            if fresh:
                self.assertEqual(c.counts(c.parse((local/'userdict.txt').read_bytes()))['headwords'], 0)
                self.assertIn('okuri-ari', (local/'skkdict.txt').read_bytes().decode('utf-16'))
                self.assertFalse((shared / 'sync-tools').exists())
                return
            self.assertEqual(c.counts(c.parse((local/'userdict.txt').read_bytes()))['headwords'], 2)
            self.assertEqual((shared/'userdict-kshu-tp16s-73.txt').read_bytes(), damaged)
            reports = list((runtime/'backups').glob('*/recovered.txt.report.json'))
            self.assertEqual(len(reports), 1)
            report = json.loads(reports[0].read_text('utf-8'))
            self.assertEqual(report['rejected_files'][0]['file'], 'userdict-kshu-tp16s-73.txt')
            self.assertEqual(Path(report['rejected_files'][0]['preserved_copy']).read_bytes(), damaged)
            self.assertTrue((shared/'machines'/config['machine_id']/'protocol.json').is_file())
            self.assertIn(b'CorvusSKK WordSync managed hook v2', (local/'init.lua').read_bytes())
            self.assertTrue(Path(config['previous_directory']).is_dir())


if __name__ == '__main__':
    unittest.main()

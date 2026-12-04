import toolshed_env  # noqa: F401  (must come first: drops exported TOOLSHED_* variables)
import hashlib
import io
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import tarfile
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class JavaInstallerTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix='java installer ')
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.repo = self.root / 'repository with spaces'
        for name in ('tools', 'lib', 'metadata', 'profile.d'):
            shutil.copytree(ROOT / name, self.repo / name)
        self.cache, self.bin, self.opt = (self.root / name for name in ('cache', 'bin', 'opt'))
        (self.repo / 'lib/env.sh').write_text('\n'.join(f'{key}={shlex.quote(str(value))}' for key, value in [('TOOLSHED_DOWNLOAD_DIR', self.cache), ('TOOLSHED_BIN_DIR', self.bin), ('TOOLSHED_EXEC_DIR', Path(self.bin).parent / 'toolshed exec'), ('TOOLSHED_OPT_DIR', self.opt), ('TOOLSHED_STATE_DIR', (self.opt).parent / 'state')]) + '\n')
        self.archive = self.root / 'java.tar.gz'
        with tarfile.open(self.archive, 'w:gz') as tar:
            for name, content in [('java', b'#!/bin/sh\necho "java 25.0.5 2026-10-20"\n'), ('javac', b'#!/bin/sh\necho "javac 25.0.5"\n')]:
                info = tarfile.TarInfo('jdk-25.0.5/bin/' + name)
                info.mode = 0o755
                info.size = len(content)
                tar.addfile(info, io.BytesIO(content))
        digest = hashlib.sha256(self.archive.read_bytes()).hexdigest()
        artifact_table = self.repo / 'metadata/artifacts/oracle-java25.psv'
        rows = artifact_table.read_text()
        for real in ('8748e3837bbceabfa17548564b6d814d123bd820e947e30dff885202b6f24f2c', '0d126084623e708431eea9aeed09063d830907bdb335b2f1ee563d1523243cfe'):
            rows = rows.replace(real, digest)
        artifact_table.write_text(rows)
        artifact_table.write_text(''.join(row for row in artifact_table.read_text().splitlines(True) if '|/license|' not in row))
        shutil.rmtree(self.repo / 'metadata/license')
        commands = self.root / 'commands'
        commands.mkdir()
        curl = commands / 'curl'
        curl.write_text('''#!/bin/bash
while (($#)); do
 case $1 in https://*) url=$1 ;; --output) out=$2; shift ;; esac
 shift
done
case $url in
 */downloads/) printf '<h3 id="java25">Java SE Development Kit 25.0.5.0.3 downloads</h3>' > "$out" ;;
 */no-fee-license.html) printf '<html><body><p>chrome</p><p>Your use of this Program is governed by the No-Fee Terms.</p><h2>Oracle No-Fee Terms and Conditions (NFTC)</h2><p>Terms.</p><p>Last updated: 12 September 2021</p><p>&copy; 2026 Oracle</p></body></html>' > "$out" ;;
 *.sha256) printf '%s' "$TEST_DIGEST" > "$out" ;;
 *) cp "$TEST_ARCHIVE" "$out" ;;
esac
''')
        curl.chmod(0o755)
        self.env = dict(os.environ, PATH=f'{commands}:{os.environ["PATH"]}', TEST_ARCHIVE=str(self.archive), TEST_DIGEST=digest)

    def run_tool(self, action, tool):
        return subprocess.run([self.repo / f'lib/{action}-tool.sh', tool], cwd=self.root, env=self.env, capture_output=True, text=True)

    def test_install_and_repeat_without_bin_links(self):
        result = self.run_tool('install', 'oracle-java25')
        self.assertEqual(result.returncode, 0, result.stderr)
        java = self.opt / 'oracle-java25/25.0.5/bin/java'
        self.assertTrue(java.is_file())
        self.assertFalse(self.bin.exists())
        self.archive.unlink()
        result = self.run_tool('install', 'oracle-java25')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(self.bin.exists())

    def test_bad_archive_preserves_existing_links(self):
        self.bin.mkdir()
        (self.bin / 'java').write_text('existing')
        self.archive.write_bytes(b'corrupt')
        result = self.run_tool('install', 'oracle-java25')
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual((self.bin / 'java').read_text(), 'existing')
        self.assertFalse((self.opt / 'oracle-java25/25.0.5').exists())

    def test_update_uses_oracle_metadata(self):
        result = self.run_tool('discover', 'oracle-java25')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse((self.root / 'state').exists())
        self.assertFalse((self.bin / 'javac').exists())
        rows = (self.repo / 'metadata/artifacts/oracle-java25.psv').read_text()
        self.assertIn('25.0.5|/license|', rows)
        licenses = list((self.repo / 'metadata/license').glob('*.name.txt'))
        self.assertEqual(len(licenses), 1)
        self.assertEqual(licenses[0].name.split('.')[0], hashlib.sha256(licenses[0].with_name(licenses[0].name.split('.')[0] + '.txt').read_bytes()).hexdigest())
        self.assertIn(licenses[0].name.split('.')[0], rows)
        self.assertEqual(licenses[0].read_text(), 'oracle-nftc\n')
        self.assertNotIn('2026 Oracle', licenses[0].with_name(licenses[0].name.split('.')[0] + '.txt').read_text())

    def test_reject_unpinned_version(self):
        self.env['TOOLSHED_OVERRIDE_TOOL_VERSION'] = '25.0.6'
        result = self.run_tool('install', 'oracle-java25')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('No pinned', result.stderr)
        self.assertFalse(self.bin.exists())

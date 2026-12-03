import toolshed_env  # noqa: F401  (must come first: drops exported TOOLSHED_* variables)
from pathlib import Path
import hashlib
import json
import os
import shlex
import shutil
import subprocess
import tempfile
import unittest
import zipfile

ROOT = Path(__file__).resolve().parents[1]


def install_command(bindir, name, text):
    """Install command NAME as Toolshed does: the file in the exec dir next to BINDIR, linked from BINDIR."""
    executable = Path(bindir).parent / 'toolshed exec' / name
    executable.parent.mkdir(parents=True, exist_ok=True)
    executable.write_text(text)
    executable.chmod(0o755)
    (Path(bindir) / name).symlink_to(executable)


def write_tool(repo, name, body):
    """Replace a tool descriptor with a scripted test double."""
    (repo / 'tools' / f'{name}.sh').write_text('kind=scripted\n' + body)


class ToolshedCommandTests(unittest.TestCase):
    def test_update_installs_cached_release_without_network(self):
        with tempfile.TemporaryDirectory(prefix='toolshed offline ') as tmp:
            root = Path(tmp)
            repo = root / 'checkout with spaces'
            for directory in ('bin', 'tools', 'lib', 'metadata'):
                shutil.copytree(ROOT / directory, repo / directory)
            bindir, cache = root / 'local bin', root / 'cache'
            bindir.mkdir()
            commands = root / 'commands'
            commands.mkdir()
            curl = commands / 'curl'
            curl.write_text(f'#!/bin/sh\ntouch {shlex.quote(str(root / "network-called"))}\nexit 1\n')
            curl.chmod(0o755)
            (repo / 'lib/env.sh').write_text('\n'.join(
                f'{key}={shlex.quote(str(value))}' for key, value in (
                    ('TOOLSHED_BIN_DIR', bindir), ('TOOLSHED_EXEC_DIR', Path(bindir).parent / 'toolshed exec'), ('TOOLSHED_OPT_DIR', root / 'opt'), ('TOOLSHED_STATE_DIR', (root / 'opt').parent / 'state'),
                    ('TOOLSHED_DOWNLOAD_DIR', cache), ('TOOLSHED_NVM_DIR', root / 'nvm'))) + '\n')
            # An installed bun 1.0.0 in today's layout: the file in the exec dir, linked from the bin dir.
            (root / 'toolshed exec').mkdir()
            old = root / 'toolshed exec/bun'
            old.write_text('#!/bin/sh\necho 1.0.0\n')
            old.chmod(0o755)
            (bindir / 'bun').symlink_to(old)
            binary = b'#!/bin/sh\necho 9.9.9\n'
            archive = cache / 'linux-x64/github.com/oven-sh/bun/releases/download/bun-v9.9.9/bun-linux-x64.zip'
            archive.parent.mkdir(parents=True)
            with zipfile.ZipFile(archive, 'w') as z:
                z.writestr('bun-linux-x64/bun', binary)
            provenance = repo / 'metadata/provenance/bun.json'
            provenance.parent.mkdir(exist_ok=True)
            provenance.write_text(json.dumps({'9.9.9/linux-x64': {'discovered_at': '2999-01-01T00:00:00Z'}}))
            artifacts = repo / 'metadata/artifacts/bun.psv'
            artifacts.parent.mkdir(exist_ok=True)
            artifacts.write_text('version|artifact|sha256|discovered_at\n1.0.0|/linux-x64/archive/zip|' + 'b' * 64 + '|\n9.9.9|/linux-x64/archive/zip|' + hashlib.sha256(archive.read_bytes()).hexdigest() + '|2999-01-01T00:00:00Z\n')
            env = dict(os.environ, PATH=f'{commands}:{os.environ["PATH"]}')
            result = subprocess.run([repo / 'bin/toolshed', 'update', '--delay-days', '8'], cwd=root, env=env,
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual((root / 'state/installed/bun').read_text(), '1.0.0\n')
            self.assertFalse((root / 'network-called').exists())
            result = subprocess.run([repo / 'bin/toolshed', 'update', '--delay-days', '0'], cwd=root,
                                    env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual((root / 'state/installed/bun').read_text(), '9.9.9\n')
            old.write_text('#!/bin/sh\necho 1.0.0\n')
            provenance.write_text(json.dumps({'9.9.9/linux-x64': {'discovered_at': '2000-01-01T00:00:00Z'}}))
            artifacts.write_text('version|artifact|sha256|discovered_at\n1.0.0|/linux-x64/archive/zip|' + 'b' * 64 + '|\n9.9.9|/linux-x64/archive/zip|' + hashlib.sha256(archive.read_bytes()).hexdigest() + '|2000-01-01T00:00:00Z\n')
            provenance.unlink()
            result = subprocess.run([repo / 'bin/toolshed', 'update'], cwd=root, env=env,
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(old.read_bytes(), binary)
            self.assertEqual((root / 'state/installed/bun').read_text(), '9.9.9\n')
            log = (root / 'state/install.log').read_text().splitlines()
            self.assertEqual([line.split('|')[1:] for line in log[1:]],
                             [['bun', '1.0.0', 'linux-x64', 'detected', 'installed'],
                              ['bun', '9.9.9', 'linux-x64', 'update', 'installed'],
                              ['bun', '9.9.9', 'linux-x64', 'update', 'installed']])
            self.assertFalse((root / 'network-called').exists())

    def test_list_from_another_directory(self):
        with tempfile.TemporaryDirectory(prefix='toolshed cli ') as cwd:
            result = subprocess.run(['toolshed', 'available', '--offline'], cwd=cwd,
                                    env=dict(os.environ, PATH=f'{ROOT / "bin"}:{os.environ["PATH"]}'),
                                    capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('bun', result.stdout)
        self.assertRegex(result.stdout, r'(?m)^bun +\d+\.\d+\.\d+ ')

    def test_unknown_command_fails(self):
        result = subprocess.run([ROOT / 'bin/toolshed', 'missing'], capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Usage:', result.stderr)
        result = subprocess.run([ROOT / 'bin/toolshed', 'update', '--delay-days', '-1'], capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('non-negative', result.stderr)

    def test_installed_and_updates_only_target_installed_tools(self):
        with tempfile.TemporaryDirectory(prefix='toolshed status ') as tmp:
            root = Path(tmp)
            repo = root / 'checkout'
            for directory in ('bin', 'tools', 'lib', 'metadata'):
                shutil.copytree(ROOT / directory, repo / directory)
            (root / 'local bin').mkdir()
            (repo / 'lib/env.sh').write_text('\n'.join(
                f'{key}={shlex.quote(str(root / value))}' for key, value in (
                    ('TOOLSHED_BIN_DIR', 'local bin'), ('TOOLSHED_EXEC_DIR', 'toolshed exec'), ('TOOLSHED_OPT_DIR', 'opt'), ('TOOLSHED_STATE_DIR', 'state'),
                    ('TOOLSHED_DOWNLOAD_DIR', 'cache'), ('TOOLSHED_NVM_DIR', 'nvm'))) + '\n')
            provenance = repo / 'metadata/provenance/bun.json'
            provenance.parent.mkdir(exist_ok=True)
            provenance.write_text(json.dumps({'3.0.0/linux-x64': {'discovered_at': '2000-01-01T00:00:00Z'}}))
            artifacts = repo / 'metadata/artifacts/bun.psv'
            artifacts.parent.mkdir(exist_ok=True)
            artifacts.write_text('version|artifact|sha256|discovered_at\n2.0.0|/linux-x64/archive/zip|' + 'b' * 64 + '|\n3.0.0|/linux-x64/archive/zip|' + 'a' * 64 + '|2000-01-01T00:00:00Z\n')
            install_command(root / 'local bin', 'bun', '#!/bin/sh\necho 1.0.0\n')
            bun = root / 'local bin/bun'
            record = 'printf "%s" "${TOOLSHED_OVERRIDE_TOOL_VERSION-unset}" > ' + shlex.quote(str(root))
            write_tool(repo, 'bun', f'tool_install() {{ {record}/install; }}\n'
                                    f'tool_discover() {{ {record}/discover; printf "3.0.0\\n"; }}\n')
            toolshed = repo / 'bin/toolshed'
            commands = root / 'commands'
            commands.mkdir()
            git = commands / 'git'
            git.write_text('#!/bin/sh\nexit 0\n')
            git.chmod(0o755)
            env = dict(os.environ, TOOLSHED_OVERRIDE_TOOL_VERSION='9.9.9',
                       PATH=f'{commands}:{os.environ["PATH"]}')
            result = subprocess.run([toolshed, 'installed'], cwd=root, env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('1.0.0', result.stdout)
            self.assertIn('3.0.0', result.stdout)
            self.assertRegex(result.stdout, r'(?m)^bun +1\.0\.0 +3\.0\.0 +3\.0\.0 +-$')
            result = subprocess.run([toolshed, 'discover'], cwd=root, env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('3.0.0 available and cached', result.stdout)
            self.assertFalse((root / 'state').exists())
            self.assertIn('1.0.0', bun.read_text())
            self.assertFalse((root / 'install').exists())
            for command in ('update', 'discover'):
                result = subprocess.run([toolshed, command], cwd=root, env=env, capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual((root / 'install').read_text(), '3.0.0')
            self.assertEqual((root / 'discover').read_text(), 'unset')
            self.assertEqual((root / 'state/installed/bun').read_text(), '3.0.0\n')
            self.assertIn('available and cached', result.stdout)
            self.assertNotIn('running discover-', result.stdout)
            write_tool(repo, 'bun', 'tool_install() { echo "WARNING: installed bun differs" >&2; }\n')
            result = subprocess.run([toolshed, 'update'], cwd=root, env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('WARNING: installed bun differs', result.stderr)
            write_tool(repo, 'bun', 'tool_install() { echo "install failed" >&2; exit 1; }\n')
            result = subprocess.run([toolshed, 'update'], cwd=root, env=env, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('install failed', result.stderr)
            self.assertTrue((root / 'state/install.log').read_text().endswith('|bun|3.0.0|linux-x64|update|failed\n'))
            write_tool(repo, 'bun', 'tool_install() { :; }\ntool_discover() { echo 3.0.0; }\n')
            nvm_dir = root / 'nvm'
            nvm_dir.mkdir()
            (nvm_dir / 'nvm.sh').write_text('nvm() { printf "0.1.0\\n"; }\n')
            write_tool(repo, 'nvm', 'detect=nvm\ndiscover=none\ntool_install() { :; }\n')
            result = subprocess.run([toolshed, 'update'], cwd=root, env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('nvm: installed', result.stdout)
            result = subprocess.run([toolshed, 'discover'], cwd=root, env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('nvm: no internet updater available', result.stdout)

    def test_discovery_does_not_pull_and_all_covers_uninstalled_tools(self):
        with tempfile.TemporaryDirectory(prefix='toolshed discover ') as tmp:
            root = Path(tmp)
            repo = root / 'checkout with spaces'
            for directory in ('bin', 'tools', 'lib', 'metadata'):
                shutil.copytree(ROOT / directory, repo / directory)
            (repo / '.git').mkdir()
            bindir = root / 'local bin'
            bindir.mkdir()
            (repo / 'lib/env.sh').write_text('\n'.join(
                f'{key}={shlex.quote(str(value))}' for key, value in (
                    ('TOOLSHED_BIN_DIR', bindir), ('TOOLSHED_EXEC_DIR', Path(bindir).parent / 'toolshed exec'), ('TOOLSHED_OPT_DIR', root / 'opt'), ('TOOLSHED_STATE_DIR', (root / 'opt').parent / 'state'),
                    ('TOOLSHED_DOWNLOAD_DIR', root / 'cache'), ('TOOLSHED_NVM_DIR', root / 'nvm'))) + '\n')
            install_command(bindir, 'bun', '#!/bin/sh\necho 1.0.0\n')
            for tool in (repo / 'tools').glob('*.sh'):
                tool.unlink()
            write_tool(repo, 'bun', 'tool_discover() { echo 1.0.0; }\n')
            write_tool(repo, 'other', f'tool_discover() {{ touch {shlex.quote(str(root / "other-discovered"))}; echo 2.0.0; }}\n')
            write_tool(repo, 'offline', 'discover=none\n')
            commands = root / 'commands'
            commands.mkdir()
            git = commands / 'git'
            git.write_text(f'#!/bin/sh\ntouch {shlex.quote(str(root / "git-called"))}\nexit 1\n')
            git.chmod(0o755)
            env = dict(os.environ, PATH=f'{commands}:{os.environ["PATH"]}')

            def run(*args):
                return subprocess.run([repo / 'bin/toolshed', 'discover', *args], cwd=root, env=env,
                                      capture_output=True, text=True)

            result = run()
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('bun: no newer release', result.stdout)
            self.assertFalse((root / 'other-discovered').exists())
            result = run('--all')
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('bun: no newer release', result.stdout)
            self.assertIn('other: 2.0.0 recorded and cached (not installed)', result.stdout)
            self.assertNotIn('offline', result.stdout)
            self.assertTrue((root / 'other-discovered').exists())
            self.assertFalse((root / 'git-called').exists())
            self.assertEqual(run('--all', 'bun').returncode, 2)
            self.assertEqual(run('--bogus').returncode, 2)

    def test_update_and_available_pull_a_git_checkout_unless_offline(self):
        with tempfile.TemporaryDirectory(prefix='toolshed git pull ') as tmp:
            root = Path(tmp)
            repo = root / 'checkout with spaces'
            for directory in ('bin', 'tools', 'lib', 'metadata'):
                shutil.copytree(ROOT / directory, repo / directory)
            (repo / '.git').mkdir()
            bindir, cache = root / 'local bin', root / 'cache'
            bindir.mkdir()
            (repo / 'lib/env.sh').write_text('\n'.join(
                f'{key}={shlex.quote(str(value))}' for key, value in (
                    ('TOOLSHED_BIN_DIR', bindir), ('TOOLSHED_EXEC_DIR', Path(bindir).parent / 'toolshed exec'), ('TOOLSHED_OPT_DIR', root / 'opt'), ('TOOLSHED_STATE_DIR', root / 'state'),
                    ('TOOLSHED_DOWNLOAD_DIR', cache), ('TOOLSHED_NVM_DIR', root / 'nvm'))) + '\n')
            install_command(bindir, 'bun', '#!/bin/sh\necho 1.0.0\n')
            archive = cache / 'linux-x64/github.com/oven-sh/bun/releases/download/bun-v9.9.9/bun-linux-x64.zip'
            archive.parent.mkdir(parents=True)
            with zipfile.ZipFile(archive, 'w') as z:
                z.writestr('bun-linux-x64/bun', b'#!/bin/sh\necho 9.9.9\n')
            (repo / 'metadata/artifacts/bun.psv').write_text(
                'version|artifact|sha256|discovered_at\n1.0.0|/linux-x64/archive/zip|' + 'b' * 64 + '|\n9.9.9|/linux-x64/archive/zip|'
                + hashlib.sha256(archive.read_bytes()).hexdigest() + '|2000-01-01T00:00:00Z\n')
            (repo / 'metadata/provenance/bun.json').unlink(missing_ok=True)
            commands, log = root / 'commands', root / 'git.log'
            commands.mkdir()
            git = commands / 'git'
            (commands / 'curl').write_text('#!/bin/sh\nexit 1\n')  # no network
            (commands / 'curl').chmod(0o755)

            def stub_git(status, upstream=0):
                git.write_text(f'#!/bin/sh\n[ "$3" = rev-parse ] && exit {upstream}\n'
                               f'echo "$*" >> {shlex.quote(str(log))}\necho pulled\nexit {status}\n')
                git.chmod(0o755)
                log.unlink(missing_ok=True)

            def pulls():
                return log.read_text().splitlines() if log.exists() else []

            def run(*args, **extra):
                return subprocess.run([repo / 'bin/toolshed', *args], cwd=root, capture_output=True, text=True,
                                      env=dict(os.environ, PATH=f'{commands}:{os.environ["PATH"]}', **extra))

            stub_git(0)
            result = run('available', '--offline')
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(pulls(), [])
            result = run('available')
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(pulls(), [f'-C {repo} pull --ff-only'])
            self.assertTrue(result.stdout.startswith('TOOL '), result.stdout)
            self.assertNotIn('pulled', result.stdout)
            self.assertIn('Updating Toolshed checkout', result.stderr)

            stub_git(0)
            result = run('install', 'bun@9.9.9', '--force-update', '--offline')  # options anywhere
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(pulls(), [])
            result = run('update', '--offline')
            self.assertEqual(pulls(), [])
            self.assertIn('bun: pinned to 9.9.9', result.stdout)
            result = run('update', 'bun@9.9.9')  # recorded: no pull needed
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(pulls(), [])
            self.assertEqual((root / 'state/pinned/bun').read_text(), '9.9.9|version\n')
            self.assertIn('bun: installed 9.9.9 (pinned)', result.stdout)
            result = run('update', 'bun@8.8.8')  # unknown here: pull, then fail
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(pulls(), [f'-C {repo} pull --ff-only'])
            self.assertIn('bun: failed', result.stderr)
            stub_git(0)
            result = run('update', 'bun', TOOLSHED_OFFLINE='1')
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(pulls(), [])
            self.assertIn('bun: pinned to 9.9.9', result.stdout)
            result = run('update', 'node24', TOOLSHED_OFFLINE='1')
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('node24: not installed', result.stderr)

            stub_git(0)
            result = run('update')  # pulls once; the re-run of the pulled code does not pull again
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(pulls(), [f'-C {repo} pull --ff-only'])
            self.assertIn('bun: pinned to 9.9.9', result.stdout)

            result = run('installed', '--as-of', '2030-01-01')
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(pulls(), [f'-C {repo} pull --ff-only', f'-C {repo} pull --ff-only'])
            self.assertTrue(result.stdout.startswith('TOOL '), result.stdout)
            self.assertIn('(pinned)', result.stdout)

            stub_git(0, upstream=1)  # a branch without upstream: nothing to pull
            for args in (('available',), ('installed',), ('update',)):
                self.assertEqual(run(*args).returncode, 0, args)
            self.assertEqual(pulls(), [])

            stub_git(1)
            for command in ('available', 'installed'):  # read-only: warn, show local data
                result = run(command)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn('showing local data', result.stderr)
                self.assertTrue(result.stdout.startswith('TOOL '), result.stdout)
            log.unlink()
            result = run('update')
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('--offline skips the pull', result.stderr)
            self.assertNotIn('bun:', result.stdout)
            self.assertEqual(run('available', 'extra').returncode, 2)
            self.assertEqual(run('update', '--bogus').returncode, 2)
            result = run('discover', '--offline')
            self.assertNotEqual(result.returncode, 0)
            result = run('discover', TOOLSHED_OFFLINE='1')
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('Discovery needs network access', result.stderr)
            self.assertEqual(pulls(), [f'-C {repo} pull --ff-only'])

    def test_version_verifies_installed_bin_and_opt_tools(self):
        with tempfile.TemporaryDirectory(prefix='toolshed verify ') as tmp:
            root = Path(tmp)
            repo = root / 'checkout with spaces'
            for directory in ('bin', 'tools', 'lib', 'metadata'):
                shutil.copytree(ROOT / directory, repo / directory)
            bindir, cache, opt = root / 'local bin', root / 'cache', root / 'opt'
            (repo / 'lib/env.sh').write_text('\n'.join(
                f'{key}={shlex.quote(str(value))}' for key, value in (
                    ('TOOLSHED_BIN_DIR', bindir), ('TOOLSHED_EXEC_DIR', Path(bindir).parent / 'toolshed exec'), ('TOOLSHED_OPT_DIR', opt), ('TOOLSHED_STATE_DIR', root / 'state'),
                    ('TOOLSHED_DOWNLOAD_DIR', cache), ('TOOLSHED_NVM_DIR', root / 'nvm'))) + '\n')
            bun_zip = cache / 'linux-x64/github.com/oven-sh/bun/releases/download/bun-v9.9.9/bun-linux-x64.zip'
            bun_zip.parent.mkdir(parents=True)
            with zipfile.ZipFile(bun_zip, 'w') as z:
                z.writestr('bun-linux-x64/bun', b'#!/bin/sh\necho 9.9.9\n')
            (repo / 'metadata/artifacts/bun.psv').write_text(
                'version|artifact|sha256|discovered_at\n9.9.9|/linux-x64/archive/zip|'
                + hashlib.sha256(bun_zip.read_bytes()).hexdigest() + '|2000-01-01T00:00:00Z\n')
            (repo / 'tools/pkg.sh').write_text(
                "kind=opt\nurl='https://example.invalid/pkg-{version}.tar.gz'\nroot='pkg-{version}'\nlinks=bin/pkg\n"
                'tool_validate() { [ "$("$1/bin/pkg")" = "pkg $2" ]; }\n')
            package = root / 'src/pkg-1.0.0'
            (package / 'bin').mkdir(parents=True)
            (package / 'bin/pkg').write_text('#!/bin/sh\necho pkg 1.0.0\n')
            (package / 'bin/pkg').chmod(0o755)
            (package / 'README').write_text('pkg\n')
            pkg_tar = cache / 'linux-x64/example.invalid/pkg-1.0.0.tar.gz'
            pkg_tar.parent.mkdir(parents=True)
            subprocess.run(['tar', '-czf', pkg_tar, '-C', package.parent, 'pkg-1.0.0'], check=True)
            (repo / 'metadata/artifacts/pkg.psv').write_text(
                'version|artifact|sha256|discovered_at\n1.0.0|/linux-x64/archive/tar.gz|'
                + hashlib.sha256(pkg_tar.read_bytes()).hexdigest() + '|2000-01-01T00:00:00Z\n')
            commands = root / 'commands'
            commands.mkdir()
            (commands / 'curl').write_text('#!/bin/sh\nexit 1\n')  # no network
            (commands / 'curl').chmod(0o755)
            env = dict(os.environ, PATH=f'{commands}:{os.environ["PATH"]}')

            def toolshed(*args, **extra):
                return subprocess.run([repo / 'bin/toolshed', *args], cwd=root, capture_output=True, text=True,
                                      env=dict(env, **extra))

            for name in ('bun', 'pkg'):
                result = toolshed('install', name)
                self.assertEqual(result.returncode, 0, result.stderr)
            result = toolshed('version', '--verify', 'bun')
            self.assertEqual((result.returncode, result.stdout), (0, '9.9.9\n'), result.stderr)
            result = toolshed('version', 'pkg', '--verify')
            self.assertEqual((result.returncode, result.stdout), (0, '1.0.0\n'), result.stderr)
            (opt / 'pkg/1.0.0/added-later').write_text('x')  # files added after installing are allowed
            self.assertEqual(toolshed('version', 'pkg', '--verify').returncode, 0)

            (opt / 'pkg/1.0.0/README').write_text('changed\n')
            result = toolshed('version', 'pkg', '--verify')
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('is not the verified pkg 1.0.0 package', result.stderr)
            self.assertIn('README', result.stderr)
            (bindir / 'bun').write_text('#!/bin/sh\necho 9.9.9\n# modified\n')
            result = toolshed('version', '--verify', 'bun')
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('is not the verified bun 9.9.9', result.stderr)
            self.assertEqual(result.stdout, '')
            result = toolshed('version', 'bun')  # without --verify: only the detected version
            self.assertEqual((result.returncode, result.stdout), (0, '9.9.9\n'), result.stderr)
            bun_zip.unlink()
            result = toolshed('version', '--verify', 'bun', TOOLSHED_OFFLINE='1')
            self.assertIn('not cached', result.stderr)
            self.assertIn('not installed', toolshed('version', 'yq').stderr)
            for args in (('-V',), ('--version',), ('version',), ('version', 'toolshed')):
                result = toolshed(*args)
                self.assertEqual(result.returncode, 0, args)
                self.assertEqual(result.stdout, 'dev\n', args)
            self.assertEqual(toolshed('version', 'bun', 'pkg').returncode, 2)
            self.assertEqual(toolshed('-V', '--verify').returncode, 2)

    def test_update_moves_old_packages_and_leaves_files_to_force_update(self):
        with tempfile.TemporaryDirectory(prefix='toolshed move ') as tmp:
            root = Path(tmp)
            repo = root / 'checkout with spaces'
            for directory in ('bin', 'tools', 'lib', 'metadata'):
                shutil.copytree(ROOT / directory, repo / directory)
            bindir, cache, opt, old_opt, executables = (root / 'local bin', root / 'cache', root / 'toolshed opt',
                                                       root / 'old opt', root / 'toolshed exec')
            bindir.mkdir()
            (repo / 'lib/env.sh').write_text('\n'.join(
                f'{key}={shlex.quote(str(value))}' for key, value in (
                    ('TOOLSHED_BIN_DIR', bindir), ('TOOLSHED_EXEC_DIR', executables), ('TOOLSHED_OPT_DIR', opt),
                    ('TOOLSHED_LEGACY_OPT_DIR', old_opt), ('TOOLSHED_STATE_DIR', root / 'state'),
                    ('TOOLSHED_DOWNLOAD_DIR', cache), ('TOOLSHED_NVM_DIR', root / 'nvm'))) + '\n')
            for tool in (repo / 'tools').glob('*.sh'):
                if tool.name not in ('bun.sh',):
                    tool.unlink()
            # bun 9.9.9 as an older Toolshed (or anyone) installed it: a regular file in the bin dir; its archive is cached.
            binary = b'#!/bin/sh\necho 9.9.9\n'
            bun_zip = cache / 'linux-x64/github.com/oven-sh/bun/releases/download/bun-v9.9.9/bun-linux-x64.zip'
            bun_zip.parent.mkdir(parents=True)
            with zipfile.ZipFile(bun_zip, 'w') as z:
                z.writestr('bun-linux-x64/bun', binary)
            (bindir / 'bun').write_bytes(binary)
            (bindir / 'bun').chmod(0o755)
            (repo / 'metadata/artifacts/bun.psv').write_text(
                'version|artifact|sha256|discovered_at\n9.9.9|/linux-x64/archive/zip|'
                + hashlib.sha256(bun_zip.read_bytes()).hexdigest() + '|2000-01-01T00:00:00Z\n')
            (repo / 'metadata/provenance/bun.json').unlink(missing_ok=True)
            # pkg 1.0.0 as an older Toolshed installed it: a package in the old opt dir, linked from the bin dir.
            (repo / 'tools/pkg.sh').write_text(
                "kind=opt\nurl='https://example.invalid/pkg-{version}.tar.gz'\nroot='pkg-{version}'\nlinks=bin/pkg\n"
                'tool_validate() { [ "$("$1/bin/pkg")" = "pkg $2" ]; }\n')
            package = root / 'src/pkg-1.0.0'
            (package / 'bin').mkdir(parents=True)
            (package / 'bin/pkg').write_text('#!/bin/sh\necho pkg 1.0.0\n')
            (package / 'bin/pkg').chmod(0o755)
            pkg_tar = cache / 'linux-x64/example.invalid/pkg-1.0.0.tar.gz'
            pkg_tar.parent.mkdir(parents=True)
            subprocess.run(['tar', '-czf', pkg_tar, '-C', package.parent, 'pkg-1.0.0'], check=True)
            (repo / 'metadata/artifacts/pkg.psv').write_text(
                'version|artifact|sha256|discovered_at\n1.0.0|/linux-x64/archive/tar.gz|'
                + hashlib.sha256(pkg_tar.read_bytes()).hexdigest() + '|2000-01-01T00:00:00Z\n')
            shutil.copytree(package, old_opt / 'pkg/1.0.0')
            (bindir / 'pkg').symlink_to(old_opt / 'pkg/1.0.0/bin/pkg')
            commands = root / 'commands'
            commands.mkdir()
            (commands / 'curl').write_text(f'#!/bin/sh\ntouch {shlex.quote(str(root / "network-called"))}\nexit 1\n')
            (commands / 'curl').chmod(0o755)
            env = dict(os.environ, PATH=f'{commands}:{os.environ["PATH"]}')
            result = subprocess.run([repo / 'bin/toolshed', 'update', '--offline'], cwd=root, env=env,
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn('pkg: moving 1.0.0', result.stdout)
            # A regular file in the bin dir is not Toolshed's, whoever wrote it: update leaves it alone...
            self.assertNotIn('bun:', result.stdout)
            self.assertFalse((bindir / 'bun').is_symlink())
            listing = subprocess.run([repo / 'bin/toolshed', 'installed', '--offline'], cwd=root, env=env,
                                     capture_output=True, text=True).stdout
            self.assertRegex(listing, r"(?m)^bun +- \(not Toolshed's: 9\.9\.9\)")
            self.assertIn(f'Old packages remain in {old_opt / "pkg"}', result.stdout)
            # ...and --force-update replaces it with a link to Toolshed's verified copy.
            result = subprocess.run([repo / 'bin/toolshed', 'install', '--force-update', 'bun'], cwd=root, env=env,
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(os.readlink(bindir / 'bun'), str(executables / 'bun'))
            self.assertEqual((executables / 'bun').read_bytes(), binary)
            self.assertEqual(os.readlink(bindir / 'pkg'), str(opt / 'pkg/1.0.0/bin/pkg'))
            self.assertTrue((old_opt / 'pkg/1.0.0').is_dir(), 'old package deleted')
            self.assertFalse((root / 'network-called').exists())
            result = subprocess.run([repo / 'bin/toolshed', 'update', '--offline'], cwd=root, env=env,
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertNotIn('moving', result.stdout)
            self.assertIn('bun: 9.9.9 is current', result.stdout)

    def test_select_pin_downgrade_and_release_time(self):
        with tempfile.TemporaryDirectory(prefix='toolshed select ') as tmp:
            root = Path(tmp)
            repo = root / 'checkout with spaces'
            for directory in ('bin', 'tools', 'lib', 'metadata'):
                shutil.copytree(ROOT / directory, repo / directory)
            (root / 'local bin').mkdir()
            (repo / 'lib/env.sh').write_text('\n'.join(
                f'{key}={shlex.quote(str(root / value))}' for key, value in (
                    ('TOOLSHED_BIN_DIR', 'local bin'), ('TOOLSHED_EXEC_DIR', 'toolshed exec'), ('TOOLSHED_OPT_DIR', 'opt'), ('TOOLSHED_STATE_DIR', 'state'),
                    ('TOOLSHED_DOWNLOAD_DIR', 'cache'), ('TOOLSHED_NVM_DIR', 'nvm'))) + '\n')
            now = subprocess.run(['date', '-u', '+%Y-%m-%dT%H:%M:%SZ'], capture_output=True, text=True).stdout.strip()
            (repo / 'metadata/artifacts/demo.psv').write_text(
                'version|artifact|sha256|discovered_at\n'
                f'1.0.0|/linux-x64/binary|{"a" * 64}|2026-11-01T00:00:00Z\n'
                f'2.0.0|/linux-x64/binary|{"b" * 64}|2026-11-15T00:00:00Z\n'
                f'3.0.0|/linux-x64/binary|{"c" * 64}|{now}\n')
            write_tool(repo, 'demo', 'executable=demo\n'
                       'tool_install() { local v; v=$(select_tool_version)\n'
                       '  mkdir -p "$TOOLSHED_EXEC_DIR"; printf "#!/bin/sh\\necho %s\\n" "$v" > "$TOOLSHED_EXEC_DIR/demo"; chmod +x "$TOOLSHED_EXEC_DIR/demo"; ln -sfn "$TOOLSHED_EXEC_DIR/demo" "$TOOLSHED_BIN_DIR/demo"; }\n')
            demo, pin = root / 'local bin/demo', root / 'state/pinned/demo'

            def toolshed(*args, ok=True):
                result = subprocess.run([repo / 'bin/toolshed', *args], cwd=root, capture_output=True, text=True)
                self.assertEqual(result.returncode == 0, ok, result.stdout + result.stderr)
                return result.stdout + result.stderr

            self.assertIn('pinned to 1.0.0 (version)', toolshed('install', 'demo@1.0.0'))
            self.assertEqual(pin.read_text(), '1.0.0|version\n')
            self.assertIn('pinned', toolshed('installed'))
            self.assertIn('demo: pinned to 1.0.0 (version); skipped (toolshed install --force-update demo unpins)', toolshed('update', '--delay-days', '0'))
            self.assertIn('echo 1.0.0', demo.read_text())
            # No delay by default: the newest recorded version.
            self.assertIn('run toolshed install --force-update demo to replace it with 3.0.0',
                          toolshed('install', 'demo', ok=False))
            self.assertIn('demo: unpinned', toolshed('install', '--force-update', '--delay-days', '8', 'demo'))
            self.assertIn('echo 2.0.0', demo.read_text())
            self.assertFalse(pin.exists())
            # Downgrade by timestamp: the default as of 2026-11-20 with an 8 day delay is 1.0.0.
            toolshed('install', '--force-update', '--as-of', '2026-11-20', '--delay-days', '8', 'demo')
            self.assertIn('echo 1.0.0', demo.read_text())
            self.assertEqual(pin.read_text(), '1.0.0|as-of=2026-11-20T00:00:00Z\n')
            toolshed('install', '--force-update', 'demo@3.0.0')
            # update --as-of moves back without pinning; a pinned tool is not touched.
            pin.unlink()
            toolshed('update', '--as-of', '2026-11-20T00:00:00Z', '--delay-days', '0')
            self.assertIn('echo 2.0.0', demo.read_text())
            self.assertFalse(pin.exists())
            toolshed('install', 'demo@2.0.0', ok=True)
            self.assertEqual(pin.read_text(), '2.0.0|version\n')
            toolshed('install', 'demo@9.x', ok=False)
            # A release selects as of its own time.
            (repo / 'VERSION').write_text('2026.11.20.00\n')
            def default():
                line, = [l for l in toolshed('available').splitlines() if l.startswith('demo ')]
                return line.split()[1]
            self.assertEqual(default(), '2.0.0')
            # A delay configured in env applies to every command.
            with (repo / 'lib/env.sh').open('a') as env:
                env.write('TOOLSHED_DELAY_DAYS=8\n')
            self.assertEqual(default(), '1.0.0')
            self.assertEqual((root / 'state/install.log').read_text().count('|version|installed'), 3)

    def test_installer_link_and_existing_command(self):
        with tempfile.TemporaryDirectory(prefix='toolshed installer ') as tmp:
            root = Path(tmp)
            repo = root / 'checkout with spaces'
            for directory in ('bin', 'tools', 'lib', 'metadata'):
                shutil.copytree(ROOT / directory, repo / directory)
            bindir = root / 'local bin'
            (repo / 'lib/env.sh').write_text('\n'.join(
                f'{key}={shlex.quote(str(root / value))}' for key, value in (
                    ('TOOLSHED_BIN_DIR', 'local bin'), ('TOOLSHED_EXEC_DIR', 'toolshed exec'), ('TOOLSHED_OPT_DIR', 'opt'), ('TOOLSHED_STATE_DIR', 'state'),
                    ('TOOLSHED_DOWNLOAD_DIR', 'cache'))) + '\n')
            installer = [repo / 'bin/toolshed', 'install', 'toolshed']
            for _ in range(2):
                result = subprocess.run(installer, cwd=root, capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)
            command = bindir / 'toolshed'
            self.assertEqual(command.resolve(), repo / 'bin/toolshed')
            result = subprocess.run([command, 'available'], cwd=root, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('bun', result.stdout)
            # A link into another checkout or release is replaced only with --force-update.
            other = root / 'release 2026.01.01.00/toolshed/bin/toolshed'
            command.unlink()
            command.symlink_to(other)
            result = subprocess.run(installer, cwd=root, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('install --force-update toolshed', result.stderr)
            self.assertEqual(os.readlink(command), str(other))
            forced = [repo / 'bin/toolshed', 'install', '--force-update', 'toolshed']
            result = subprocess.run(forced, cwd=root, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(command.resolve(), repo / 'bin/toolshed')
            command.unlink()
            command.write_text('existing command')
            for args in (installer, forced):
                result = subprocess.run(args, cwd=root, capture_output=True, text=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(command.read_text(), 'existing command')

    def test_installer_removes_only_own_old_shed_link(self):
        with tempfile.TemporaryDirectory(prefix='toolshed rename ') as tmp:
            root = Path(tmp)
            repo = root / 'checkout with spaces'
            for directory in ('bin', 'tools', 'lib', 'metadata'):
                shutil.copytree(ROOT / directory, repo / directory)
            bindir = root / 'local bin'
            bindir.mkdir()
            (repo / 'lib/env.sh').write_text('\n'.join(
                f'{key}={shlex.quote(str(root / value))}' for key, value in (
                    ('TOOLSHED_BIN_DIR', 'local bin'), ('TOOLSHED_EXEC_DIR', 'toolshed exec'), ('TOOLSHED_OPT_DIR', 'opt'), ('TOOLSHED_STATE_DIR', 'state'),
                    ('TOOLSHED_DOWNLOAD_DIR', 'cache'))) + '\n')
            installer = [repo / 'bin/toolshed', 'install', 'toolshed']
            old = bindir / 'shed'
            old.symlink_to(repo / 'bin/shed')
            result = subprocess.run(installer, cwd=root, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertFalse(old.is_symlink())
            (bindir / 'toolshed').unlink()
            old.write_text('hex editor')
            result = subprocess.run(installer, cwd=root, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(old.read_text(), 'hex editor')

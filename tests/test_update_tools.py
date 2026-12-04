import toolshed_env  # noqa: F401  (must come first: drops exported TOOLSHED_* variables)
import hashlib
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import io
import tarfile
import tempfile
import unittest
import zipfile

ROOT = Path(__file__).resolve().parents[1]

class UpdateTests(unittest.TestCase):
    def test_bun_update_and_repeat(self):
        with tempfile.TemporaryDirectory(prefix='bun update ') as temp:
            root = Path(temp)
            repo = root / 'repo with spaces'
            for directory in ('tools', 'lib', 'metadata'):
                shutil.copytree(ROOT / directory, repo / directory)
            (repo / 'lib/env.sh').write_text('\n'.join(f'{key}={shlex.quote(str(root / value))}' for key, value in [('TOOLSHED_DOWNLOAD_DIR','cache'), ('TOOLSHED_BIN_DIR', 'bin'), ('TOOLSHED_EXEC_DIR', 'toolshed exec'), ('TOOLSHED_OPT_DIR', 'opt'), ('TOOLSHED_STATE_DIR', 'state')]) + '\n')
            binary = b"#!/bin/sh\nprintf '1.5.0\\n'\n"
            archive = root / 'bun-linux-x64.zip'
            with zipfile.ZipFile(archive, 'w') as z:
                z.writestr('bun-linux-x64/bun', binary)
            digest = 'sha256:' + hashlib.sha256(archive.read_bytes()).hexdigest()
            # The curl stub serves the one archive for every platform; only the host's is extracted.
            release = {'tag_name':'bun-v1.5.0', 'draft':False, 'prerelease':False, 'assets':[{'name':archive.name, 'digest':digest}, {'name':'bun-linux-aarch64.zip', 'digest':digest}]}
            (root / 'release.json').write_text(json.dumps(release))
            commands = root / 'commands'
            commands.mkdir()
            curl = commands / 'curl'
            curl.write_text('''#!/bin/bash
[[ ! ${TOOLSHED_OVERRIDE_TOOL_VERSION+x} ]] || exit 9
while (($#)); do
 case $1 in https://*) url=$1 ;; --output) out=$2; shift ;; esac
 shift
done
[[ $url != https://raw.githubusercontent.com/* ]] || { printf 'license text\n' > "$out"; exit 0; }
if [[ $url == */latest ]]; then cp "$FIXTURE/release.json" "$out"; else cp "$FIXTURE/bun-linux-x64.zip" "$out"; fi
printf '192.0.2.10\\n%s\\n' "${url%/latest}/redirected"
tail -n +3 "$CERTS"
''')
            curl.chmod(0o755)
            env = dict(os.environ, PATH=f'{commands}:{os.environ["PATH"]}', FIXTURE=str(root),
                       CERTS=str(ROOT / 'tests/fixtures/tls/certs.peer'),
                       TOOLSHED_OVERRIDE_TOOL_VERSION='invalid-discovery-override')
            before = (repo / 'metadata/provenance/bun.json').read_text()
            for _ in range(2):
                result = subprocess.run([repo / 'lib/discover-tool.sh', 'bun'], cwd=root, env=env, capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)
            self.assertFalse((root / 'state').exists())
            self.assertFalse((root / 'bin/bun').exists())
            self.assertEqual(result.stdout.strip(), '1.5.0')
            metadata = (repo / 'metadata/artifacts/bun.psv').read_text()
            self.assertEqual(metadata.count('1.5.0|/linux-x64/archive/zip|'), 1)
            after = (repo / 'metadata/provenance/bun.json').read_text()
            self.assertTrue(after.startswith('{\n  "1.5.0/linux-aarch64": {'), after)
            self.assertIn('1.5.0|/linux-aarch64/archive/zip|', metadata)
            self.assertTrue(after.endswith(before[1:]), 'existing provenance lines changed')
            provenance = json.loads(after)['1.5.0/linux-x64']
            self.assertEqual(provenance['peer_ip'], '192.0.2.10')
            self.assertEqual(provenance['tls']['sha256'], '65ee1c15c5411d8d1468fd84fed215ad13df7b8d29b414c89765af2d9bc2f873')
            self.assertEqual(provenance['tls']['not_after'], '2095-05-01T02:04:06Z')
            self.assertEqual(provenance['checksum_url'], 'https://api.github.com/repos/oven-sh/bun/releases/latest')
            self.assertEqual(provenance['effective_url'], 'https://api.github.com/repos/oven-sh/bun/releases/redirected')
            rows = (repo / 'metadata/artifacts/bun.psv').read_text()
            self.assertIn('1.5.0|/linux-x64/archive/zip|' + hashlib.sha256(archive.read_bytes()).hexdigest() + '|' + provenance['discovered_at'], rows)

    def test_kubernetes_discovery_and_install_from_cache(self):
        with tempfile.TemporaryDirectory(prefix='kubernetes discovery ') as temp:
            root = Path(temp)
            repo = root / 'repo'
            for directory in ('tools', 'lib', 'metadata'):
                shutil.copytree(ROOT / directory, repo / directory)
            (repo / 'lib/env.sh').write_text('\n'.join(f'{key}={shlex.quote(str(root / value))}' for key, value in [('TOOLSHED_DOWNLOAD_DIR', 'cache'), ('TOOLSHED_BIN_DIR', 'bin'), ('TOOLSHED_EXEC_DIR', 'toolshed exec'), ('TOOLSHED_OPT_DIR', 'opt'), ('TOOLSHED_STATE_DIR', 'state')]) + '\n')
            commands = root / 'commands'
            commands.mkdir()
            curl = commands / 'curl'
            curl.write_text("""#!/bin/bash
while (($#)); do
 case $1 in https://*) url=$1 ;; --output) out=$2; shift ;; esac
 shift
done
[[ $url != https://raw.githubusercontent.com/* ]] || { printf 'license text\n' > "$out"; exit 0; }
if [[ $url == */latest ]]; then cp "$FIXTURE/release.json" "$out"; else cp "$FIXTURE/${url##*/}" "$out"; fi
""")
            curl.chmod(0o755)
            env = dict(os.environ, PATH=f'{commands}:{os.environ["PATH"]}', FIXTURE=str(root))
            for tool, version in [('kubectl', '1.35.1'), ('helm', '3.20.1')]:
                with self.subTest(tool=tool):
                    (root / 'release.json').write_text(json.dumps({'tag_name': 'v' + version, 'draft': False, 'prerelease': False}))
                    if tool == 'kubectl':
                        asset = 'kubectl'
                        (root / asset).write_bytes(f"#!/bin/sh\nprintf 'Client Version: v{version}\\n'\n".encode())
                    else:
                        asset = f'helm-v{version}-linux-amd64.tar.gz'
                        binary = f"#!/bin/sh\nprintf 'v{version}+test\\n'\n".encode()
                        for arch in ('amd64', 'arm64'):
                            name = f'helm-v{version}-linux-{arch}.tar.gz'
                            with tarfile.open(root / name, 'w:gz') as tar:
                                member = tarfile.TarInfo(f'linux-{arch}/helm')
                                member.size = len(binary)
                                tar.addfile(member, io.BytesIO(binary))
                            digest = hashlib.sha256((root / name).read_bytes()).hexdigest()
                            (root / (name + '.sha256sum')).write_text(f'{digest}  {name}\n')
                    # kubectl's URL ends in kubectl for both platforms, so the stub serves one file for both.
                    digest = hashlib.sha256((root / asset).read_bytes()).hexdigest()
                    checksum_name = asset + ('.sha256' if tool == 'kubectl' else '.sha256sum')
                    (root / checksum_name).write_text(digest + ('' if tool == 'kubectl' else '  ' + asset) + '\n')
                    for _ in range(2):
                        result = subprocess.run([repo / 'lib/discover-tool.sh', tool], env=env, capture_output=True, text=True)
                        self.assertEqual(result.returncode, 0, result.stderr)
                        self.assertEqual(result.stdout.strip(), version)
                    self.assertFalse((root / 'state/installed' / tool).exists())
                    metadata = (repo / 'metadata/artifacts' / f'{tool}.psv').read_text()
                    self.assertEqual(metadata.count(f'{version}|/linux-x64/'), 1)
                    self.assertEqual(metadata.count(f'{version}|/linux-aarch64/'), 1)
                    env['TOOLSHED_OVERRIDE_TOOL_VERSION'] = version
                    curl.rename(commands / 'curl.disabled')
                    result = subprocess.run([repo / 'lib/install-tool.sh', tool], env=env, capture_output=True, text=True)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertTrue((root / 'bin' / tool).is_file())
                    (commands / 'curl.disabled').rename(curl)
                    del env['TOOLSHED_OVERRIDE_TOOL_VERSION']
                    (root / checksum_name).write_text('0' * 64 + ('' if tool == 'kubectl' else '  ' + asset) + '\n')
                    before = (repo / 'metadata/artifacts' / f'{tool}.psv').read_bytes()
                    result = subprocess.run([repo / 'lib/discover-tool.sh', tool], env=env, capture_output=True, text=True)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertEqual((repo / 'metadata/artifacts' / f'{tool}.psv').read_bytes(), before)

    def test_kind_and_clusterctl_discovery(self):
        with tempfile.TemporaryDirectory(prefix='cluster discovery ') as temp:
            root = Path(temp)
            repo = root / 'repo'
            for directory in ('tools', 'lib', 'metadata'):
                shutil.copytree(ROOT / directory, repo / directory)
            (repo / 'lib/env.sh').write_text('\n'.join(f'{key}={shlex.quote(str(root / value))}' for key, value in [('TOOLSHED_DOWNLOAD_DIR', 'cache'), ('TOOLSHED_BIN_DIR', 'bin'), ('TOOLSHED_EXEC_DIR', 'toolshed exec'), ('TOOLSHED_OPT_DIR', 'opt'), ('TOOLSHED_STATE_DIR', 'state')]) + '\n')
            commands = root / 'commands'
            commands.mkdir()
            curl = commands / 'curl'
            curl.write_text("""#!/bin/bash
while (($#)); do
 case $1 in https://*) url=$1 ;; --output) out=$2; shift ;; esac
 shift
done
[[ $url != https://raw.githubusercontent.com/* ]] || { printf 'license text\n' > "$out"; exit 0; }
if [[ $url == */latest ]]; then cp "$FIXTURE/release.json" "$out"; else cp "$FIXTURE/${url##*/}" "$out"; fi
""")
            curl.chmod(0o755)
            env = dict(os.environ, PATH=f'{commands}:{os.environ["PATH"]}', FIXTURE=str(root))
            for tool, version in [('kind', '0.31.0'), ('clusterctl', '1.12.0')]:
                with self.subTest(tool=tool):
                    asset = f'{tool}-linux-amd64'
                    output = f'kind v{version} go1.24 linux/amd64' if tool == 'kind' else f'v{version}'
                    (root / asset).write_bytes(f"#!/bin/sh\nprintf '{output}\\n'\n".encode())
                    (root / f'{tool}-linux-arm64').write_bytes(b'arm64 executable\n')
                    digest = hashlib.sha256((root / asset).read_bytes()).hexdigest()
                    arm_digest = hashlib.sha256(b'arm64 executable\n').hexdigest()
                    release = {'tag_name': 'v' + version, 'draft': False, 'prerelease': False, 'assets': [{'name': asset, 'digest': 'sha256:' + digest}, {'name': f'{tool}-linux-arm64', 'digest': 'sha256:' + arm_digest}]}
                    (root / 'release.json').write_text(json.dumps(release))
                    for _ in range(2):
                        result = subprocess.run([repo / 'lib/discover-tool.sh', tool], env=env, capture_output=True, text=True)
                        self.assertEqual(result.returncode, 0, result.stderr)
                        self.assertEqual(result.stdout.strip(), version)
                    self.assertFalse((root / 'state/installed' / tool).exists())
                    self.assertEqual((repo / 'metadata/artifacts' / f'{tool}.psv').read_text().count(f'{version}|/linux-x64/'), 1)
                    self.assertIn(f'{version}|/linux-aarch64/binary|{arm_digest}|', (repo / 'metadata/artifacts' / f'{tool}.psv').read_text())
                    env['TOOLSHED_OVERRIDE_TOOL_VERSION'] = version
                    curl.rename(commands / 'curl.disabled')
                    result = subprocess.run([repo / 'lib/install-tool.sh', tool], env=env, capture_output=True, text=True)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    (commands / 'curl.disabled').rename(curl)
                    del env['TOOLSHED_OVERRIDE_TOOL_VERSION']
                    release['assets'][0]['digest'] = 'sha256:' + '0' * 64
                    (root / 'release.json').write_text(json.dumps(release))
                    before = (repo / 'metadata/artifacts' / f'{tool}.psv').read_bytes()
                    result = subprocess.run([repo / 'lib/discover-tool.sh', tool], env=env, capture_output=True, text=True)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertEqual((repo / 'metadata/artifacts' / f'{tool}.psv').read_bytes(), before)

    def test_controller_release_discovery_verifies_and_installs(self):
        with tempfile.TemporaryDirectory(prefix='controller discovery ') as temp:
            root = Path(temp)
            repo = root / 'repo'
            for directory in ('tools', 'lib', 'metadata'):
                shutil.copytree(ROOT / directory, repo / directory)
            (repo / 'lib/env.sh').write_text('\n'.join(f'{key}={shlex.quote(str(root / value))}' for key, value in [('TOOLSHED_DOWNLOAD_DIR', 'cache'), ('TOOLSHED_BIN_DIR', 'bin'), ('TOOLSHED_EXEC_DIR', 'toolshed exec'), ('TOOLSHED_OPT_DIR', 'opt'), ('TOOLSHED_STATE_DIR', 'state')]) + '\n')
            commands = root / 'commands'
            commands.mkdir()
            curl = commands / 'curl'
            curl.write_text("""#!/bin/bash
while (($#)); do
 case $1 in https://*) url=$1 ;; --output) out=$2; shift ;; esac
 shift
done
[[ $url != https://raw.githubusercontent.com/* ]] || { printf 'license text\n' > "$out"; exit 0; }
if [[ $url == */latest ]]; then cp "$FIXTURE/release.json" "$out"; else cp "$FIXTURE/${url##*/}" "$out"; fi
""")
            curl.chmod(0o755)
            env = dict(os.environ, PATH=f'{commands}:{os.environ["PATH"]}', FIXTURE=str(root))
            version = '0.24.0'
            asset = 'controller-gen-linux-amd64'
            (root / asset).write_bytes(b"#!/bin/sh\nprintf 'Version: v0.24.0\\n'\n")
            (root / 'controller-gen-linux-arm64').write_bytes(b'arm64 executable\n')
            digest = hashlib.sha256((root / asset).read_bytes()).hexdigest()
            arm_digest = hashlib.sha256(b'arm64 executable\n').hexdigest()
            release = {'tag_name': 'v' + version, 'draft': False, 'prerelease': False, 'assets': [{'name': asset, 'digest': 'sha256:' + digest}, {'name': 'controller-gen-linux-arm64', 'digest': 'sha256:' + arm_digest}]}
            (root / 'release.json').write_text(json.dumps(release))
            for _ in range(2):
                result = subprocess.run([repo / 'lib/discover-tool.sh', 'controller-gen'], env=env, capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)
            self.assertFalse((root / 'state').exists())
            self.assertEqual((repo / 'metadata/artifacts/controller-gen.psv').read_text().count('0.24.0|/linux-x64/binary|'), 1)
            env['TOOLSHED_OVERRIDE_TOOL_VERSION'] = version
            curl.rename(commands / 'curl.disabled')
            result = subprocess.run([repo / 'lib/install-tool.sh', 'controller-gen'], env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            (commands / 'curl.disabled').rename(curl)
            del env['TOOLSHED_OVERRIDE_TOOL_VERSION']
            release['assets'][0]['digest'] = 'sha256:' + '0' * 64
            (root / 'release.json').write_text(json.dumps(release))
            before = (repo / 'metadata/artifacts/controller-gen.psv').read_bytes()
            result = subprocess.run([repo / 'lib/discover-tool.sh', 'controller-gen'], env=env, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual((repo / 'metadata/artifacts/controller-gen.psv').read_bytes(), before)

    def test_vegeta_update_records_all_platforms(self):
        with tempfile.TemporaryDirectory(prefix='vegeta update ') as temp:
            root = Path(temp)
            repo = root / 'repo'
            for directory in ('tools', 'lib', 'metadata'):
                shutil.copytree(ROOT / directory, repo / directory)
            (repo / 'lib/env.sh').write_text('\n'.join(f'{key}={shlex.quote(str(root / value))}' for key, value in [('TOOLSHED_DOWNLOAD_DIR','cache'), ('TOOLSHED_BIN_DIR', 'bin'), ('TOOLSHED_EXEC_DIR', 'toolshed exec'), ('TOOLSHED_OPT_DIR', 'opt'), ('TOOLSHED_STATE_DIR', 'state')]) + '\n')
            binary = b"#!/bin/sh\nprintf 'Version: v12.14.0\\n'\n"
            assets = []
            for platform in ('linux_amd64', 'linux_arm64', 'darwin_amd64', 'darwin_arm64'):
                archive = root / f'vegeta_12.14.0_{platform}.tar.gz'
                with tarfile.open(archive, 'w:gz') as tar:
                    member = tarfile.TarInfo('vegeta')
                    member.size = len(binary)
                    tar.addfile(member, io.BytesIO(binary))
                assets.append({'name':archive.name, 'digest':'sha256:' + hashlib.sha256(archive.read_bytes()).hexdigest()})
            (root / 'release.json').write_text(json.dumps({'tag_name':'v12.14.0', 'draft':False, 'prerelease':False, 'assets':assets}))
            commands = root / 'commands'
            commands.mkdir()
            curl = commands / 'curl'
            curl.write_text('''#!/bin/bash
while (($#)); do
 case $1 in https://*) url=$1 ;; --output) out=$2; shift ;; esac
 shift
done
[[ $url != https://raw.githubusercontent.com/* ]] || { printf 'license text\n' > "$out"; exit 0; }
if [[ $url == */latest ]]; then cp "$FIXTURE/release.json" "$out"; else cp "$FIXTURE/${url##*/}" "$out"; fi
''')
            curl.chmod(0o755)
            env = dict(os.environ, PATH=f'{commands}:{os.environ["PATH"]}', FIXTURE=str(root))
            result = subprocess.run([repo / 'lib/discover-tool.sh', 'vegeta'], cwd=root, env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('12.14.0|/license|', (repo / 'metadata/artifacts/vegeta.psv').read_text())
            digest = hashlib.sha256(b'license text\n').hexdigest()
            self.assertEqual((repo / f'metadata/license/{digest}.name.txt').read_text(), 'mit\n')
            self.assertFalse((root / 'state').exists())
            self.assertFalse((root / 'bin/vegeta').exists())
            for platform in ('linux-x64', 'linux-aarch64', 'darwin-x64', 'darwin-aarch64'):
                self.assertIn(f'12.14.0|/{platform}/archive/tar.gz|', (repo / 'metadata/artifacts/vegeta.psv').read_text())
            metadata = repo / 'metadata/artifacts/vegeta.psv'
            lines = metadata.read_text().splitlines(keepends=True)
            lines = [line for line in lines if '12.14.0|/linux-x64/' not in line]
            lines = [line.replace(next(a['digest'][7:] for a in assets if 'darwin_arm64' in a['name']), '0' * 64)
                     if '12.14.0|/darwin-aarch64/' in line else line for line in lines]
            metadata.write_text(''.join(lines))
            before = metadata.read_bytes()
            self.assertFalse((root / 'bin/vegeta').exists())
            result = subprocess.run([repo / 'lib/discover-tool.sh', 'vegeta'], cwd=root, env=env, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('Conflicting archive metadata', result.stderr)
            self.assertEqual(metadata.read_bytes(), before)
            self.assertFalse((root / 'state').exists())
            self.assertFalse((root / 'bin/vegeta').exists())

    def test_h2load_source_build_discovery_and_install(self):
        with tempfile.TemporaryDirectory(prefix='h2load build ') as temp:
            root = Path(temp)
            repo = root / 'repo'
            for directory in ('tools', 'lib', 'metadata'):
                shutil.copytree(ROOT / directory, repo / directory)
            (repo / 'lib/env.sh').write_text('\n'.join(f'{key}={shlex.quote(str(root / value))}' for key, value in [('TOOLSHED_DOWNLOAD_DIR','cache'), ('TOOLSHED_BIN_DIR', 'bin'), ('TOOLSHED_EXEC_DIR', 'toolshed exec'), ('TOOLSHED_OPT_DIR', 'opt dir'), ('TOOLSHED_STATE_DIR', 'state')]) + '\n')
            # A fake source tree: configure counts builds, src's Makefile writes an h2load that prints its version.
            files = {
                'configure': '#!/bin/sh\necho build >> "$FIXTURE/builds"\n',
                'lib/Makefile': 'all:\n\t@true\n',
                'third-party/Makefile': 'all:\n\t@true\n',
                'src/Makefile': 'h2load:\n\t@test -z "$$FAIL_BUILD"\n\t@printf \'#!/bin/sh\\necho "h2load nghttp2/9.9.0"\\n\' > h2load\n\t@chmod +x h2load\n',
                'src/h2load.cc': '',
                'doc/h2load.1': '.TH H2LOAD\n',
                'COPYING': 'license text\n',
            }
            archive = root / 'nghttp2-9.9.0.tar.gz'
            with tarfile.open(archive, 'w:gz') as tar:
                for name, text in files.items():
                    member = tarfile.TarInfo(f'nghttp2-9.9.0/{name}')
                    member.size = len(text.encode())
                    member.mode = 0o755 if name == 'configure' else 0o644
                    tar.addfile(member, io.BytesIO(text.encode()))
            assets = [{'name':archive.name, 'digest':'sha256:' + hashlib.sha256(archive.read_bytes()).hexdigest()}]
            (root / 'release.json').write_text(json.dumps({'tag_name':'v9.9.0', 'draft':False, 'prerelease':False, 'assets':assets}))
            commands = root / 'commands'
            commands.mkdir()
            (commands / 'curl').write_text('''#!/bin/bash
[[ -z ${OFFLINE:-} ]] || exit 7
while (($#)); do
 case $1 in https://*) url=$1 ;; --output) out=$2; shift ;; esac
 shift
done
[[ $url != https://raw.githubusercontent.com/* ]] || { printf 'license text\n' > "$out"; exit 0; }
if [[ $url == */latest ]]; then cp "$FIXTURE/release.json" "$out"; else cp "$FIXTURE/${url##*/}" "$out"; fi
''')
            (commands / 'fake-c++').write_text('#!/bin/sh\nexit 0\n')
            for command in commands.iterdir():
                command.chmod(0o755)
            env = dict(os.environ, PATH=f'{commands}:{os.environ["PATH"]}', FIXTURE=str(root), CXX='fake-c++')
            result = subprocess.run([repo / 'lib/discover-tool.sh', 'h2load'], cwd=root, env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout.strip(), '9.9.0')
            table = (repo / 'metadata/artifacts/h2load.psv').read_text()
            self.assertIn(f'9.9.0|/linux-x64/archive/tar.gz|{assets[0]["digest"][7:]}|', table)
            self.assertIn(f'9.9.0|/linux-aarch64/archive/tar.gz|{assets[0]["digest"][7:]}|', table)
            self.assertIn('9.9.0|/license|', table)
            self.assertFalse((root / 'bin/h2load').exists())
            install = [repo / 'lib/install-tool.sh', 'h2load']
            env.update(TOOLSHED_OVERRIDE_TOOL_VERSION='9.9.0', OFFLINE='1')
            home = root / 'opt dir/h2load/9.9.0'
            result = subprocess.run(install, cwd=repo, env=dict(env, FAIL_BUILD='1'), capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('Cannot build h2load', result.stderr)
            self.assertFalse(home.exists())
            self.assertFalse((root / 'bin/h2load').exists())
            for _ in range(2):
                result = subprocess.run(install, cwd=repo, env=env, capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual((root / 'builds').read_text().count('build'), 3)
            self.assertEqual(sorted(str(p.relative_to(home)) for p in home.rglob('*') if p.is_file()),
                             ['COPYING', 'bin/h2load', 'share/man/man1/h2load.1'])
            self.assertEqual((root / 'bin/h2load').resolve(), (home / 'bin/h2load').resolve())
            output = subprocess.run([root / 'bin/h2load', '--version'], capture_output=True, text=True).stdout
            self.assertEqual(output.strip(), 'h2load nghttp2/9.9.0')
            shutil.rmtree(home)
            for cached in (root / 'cache').rglob('nghttp2-9.9.0.tar.gz'):
                cached.write_bytes(cached.read_bytes() + b'x')
            result = subprocess.run(install, cwd=repo, env=env, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(home.exists())

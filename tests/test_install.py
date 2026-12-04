"""Offline helper tests; set BUN_TEST_ARCHIVE for the real Bun smoke test."""

import toolshed_env  # noqa: F401  (must come first: drops exported TOOLSHED_* variables)
import hashlib
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import unittest
import zipfile


ROOT = Path(__file__).resolve().parents[1]


class InstallerTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="installer tests ")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.repo = self.root / "repository with spaces"
        for directory in ("tools", "lib", "metadata"):
            shutil.copytree(ROOT / directory, self.repo / directory)
        self.downloads = self.root / "download cache"
        self.bin = self.root / "destination bin"
        self.staging = self.root / "temporary staging"
        self.staging.mkdir()
        (self.repo / "lib/env.sh").write_text(
            f"TOOLSHED_DOWNLOAD_DIR={shlex.quote(str(self.downloads))}\n"
            f"TOOLSHED_BIN_DIR={shlex.quote(str(self.bin))}\n"
            f"TOOLSHED_EXEC_DIR={shlex.quote(str(self.root / 'toolshed exec'))}\n"
            f"TOOLSHED_OPT_DIR={shlex.quote(str(self.root / 'opt'))}\n"
            f"TOOLSHED_STATE_DIR={shlex.quote(str(self.root / 'state'))}\n"
            f"TOOLSHED_CLAUDE_SETTINGS={shlex.quote(str(self.root / 'home/.claude/settings.json'))}\n"
        )
        self.archive = self.root / "fixture.zip"
        with zipfile.ZipFile(self.archive, "w") as archive:
            archive.writestr("tool/bin/tool", "#!/bin/sh\nprintf '1.2.3\\n'\n")
            archive.writestr("../must-not-extract", "unrelated member")
        self.sha = hashlib.sha256(self.archive.read_bytes()).hexdigest()
        self.cache = self.downloads / "tool-1.2.3.zip"
        self.commands = self.root / "mock commands"
        self.commands.mkdir()
        curl = self.commands / "curl"
        curl.write_text(
            "#!/bin/bash\n"
            "printf 'called\\n' >> \"$CURL_CALLS\"\n"
            "while (( $# )); do\n"
            "  if [[ $1 == https://* ]]; then url=$1; fi\n"
            "  if [[ $1 == --output ]]; then output=$2; shift; fi\n"
            "  shift\n"
            "done\n"
            "source=$TEST_ARCHIVE\n"
            "if [[ ${SIGNED_RELEASE:-} ]]; then\n"
            "  case $url in\n"
            "    */latest) source=$SIGNED_RELEASE/latest ;;\n"
            "    */manifest.json) source=$SIGNED_RELEASE/manifest.json ;;\n"
            "    */manifest.json.sig) source=$SIGNED_RELEASE/manifest.json.sig ;;\n"
            "    */claude-code.asc) source=$SIGNED_RELEASE/key.asc ;;\n"
            "  esac\n"
            "fi\n"
            "mode=${DOWNLOAD_MODE:-valid}\n"
            "if [[ ${DOWNLOAD_MATCH:-} && $url != *\"$DOWNLOAD_MATCH\" ]]; then mode=valid; fi\n"
            "case $mode in\n"
            " valid) cp -- \"$source\" \"$output\" ;;\n"
            " corrupt) printf 'corrupt' > \"$output\" ;;\n"
            " fail) printf 'partial' > \"$output\"; exit 22 ;;\n"
            " interrupt) printf 'partial' > \"$output\"; kill -TERM \"$PPID\"; exit 143 ;;\n"
            "esac\n"
        )
        curl.chmod(0o755)
        self.calls = self.root / "curl calls"
        self.env = dict(
            os.environ,
            PATH=f"{self.commands}:{os.environ['PATH']}",
            TMPDIR=str(self.staging),
            TEST_LIBRARY=str(self.repo / "lib/install.sh"),
            TEST_ARCHIVE=str(self.archive),
            TEST_CACHE=str(self.cache),
            TEST_SHA=self.sha,
            CURL_CALLS=str(self.calls),
        )

    def run_helper(self, script, **environment):
        return subprocess.run(
            ["bash", "-c", 'set -euo pipefail; source "$TEST_LIBRARY"; toolshed_init; ' + script],
            cwd=self.root,
            env=dict(self.env, **environment),
            capture_output=True,
            text=True,
            timeout=30,
        )

    def download(self, **environment):
        return self.run_helper(
            'download_verified https://example.invalid/tool.zip "$TEST_SHA" "$TEST_CACHE"',
            **environment,
        )

    def assert_no_temporary_files(self):
        self.assertEqual(list(self.staging.iterdir()), [])
        for directory in (self.downloads, self.bin):
            if directory.exists():
                self.assertFalse([p for p in directory.iterdir() if p.name.startswith(".")])
                self.assertFalse([p for p in directory.rglob("*") if p.name.startswith(
                    (".download.", ".install.", ".link.", "dev-environment.")
                )])

    def test_download_and_cache_reuse(self):
        first = self.download()
        self.assertEqual(first.returncode, 0, first.stderr)
        self.assertEqual(self.cache.read_bytes(), self.archive.read_bytes())
        second = self.download(DOWNLOAD_MODE="fail")
        self.assertEqual(second.returncode, 0, second.stderr)
        self.assertEqual(self.calls.read_text().splitlines(), ["called"])
        self.assert_no_temporary_files()

    def test_corrupt_cache_is_rejected_without_downloading(self):
        self.downloads.mkdir()
        self.cache.write_bytes(b"corrupt")
        result = self.download()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("SHA-256 verification failed", result.stderr)
        self.assertFalse(self.calls.exists())

    def test_failed_downloads_are_never_cached(self):
        for mode in ("corrupt", "fail", "interrupt"):
            with self.subTest(mode=mode):
                result = self.download(DOWNLOAD_MODE=mode)
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse(self.cache.exists())
                self.assert_no_temporary_files()

    def test_staged_install_and_relative_symlink(self):
        result = self.run_helper(
            'extract_zip_member "$TEST_ARCHIVE" tool/bin/tool binary; '
            'verify_version "$binary" 1.2.3; '
            'install_binary "$binary" tool; install_symlink tool toolx'
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(os.readlink(self.bin / "toolx"), "tool")
        self.assertTrue(os.access(self.bin / "tool", os.X_OK))
        self.assertFalse((self.root / "must-not-extract").exists())
        self.assert_no_temporary_files()

    def test_extraction_and_version_errors_preserve_existing_binary(self):
        self.bin.mkdir()
        existing = self.bin / "tool"
        existing.write_text("existing installation")
        for member, version in (("missing-member", "1.2.3"), ("tool/bin/tool", "9.9.9")):
            with self.subTest(member=member, version=version):
                result = self.run_helper(
                    f'extract_zip_member "$TEST_ARCHIVE" {member} binary; '
                    f'verify_version "$binary" {version}; install_binary "$binary" tool'
                )
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(existing.read_text(), "existing installation")
                self.assert_no_temporary_files()

    def test_atomic_replacement_does_not_follow_destination_symlink(self):
        executables = self.root / "toolshed exec"
        executables.mkdir()
        other = self.root / "other executable"
        other.write_text("leave alone")
        (executables / "tool").symlink_to(other)
        result = self.run_helper(
            'extract_zip_member "$TEST_ARCHIVE" tool/bin/tool binary; '
            'install_binary "$binary" tool'
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse((executables / "tool").is_symlink())
        self.assertEqual(os.readlink(self.bin / "tool"), str(executables / "tool"))
        self.assertEqual(other.read_text(), "leave alone")
        self.assert_no_temporary_files()

    def test_unsupported_platform_is_rejected(self):
        result = self.run_helper("require_platform UnsupportedOS x86_64")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("requires UnsupportedOS x86_64", result.stderr)
        self.assertFalse(self.downloads.exists())

    def test_platform_asset_names_and_unsupported_hosts(self):
        uname = self.commands / "uname"
        uname.write_text('#!/bin/sh\ncase "$1" in -s) echo "$MOCK_OS";; -m) echo "$MOCK_ARCH";; esac\n')
        uname.chmod(0o755)
        getconf = self.commands / "getconf"
        getconf.write_text('#!/bin/sh\nexit "${MOCK_LIBC_STATUS:-0}"\n')
        getconf.chmod(0o755)
        cases = (
            ("Linux", "x86_64", "0", "linux-x64"),
            ("Linux", "amd64", "0", "linux-x64"),
            ("Linux", "aarch64", "0", "linux-aarch64"),
            ("Darwin", "arm64", "0", "darwin-aarch64"),
            ("Darwin", "x86_64", "0", "darwin-x64"),
            ("Linux", "riscv64", "0", None),
            ("UnknownOS", "x86_64", "0", None),
            ("Linux", "x86_64", "1", None),
        )
        for system, arch, libc_status, expected in cases:
            with self.subTest(system=system, arch=arch, libc_status=libc_status):
                result = self.run_helper(
                    "platform_string", MOCK_OS=system, MOCK_ARCH=arch,
                    MOCK_LIBC_STATUS=libc_status,
                )
                if expected:
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual(result.stdout.strip(), expected)
                else:
                    self.assertNotEqual(result.returncode, 0)
                    self.assertEqual(result.stdout, "")

    def test_unpinned_bun_platform_fails_before_download(self):
        uname = self.commands / "uname"
        uname.write_text('#!/bin/sh\ncase "$1" in -s) echo Darwin;; -m) echo arm64;; esac\n')
        uname.chmod(0o755)
        result = subprocess.run(
            [self.repo / "lib/install-tool.sh", "bun"], cwd=self.root,
            env=self.env, capture_output=True, text=True, timeout=30,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("No recorded bun version for darwin-aarch64", result.stderr)
        self.assertFalse(self.calls.exists())
        self.assertFalse(self.bin.exists())

    def test_unpinned_bun_version_fails_before_download(self):
        installer = [self.repo / "lib/install-tool.sh", "bun"]
        result = subprocess.run(
            installer, cwd=self.root, env=dict(self.env, TOOLSHED_OVERRIDE_TOOL_VERSION='9.9.9'),
            capture_output=True, text=True, timeout=30,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("No pinned bun checksum for 9.9.9/linux-x64", result.stderr)
        self.assertFalse(self.calls.exists())
        self.assertFalse(self.bin.exists())

    def test_additional_checksum_pair_selects_version_platform_and_binary(self):
        # A synthetic release tests table lookup without claiming a real ARM pin.
        binary = b"#!/bin/sh\nprintf '9.9.9\\n'\n"
        with zipfile.ZipFile(self.archive, "w") as archive:
            archive.writestr("bun-linux-aarch64/bun", binary)
        archive_digest = hashlib.sha256(self.archive.read_bytes()).hexdigest()
        binary_digest = hashlib.sha256(binary).hexdigest()
        installer = [self.repo / "lib/install-tool.sh", "bun"]
        with (self.repo / 'metadata/artifacts/bun.psv').open('a') as f:
            f.write(f'9.9.9|/linux-aarch64/archive/zip|{archive_digest}|\n')
        uname = self.commands / "uname"
        uname.write_text('#!/bin/sh\ncase "$1" in -s) echo Linux;; -m) echo aarch64;; esac\n')
        uname.chmod(0o755)
        result = subprocess.run(
            installer, cwd=self.root, env=dict(self.env, TOOLSHED_OVERRIDE_TOOL_VERSION='9.9.9'),
            capture_output=True, text=True, timeout=30,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.root / "state/installed/bun").read_text(), "9.9.9\n")
        log = (self.root / "state/install.log").read_text().splitlines()
        self.assertEqual(log[0], "time|tool|version|platform|selection|result")
        self.assertRegex(log[1], r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ\|bun\|9\.9\.9\|linux-aarch64\|override\|installed$")
        self.assertEqual((self.bin / "bun").read_bytes(), binary)
        self.assertEqual((self.downloads / "linux-aarch64/github.com/oven-sh/bun/releases/download/bun-v9.9.9/bun-linux-aarch64.zip").read_bytes(), self.archive.read_bytes())
        self.assert_no_temporary_files()

    def test_binary_identity_uses_digest_and_executable_permission(self):
        executables = self.root / "toolshed exec"
        executables.mkdir()
        installed = executables / "tool"
        with zipfile.ZipFile(self.archive) as archive:
            installed.write_bytes(archive.read("tool/bin/tool"))
        digest = hashlib.sha256(installed.read_bytes()).hexdigest()
        installed.chmod(0o755)
        result = self.run_helper(f"binary_is_installed tool {digest}")
        self.assertEqual(result.returncode, 0, result.stderr)
        installed.chmod(0o644)
        self.assertNotEqual(self.run_helper(f"binary_is_installed tool {digest}").returncode, 0)
        installed.chmod(0o755)
        with installed.open("a") as binary:
            binary.write("# modified, same version output\n")
        self.assertNotEqual(self.run_helper(f"binary_is_installed tool {digest}").returncode, 0)
        # A link in the executable directory is never Toolshed's file, even to the right bytes.
        good = self.root / "good copy"
        with zipfile.ZipFile(self.archive) as archive:
            good.write_bytes(archive.read("tool/bin/tool"))
        good.chmod(0o755)
        installed.unlink()
        installed.symlink_to(good)
        self.assertNotEqual(self.run_helper(f"binary_is_installed tool {digest}").returncode, 0)

    def test_version_selection_and_invalid_override(self):
        # With a delay, the default is the newest recorded version known for that long, else the oldest recorded one.
        select = 'source "${TEST_LIBRARY%/*}/tool.sh"; tool_settings bun; TOOLSHED_DELAY_DAYS=8 select_tool_version'
        undelayed = 'source "${TEST_LIBRARY%/*}/tool.sh"; tool_settings bun; select_tool_version'
        table = self.repo / 'metadata/artifacts/bun.psv'
        recent = subprocess.run(['date', '-u', '-d', '-1 day', '+%Y-%m-%dT%H:%M:%SZ'],
                                capture_output=True, text=True, check=True).stdout.strip()
        def records(*rows):
            table.write_text('version|artifact|sha256|discovered_at\n' + ''.join(
                f'{version}|/linux-x64/archive/zip|{"a" * 64}|{stamp}\n' for version, stamp in rows))
        records(('1.0.0', '2026-01-01T00:00:00Z'), ('1.1.0', '2026-01-02T00:00:00Z'), ('2.0.0', recent))
        self.assertEqual(self.run_helper(select).stdout.strip(), '1.1.0')
        self.assertEqual(self.run_helper(undelayed).stdout.strip(), '2.0.0')
        records(('2.0.0', recent), ('2.1.0', recent))
        self.assertEqual(self.run_helper(select).stdout.strip(), '2.0.0')
        records(('1.0.0', '2026-01-01T00:00:00Z'), ('2.0.0', '2026-01-02T00:00:00Z'))
        self.assertEqual(self.run_helper(select).stdout.strip(), '2.0.0')
        result = self.run_helper(select, TOOLSHED_OVERRIDE_TOOL_VERSION='9.9.9')
        self.assertEqual(result.stdout.strip(), '9.9.9')
        for invalid in ('', '../1.2.3', 'latest'):
            result = self.run_helper(select, TOOLSHED_OVERRIDE_TOOL_VERSION=invalid)
            self.assertNotEqual(result.returncode, 0)
        records()
        result = self.run_helper(select)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('No recorded bun version for linux-x64', result.stderr)

    def test_override_without_recorded_checksum_rejected_before_download(self):
        result = subprocess.run([self.repo / 'lib/install-tool.sh', 'bun'], cwd=self.root,
                                env=dict(self.env, TOOLSHED_OVERRIDE_TOOL_VERSION='9.9.9'),
                                capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('No pinned bun checksum', result.stderr)
        self.assertFalse(self.calls.exists())

    def test_binary_digest_failure_prevents_execution_and_replacement(self):
        self.bin.mkdir()
        installed = self.bin / "tool"
        installed.write_text("existing executable")
        result = self.run_helper(
            'extract_zip_member "$TEST_ARCHIVE" tool/bin/tool binary; '
            'verify_sha256 "$binary" ' + "0" * 64 + '; '
            'verify_version "$binary" 1.2.3; install_binary "$binary" tool'
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("SHA-256 verification failed", result.stderr)
        self.assertEqual(installed.read_text(), "existing executable")
        self.assert_no_temporary_files()

    def test_missing_prerequisite_is_reported(self):
        result = self.run_helper("_installer_require nonexistent-installer-utility")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Required utility not found", result.stderr)

    def test_cache_paths_distinguish_hosts_and_vendors_and_reject_unsafe_urls(self):
        for url in ("https://github.com/vendor-one/tool/releases/v1/file.zip",
                    "https://github.com/vendor-two/tool/releases/v1/file.zip",
                    "https://example.com/vendor-one/tool/releases/v1/file.zip"):
            result = self.run_helper(f"cache_path {url}")
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout.strip(), str(self.downloads / "linux-x64" / url.removeprefix("https://")))
        for url in ("https://example.com/a/../file", "https://example.com/a/file?x=1", "http://example.com/a/file"):
            result = self.run_helper(f"cache_path '{url}'")
            self.assertNotEqual(result.returncode, 0)

    def install_command(self, name, text):
        """An earlier Toolshed install of NAME: the file in the exec dir, linked from the bin dir."""
        executables = self.root / "toolshed exec"
        executables.mkdir(exist_ok=True)
        (executables / name).write_text(text)
        self.bin.mkdir(exist_ok=True)
        (self.bin / name).symlink_to(executables / name)

    def test_bun_checksum_failure_preserves_existing_installation(self):
        self.downloads.mkdir()
        cache = self.downloads / "github.com/oven-sh/bun/releases/download/bun-v1.4.4/bun-linux-x64.zip"
        cache.parent.mkdir(parents=True)
        cache.write_bytes(b"corrupt")
        self.install_command("bun", "previous Bun")
        result = subprocess.run(
            [self.repo / "lib/install-tool.sh", "bun"], cwd=self.root,
            env=self.env, capture_output=True, text=True, timeout=30,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("SHA-256 verification failed", result.stderr)
        self.assertEqual((self.bin / "bun").read_text(), "previous Bun")
        self.assert_no_temporary_files()

    def prepare_claude_fixture(self, version="2.1.322", record=True):
        # Discovery uses a signature mock; publisher signatures are verified by the
        # separate real-GPG test below, without private keys. Installs only use claude.psv.
        release = self.root / "signed release"
        release.mkdir(exist_ok=True)
        binary = f"#!/bin/sh\nprintf '{version} (Claude Code)\\n'\n".encode()
        (release / "claude").write_bytes(binary)
        (release / "latest").write_text(version)
        (release / "key.asc").write_text("31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE")
        digest = hashlib.sha256(binary).hexdigest()
        self.write_mock_manifest(release, {"version": version, "platforms": {
            platform: {"checksum": digest} for platform in ("linux-x64", "linux-arm64")
        }})
        table = self.repo / "metadata/artifacts/claude.psv"
        rows = "version|artifact|sha256|discovered_at\n"
        if record:
            rows += "".join(f"{version}|/{platform}/binary|{digest}|2026-01-01T00:00:00Z\n"
                            for platform in ("linux-aarch64", "linux-x64"))
        table.write_text(rows)
        gpg = self.commands / "gpg"
        gpg.write_text("""#!/usr/bin/env python3
import hashlib
import os
from pathlib import Path
import sys
if '--show-keys' in sys.argv:
    print('fpr:::::::::' + Path(sys.argv[-1]).read_text() + ':')
elif '--verify' in sys.argv:
    expected = Path(sys.argv[-2]).read_text()
    actual = hashlib.sha256(Path(sys.argv[-1]).read_bytes()).hexdigest()
    print('[GNUPG:] VALIDSIG ' + os.environ.get('GPG_SIGNER', '31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE'))
    sys.exit(0 if actual == expected else 1)
elif '--import' not in sys.argv:
    sys.exit(2)
""")
        gpg.chmod(0o755)
        self.env.update(HOME=str(self.root / "home"), SIGNED_RELEASE=str(release),
                        TEST_ARCHIVE=str(release / "claude"))
        return self.repo / "tools/claude.sh", release, binary

    def write_mock_manifest(self, release, manifest):
        data = json.dumps(manifest).encode()
        (release / "manifest.json").write_bytes(data)
        (release / "manifest.json.sig").write_text(hashlib.sha256(data).hexdigest())

    def run_claude(self, **environment):
        return subprocess.run(
            [self.repo / "lib/install-tool.sh", "claude"], cwd=self.root,
            env=dict(self.env, **environment), capture_output=True, text=True, timeout=30,
        )

    def discover_claude(self, **environment):
        return subprocess.run(
            [self.repo / "lib/discover-tool.sh", "claude"], cwd=self.root,
            env=dict(self.env, **environment), capture_output=True, text=True, timeout=30,
        )

    def test_real_gpg_signature_and_tampering_without_agent(self):
        fixtures = ROOT / "tests/fixtures/claude"
        data = self.root / "manifest.json"
        data.write_bytes((fixtures / "manifest.json").read_bytes())
        script = ('verify_gpg_signature "$MANIFEST" "$FIXTURES/manifest.json.sig" '
                  '"$FIXTURES/key.asc" "$FINGERPRINT"')
        environment = dict(MANIFEST=str(data), FIXTURES=str(fixtures),
                           FINGERPRINT="31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE")
        valid = self.run_helper(script, **environment)
        self.assertEqual(valid.returncode, 0, valid.stderr)
        self.assertNotIn("gpg:", valid.stderr)
        self.assertIn("Verified GPG signature of manifest.json: key "
                      "31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE (", valid.stderr)
        wrong_key = self.run_helper(script, **dict(environment, FINGERPRINT="0" * 40))
        self.assertNotEqual(wrong_key.returncode, 0)
        self.assertIn("Invalid signing key fingerprint", wrong_key.stderr)
        data.write_bytes(data.read_bytes() + b" ")
        tampered = self.run_helper(script, **environment)
        self.assertNotEqual(tampered.returncode, 0)
        self.assertIn("signature verification failed", tampered.stderr)
        self.assertIn("BAD signature", tampered.stderr)
        self.assert_no_temporary_files()

    def test_claude_discovery_records_signed_checksums_for_all_platforms(self):
        _, release, _ = self.prepare_claude_fixture()
        for version in ("../escape", "latest", "2.1.322/../../escape"):
            (release / "latest").write_text(version)
            result = self.discover_claude()
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("Invalid latest release version", result.stderr)
        _, _, binary = self.prepare_claude_fixture("2.1.323", record=False)
        result = self.discover_claude()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), "2.1.323")
        digest = hashlib.sha256(binary).hexdigest()
        rows = (self.repo / "metadata/artifacts/claude.psv").read_text()
        for platform in ("linux-x64", "linux-aarch64"):
            self.assertIn(f"2.1.323|/{platform}/binary|{digest}|", rows)
        self.assertIn("2.1.323|/license|", rows)
        provenance = json.loads((self.repo / "metadata/provenance/claude.json").read_text())
        self.assertEqual(provenance["2.1.323/linux-aarch64"]["checksum_url"],
                         "https://downloads.claude.ai/claude-code-releases/2.1.323/manifest.json")
        self.assertFalse((self.root / "state").exists())
        self.assertFalse(self.bin.exists())
        releases = self.downloads / "linux-x64/downloads.claude.ai/claude-code-releases/2.1.323"
        self.assertTrue((releases / "linux-x64/claude").exists())
        self.assertTrue((self.downloads / "linux-aarch64/downloads.claude.ai/claude-code-releases/2.1.323/linux-arm64/claude").exists())
        self.assertFalse((self.repo / "metadata/claude-versions").exists())
        again = self.discover_claude()
        self.assertEqual(again.returncode, 0, again.stderr)
        self.assertEqual((self.repo / "metadata/artifacts/claude.psv").read_text(), rows)
        self.assert_no_temporary_files()

    def test_claude_discovery_rejects_unverified_releases_without_recording(self):
        installer, release, binary = self.prepare_claude_fixture("2.1.323", record=False)
        original_script = installer.read_text()
        original_manifest = (release / "manifest.json").read_bytes()
        original_signature = (release / "manifest.json.sig").read_bytes()
        table = self.repo / "metadata/artifacts/claude.psv"
        recorded = table.read_text()
        cases = (
            ("fingerprint", "Invalid signing key fingerprint", {}),
            ("extra key", "not signed by the expected key", {"GPG_SIGNER": "0" * 40}),
            ("signature", "signature verification failed", {}),
            ("manifest version", "Signed manifest version", {}),
            ("manifest digest", "Invalid SHA-256", {}),
            ("binary", "SHA-256 verification failed", {}),
            ("version", "Unexpected claude version", {}),
        )
        for failure, message, environment in cases:
            with self.subTest(failure=failure):
                shutil.rmtree(self.downloads, ignore_errors=True)
                script = original_script
                (release / "manifest.json").write_bytes(original_manifest)
                (release / "manifest.json.sig").write_bytes(original_signature)
                (release / "claude").write_bytes(binary)
                if failure == "fingerprint":
                    script = script.replace("31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE", "0" * 40)
                elif failure == "signature":
                    (release / "manifest.json").write_bytes(original_manifest + b" ")
                elif failure.startswith("manifest"):
                    manifest = json.loads(original_manifest)
                    if failure == "manifest version":
                        manifest["version"] = "0.0.0"
                    else:
                        manifest["platforms"]["linux-x64"]["checksum"] = "invalid"
                    self.write_mock_manifest(release, manifest)
                elif failure == "binary":
                    (release / "claude").write_bytes(b"corrupt")
                elif failure == "version":
                    script = script.replace("version_match='{version} (Claude Code)'", "version_match='unexpected'")
                installer.write_text(script)
                result = self.discover_claude(**environment)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(message, result.stderr)
                self.assertEqual(table.read_text(), recorded)
                self.assertFalse((self.repo / "metadata/provenance/claude.json").exists()
                                 and "2.1.323" in (self.repo / "metadata/provenance/claude.json").read_text())
                self.assert_no_temporary_files()

    def test_claude_install_from_recorded_checksum_repeat_cache_and_modified_binary(self):
        _, release, binary = self.prepare_claude_fixture()
        settings = Path(self.env["HOME"]) / ".claude/settings.json"
        settings.parent.mkdir(parents=True)
        settings.write_text('{"theme": "dark", "env": {"OTHER": "keep"}}')
        settings.chmod(0o640)
        (release / "manifest.json.sig").write_text("installs never read the manifest")
        first = self.run_claude()
        self.assertEqual(first.returncode, 0, first.stderr)
        self.assertEqual(self.calls.read_text().splitlines(), ["called"])
        installed = self.bin / "claude"
        self.assertEqual(installed.read_bytes(), binary)
        self.assertTrue(os.access(installed, os.X_OK))
        self.assertEqual(json.loads(settings.read_text()), {
            "theme": "dark", "env": {"OTHER": "keep", "DISABLE_UPDATES": "1"},
        })
        self.assertEqual(settings.stat().st_mode & 0o777, 0o640)
        cache = self.downloads / "linux-x64/downloads.claude.ai/claude-code-releases/2.1.322/linux-x64/claude"
        self.assertEqual(cache.read_bytes(), binary)
        # Reinstall modified bytes from the cache without downloading.
        self.calls.unlink()
        installed.write_bytes(binary + b"# modified, same version\n")
        reinstall = self.run_claude()
        self.assertEqual(reinstall.returncode, 0, reinstall.stderr)
        self.assertIn("WARNING: installed claude differs", reinstall.stderr)
        self.assertEqual(installed.read_bytes(), binary)
        self.assertFalse(self.calls.exists())
        # A matching installation does not need the download cache.
        cache.unlink()
        before = installed.stat()
        repeat = self.run_claude()
        self.assertEqual(repeat.returncode, 0, repeat.stderr)
        self.assertEqual(installed.stat().st_ino, before.st_ino)
        self.assertFalse(self.calls.exists())
        self.assert_no_temporary_files()

    def test_claude_install_failures_preserve_existing_binary(self):
        installer, release, binary = self.prepare_claude_fixture()
        self.install_command("claude", "existing installation")
        installed = self.bin / "claude"
        original_script = installer.read_text()
        cases = (
            ("binary", "SHA-256 verification failed", {}),
            ("version", "Unexpected claude version", {}),
            ("unrecorded", "No pinned claude checksum for 9.9.9/linux-x64", {"TOOLSHED_OVERRIDE_TOOL_VERSION": "9.9.9"}),
        )
        for failure, message, environment in cases:
            with self.subTest(failure=failure):
                shutil.rmtree(self.downloads, ignore_errors=True)
                (release / "claude").write_bytes(b"corrupt" if failure == "binary" else binary)
                installer.write_text(original_script.replace("version_match='{version} (Claude Code)'", "version_match='other'")
                                     if failure == "version" else original_script)
                result = self.run_claude(**environment)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(message, result.stderr)
                self.assertEqual(installed.read_text(), "existing installation")
                self.assert_no_temporary_files()

    def test_claude_corrupt_cache_is_rejected(self):
        self.prepare_claude_fixture()
        first = self.run_claude()
        self.assertEqual(first.returncode, 0, first.stderr)
        installed = self.bin / "claude"
        installed.write_text("existing installation")
        cache = self.downloads / "linux-x64/downloads.claude.ai/claude-code-releases/2.1.322/linux-x64/claude"
        cache.write_bytes(b"corrupt")
        # Bytes of unknown version are only replaced when forced; the corrupt cache must still be rejected.
        refused = self.run_claude()
        self.assertNotEqual(refused.returncode, 0)
        self.assertIn("--force-update", refused.stderr)
        result = self.run_claude(TOOLSHED_FORCE_UPDATE='1')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("SHA-256 verification failed", result.stderr)
        self.assertEqual(installed.read_text(), "existing installation")
        self.assert_no_temporary_files()

    def test_claude_fresh_install_uses_cache_offline(self):
        self.prepare_claude_fixture()
        first = self.run_claude()
        self.assertEqual(first.returncode, 0, first.stderr)
        installed = self.bin / 'claude'
        original = installed.read_bytes()
        installed.unlink()
        self.calls.unlink()
        offline = self.run_claude(DOWNLOAD_MODE='fail')
        self.assertEqual(offline.returncode, 0, offline.stderr)
        self.assertEqual(installed.read_bytes(), original)
        self.assertFalse(self.calls.exists())

    def test_claude_download_failure_and_interrupt_cleanup(self):
        self.prepare_claude_fixture()
        self.install_command("claude", "existing installation")
        installed = self.bin / "claude"
        for mode in ("fail", "interrupt"):
            with self.subTest(mode=mode):
                shutil.rmtree(self.downloads, ignore_errors=True)
                result = self.run_claude(DOWNLOAD_MODE=mode)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(installed.read_text(), "existing installation")
                self.assert_no_temporary_files()

    def test_claude_platform_mapping_and_unsupported_hosts(self):
        self.prepare_claude_fixture()
        uname = self.commands / "uname"
        uname.write_text('#!/bin/sh\ncase "$1" in -s) echo "$MOCK_OS";; -m) echo "$MOCK_ARCH";; esac\n')
        uname.chmod(0o755)
        for system, arch in (("Linux", "aarch64"), ("Darwin", "arm64")):
            with self.subTest(system=system, arch=arch):
                result = self.run_claude(MOCK_OS=system, MOCK_ARCH=arch)
                if system == "Linux":
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertTrue((self.downloads / "linux-aarch64/downloads.claude.ai/claude-code-releases/2.1.322/linux-arm64/claude").exists())
                else:
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn("No recorded claude version for darwin-aarch64", result.stderr)

    @unittest.skipUnless(os.environ.get("BUN_TEST_ARCHIVE"), "Set BUN_TEST_ARCHIVE to a real Bun archive")
    def test_real_bun_installation_and_repeat(self):
        self.downloads.mkdir()
        cache = self.downloads / "github.com/oven-sh/bun/releases/download/bun-v1.4.4/bun-linux-x64.zip"
        cache.parent.mkdir(parents=True)
        shutil.copyfile(os.environ["BUN_TEST_ARCHIVE"], cache)
        binary_stat = None
        for _ in range(2):
            result = subprocess.run(
                [self.repo / "lib/install-tool.sh", "bun"], cwd=self.root,
                env=self.env, capture_output=True, text=True, timeout=30,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertNotIn('WARNING:', result.stderr)
            self.assert_no_temporary_files()
            current_stat = (self.bin / "bun").stat()
            if binary_stat is not None:
                self.assertEqual(current_stat.st_ino, binary_stat.st_ino)
                self.assertEqual(current_stat.st_mtime_ns, binary_stat.st_mtime_ns)
                self.assertFalse(cache.exists())
            binary_stat = current_stat
            # A matching installed binary must work without its cache or alias.
            cache.unlink(missing_ok=True)
            if _ == 0:
                (self.bin / "bunx").unlink()
        self.assertTrue(os.access(self.bin / "bun", os.X_OK))
        self.assertEqual(os.readlink(self.bin / "bunx"), "bun")
        self.assertFalse(self.calls.exists())

        # An archive-backed install needs a verified archive even if Bun matches.
        migrated = self.downloads / 'linux-x64/github.com/oven-sh/bun/releases/download/bun-v1.4.4/bun-linux-x64.zip'
        migrated.unlink()
        before = (self.bin / 'bun').read_bytes()
        unavailable = subprocess.run([self.repo / 'lib/install-tool.sh', 'bun'], cwd=self.root,
                                     env=dict(self.env, DOWNLOAD_MODE='fail'), capture_output=True, text=True)
        self.assertNotEqual(unavailable.returncode, 0)
        self.assertEqual((self.bin / 'bun').read_bytes(), before)

        # Tampering must trigger reinstallation, even with an unchanged version.
        installed = self.bin / "bun"
        with installed.open("ab") as binary:
            binary.write(b"\nmodified\n")
        cache.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(os.environ["BUN_TEST_ARCHIVE"], cache)
        result = subprocess.run(
            [self.repo / "lib/install-tool.sh", "bun"], cwd=self.root,
            env=self.env, capture_output=True, text=True, timeout=30,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('WARNING: installed bun differs', result.stderr)
        self.assertEqual(
            hashlib.sha256(installed.read_bytes()).hexdigest(),
            "10702245766b225e70bbf6235fd6b47214fd94b4760d00ffaed8ab0df57ac235",
        )
        self.assert_no_temporary_files()

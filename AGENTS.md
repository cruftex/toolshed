# Reproducible development environment

Every installer must reproduce a specific tool version. Pin the version, use a version-specific download URL, and embed the
expected SHA-256 in `metadata/artifacts/<tool>.psv`.
Do not discover `latest` at installer runtime, run unpinned remote installation
scripts, or upgrade tools automatically. Explicit `TOOLSHED_OVERRIDE_TOOL_VERSION` selections must
use repository-recorded verification metadata.

## Downloads and verification

- Normal installs and updates must not contact external servers when all
  required downloads and verification materials are cached. This supports
  reliable CI, air-gapped installs, and reusable local tool repositories.
  Discovery may contact publishers to find and cache new releases.
  Exception: in a git checkout whose branch tracks an upstream, `toolshed update`, `available` and `installed` first
  run `git pull --ff-only` (`wants_pull`/`pull_checkout` in `lib/toolshed.sh`) to get the versions others recorded,
  then re-run the pulled code. A failed pull stops `update`; the read-only `available`/`installed` warn and use the
  local data. `--offline` or `TOOLSHED_OFFLINE` (`lib/env.sh`) skips the pull (and makes `toolshed discover` fail);
  `toolshed update TOOL@VERSION...` skips it when every named version is recorded (`version_recorded`). Installs
  never pull; release tarballs have no `.git` and never pull.

- Claude Code installs like every other tool, from the SHA-256 recorded in `metadata/artifacts/claude.psv`.
  Discovery takes those checksums from the release's versioned manifest only after authenticating it with
  Anthropic's GPG key fingerprint `31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE` and checking that the manifest
  version matches the release; it then downloads each supported platform's executable and verifies it before
  recording. Keep Claude's built-in updater disabled (`tool_after_install`) so upgrades happen through the
  verified installer.

- When adding or updating a tool, actually download each supported archive
  and calculate its SHA-256 locally. Compare it with the publisher's checksum when
  available. Discovery records the version, URL, digest and
  provenance; describe the smoke test and its result in the commit message.
- Verify SHA-256 before extraction or execution, including cached downloads.
  Reject mismatches; never replace the expected digest with an unchecked value
  obtained at installation time.
- For single-executable downloads, also pin the extracted executable's SHA-256,
  calculated from the verified test archive. Verify it before execution or
  installation. Check the installed executable's bytes and executable permission
  first; skip downloading, extracting, and replacing it when its digest matches.
  A version string alone is insufficient. Still repair missing entry-point links.
- Store archive and executable digests in Bash associative arrays named
  `archive_sha256` and `binary_sha256`, keyed by `<version>/<platform>` (for example,
  `1.4.4/linux-x64`). Select both using the selected version and detected platform.
  Reject missing entries before downloading or installing; never fall back to
  another version or platform. Add tested entries to support additional pairs.
- Without a selection, the version is derived from the recorded metadata (`default_version`/`select_tool_version`
  in `lib/tool.sh`): the newest version complete for the platform known at the reference time. The delay is optional
  (`delay_days`: `--delay-days`, `TOOLSHED_DELAY_DAYS` in `lib/env.sh`, default 0); with one, only versions discovered at
  least that many days before the reference time count, else the oldest recorded one. Never modify the checkout during installs or updates (apart from git's own pull above);
  `install_tool` records each installation in `TOOLSHED_STATE_DIR` (`installed/<tool>` and `install.log`, via
  `record_install`).
- Requirement: users must be able to select and pin a specific version (1) explicitly with `TOOL@VERSION` (or
  `TOOLSHED_OVERRIDE_TOOL_VERSION`), (2) by using another Toolshed release, whose defaults are fixed as of its commit
  time (`reference_time` reads `VERSION`), or (3) by a timestamp, `--as-of TIME` (`TOOLSHED_AS_OF`), meaning the
  default at that time: versions discovered later or without a discovery time do not count. Explicit selections
  pin the tool in `TOOLSHED_STATE_DIR/pinned/<tool>` (`record_pin`), never in the checkout; `toolshed update` skips
  pinned tools and an install without a selection unpins. Installs started by another tool's install
  (`TOOLSHED_INSTALL_PARENT`) and by `toolshed update` never change pins, except `toolshed update TOOL@VERSION`:
  an explicit selection like `toolshed install --force-update TOOL@VERSION`, so it pins.
- Keep caches version-specific. Download through temporary files and only promote
  verified files. Fail without replacing installed executables on download,
  checksum, extraction, or version-check errors.

## Local discovery metadata

- Discovery never modifies the checkout by default, so `git pull` does not clash: it records into
  `TOOLSHED_METADATA_DIR` (`lib/env.sh`, default `$TOOLSHED_STATE_DIR/metadata`), laid out like `metadata/`
  (`artifacts/`, `license/`, `provenance/`). `record_metadata_dir` (`lib/install.sh`) is the write target; unset (as
  in tests with their own `lib/env.sh`), it is the checkout's metadata. `toolshed discover --into-checkout` and
  `lib/discover-tool.sh --into-checkout` (the discovery workflow) set it to the checkout to commit results.
- Read artifact tables only through `artifact_rows TOOL` (`lib/install.sh`), never the PSV file directly: it merges
  the checkout's and the local table (`metadata_dirs`, the same directory read once). A key in both is one row with
  the checkout's values (its `discovered_at` wins), empty fields filled from the local row; a different digest or URL
  fails the whole table. Licenses are found with `license_file`. Writers (`record_checksums`, `store_license`,
  `record_provenance`) skip what the checkout already holds complete, so the local metadata only gains releases the
  checkout lacks. Local versions count for defaults like recorded ones. Releases (`scripts/build.sh`) only ship the checkout's metadata.

## Licenses

- Record each tool's license text as a `/license` artifact (`<component>/license` for extra components) in
  `metadata/artifacts/<tool>.psv`; discovery does this with `record_license` in `lib/update.sh`. The text is stored
  once as `metadata/license/<sha256>.txt`, with its short name (lowercase SPDX-style, for example `apache-2.0`,
  `gpl-2.0-classpath`, `oracle-nftc`) in `<sha256>.name.txt`. A changed license text for a recorded version fails discovery.

## Provenance

- `record_provenance` (`lib/provenance.sh`) writes `metadata/provenance/<tool>.json` in canonical order: newest
  version first (numeric), then platform, keys sorted within entries, `jq --indent 2`. A new release only adds lines
  at the top; an existing complete entry is never rewritten. Don't hand-edit the order.
- Each entry records the checksum source, effective URL, peer IP and the server's TLS certificate (`tls`: subject,
  issuer, serial, `not_before`/`not_after`, SHA-256 fingerprint, issuer certificate's fingerprint). Discovery
  downloads write `<file>.peer`: the remote IP, effective URL, then curl's `%{certs}` chain.

## Tool descriptors

- Each tool is described by one file, `tools/<tool>.sh`; there are no per-tool install or
  discover scripts. Install with `toolshed install <tool>` (or `lib/install-tool.sh <tool>`),
  discover with `toolshed discover <tool>` (or `lib/discover-tool.sh <tool>`).
- Descriptors hold top-level, single-line `key=value` settings (one shell word, quoted as
  needed) that `tool_settings` in `lib/tool.sh` reads without sourcing, plus optional hook functions. `kind` says
  where the tool goes: `bin` (one executable into `TOOLSHED_BIN_DIR`), `opt` (multi-file
  package in `$TOOLSHED_OPT_DIR/<tool>/<version>/` with linked entry points), or `scripted`
  (`tool_install`/`tool_discover` hooks do the work). Other keys: `repo`, `tag`, `url`,
  `asset`, `member`, `archive`, `root`, `home`, `links`, `default_links`, `executable`, `version_args`,
  `version_env`, `version_match`, `checksum`, `license`, `license_file`, `table`,
  `components`, `platforms`, `platform_names`, `version_prefix`, `version_scheme`, `detect`, `discover`, `verify`,
  `discover_version`, `release_versions`,
  `category`, `description`, `tags`, `strategy`. Use `strategy` to describe the destination of scripted installs. For bin and opt tools, the catalog derives the scheme from kind, home, and links.
  Each descriptor supplies one purpose category, a one-sentence description,
  and space-separated lowercase tags for the README catalog. Refresh it with `scripts/update-readme.sh`. Hooks: `tool_validate`, `tool_prepare`, `tool_vars`, `tool_before_install`,
  `tool_after_install`, `tool_latest`, `tool_license`, `tool_after_discovery`, `tool_install`, `tool_discover`,
  `tool_verify`.
- `toolshed version TOOL` prints the detected version (`installed_tool_version`); with `--verify` it runs
  `verify_tool` (`lib/tool.sh`): `bin` executables must match the recorded digest or the
  verified archive's member, `opt` packages must contain every file of the verified (and `tool_prepare`d) archive
  unchanged (extra files allowed), then `validate_tool` runs. `verify=version` (packages built from source) and
  scripted tools without a `tool_verify VERSION` hook only get the version check, reported on stderr. It never
  repairs; the error names `toolshed install --force-update TOOL`.
- When a download URL cannot be built from the version (such as a publisher build number), record it instead of
  pinning side files: `tool_latest` sets `discovered_url[<platform>]` (validated against the expected pattern) and
  discovery writes it to the optional fifth `url` column of `metadata/artifacts/<tool>.psv`. A recorded URL takes
  precedence over the `url` template; `url=recorded` requires one. `root='*'` takes an `opt` archive's single
  top-level directory as the package root.
- `version_scheme` says how a tool writes its versions; overrides, records, discovery and `toolshed` validate and parse
  versions with it (`version_valid`, `version_regex` in `lib/install.sh`; `version_in` in `lib/toolshed.sh`).
  `semver2` (default) is the SemVer 2.0.0 version core `X.Y.Z`, without pre-release or build parts. `jdk-jep322` is
  JEP 322 with three to five parts (`25.0.5.1`), GA recorded as `25.0.0`; JDKs print it without trailing zero parts
  (`jdk_display_version`). Every scheme is dotted numbers, so `sort -V` orders versions. Take versions from the
  publisher's own fields, not a lossy form such as Adoptium's `semver` field (`25.0.5+100000002` for 25.0.5.1). Add a
  scheme to `version_scheme_regex` when a product needs one, and document it in README's "Version schemes" section.
- Keep descriptors small and declarative; put reusable mechanics in `lib/install.sh`
  (primitives), `lib/tool.sh` (descriptor loading and the generic `bin`/`opt` flows),
  `lib/update.sh` (discovery), `lib/records.sh` (artifact-table lookups), `lib/provenance.sh` and `lib/toolshed.sh`
  (the `toolshed` commands and the README table of `scripts/update-readme.sh`). Prefer a new descriptor setting over a hook when several
  tools need the same behaviour.
- Parse command options with `parse_options ALLOWED ARGS...` (`lib/tool.sh`): options may come anywhere among the
  arguments; `install_options` is its install subset.
- Prefer Bash with standard utilities over inline Python: use `jq` for JSON, `awk` for PSV lookups,
  and `grep`/`sed`/`sort` for simple text or XML extraction, then validate results with Bash regexes.
  Keep Python only where it has a real advantage: PSV validation and writing (`lib/artifact_metadata.py`),
  NVM file replacement with rollback (`lib/replace-nvm.py`), and parsing that Bash cannot do well, such as
  HTML to text (the Oracle license in `tools/oracle-java25.sh`). `jq` is a discovery prerequisite; check it with `_installer_require jq`. Installs must not need jq: the
  only install-time use is `set_json_env` merging into an existing settings file (a new one is written with `json_string`).
- Library files only define functions and variables when sourced, so each function can be unit tested
  in a knockout.sh turbo suite. Entry points call `toolshed_init` (install) or `discovery_init` (discovery),
  which load `lib/env.sh` and install the cleanup and signal traps.
- The library loads `lib/env.sh`, owns temporary-file cleanup and signal traps, and
  provides platform, download, extraction, version, and installation helpers.
- Build GitHub asset names using `platform_string` (or run `lib/platform.sh`),
  which maps the host to Bun-style suffixes such as `linux-x64` and
  `darwin-aarch64`. Linux requires glibc. Other projects may use different naming
  conventions. Reject platforms without pinned, test-downloaded checksums; mapping
  a platform name does not imply that an installer supports it.
- Call staging helpers directly, not in command substitutions or subshells, so
  cleanup can track their temporary directories. Do not replace the library traps.
- Use the directories in `lib/env.sh`; its values are defaults (`NAME=${NAME:-default}`) that exported, non-empty
  `TOOLSHED_*` variables override. Tests must not inherit them: Python tests import `tests/toolshed_env.py` first
  and the Bash suites source `tests/knockout-tests/lib/helpers.sh`, which both drop them.
  As root (effective UID 0) `lib/env.sh` defaults to system-wide directories: `/usr/local/bin`, `/opt`,
  `/var/lib/toolshed` and `/var/cache/toolshed/downloads`; per-user settings (NVM, Claude) stay under `$HOME`.
  Do not invoke sudo or edit shell profiles.
  Users must put `TOOLSHED_BIN_DIR` on their `PATH` themselves. After installing, `toolshed install`/`update` (and
  `lib/install-tool.sh` run directly) call `warn_if_bin_dir_not_on_path` once, which prints a copy-paste command that
  adds the directory to `~/.bashrc` (idempotently) and to the current shell.
- Install self-contained, single-file executables directly into `TOOLSHED_BIN_DIR`.
  Install packages with multiple runtime files into
  `$TOOLSHED_OPT_DIR/<tool>/<version>/`, preserving their layout, and link their
  executable entry points into `TOOLSHED_BIN_DIR`.
- `TOOLSHED_OPT_DIR` defaults to `~/opt`, and to `/opt` as root; a non-root user may configure `/opt` for a
  system-wide installation with appropriate existing write permissions.
- Check prerequisites as needed, stage changes before replacing executables, and
  clean up temporary files on success, failure, or interruption.

## Pinned tools

| Tool | Version | Platform | Descriptor |
| --- | --- | --- | --- |
| Bun | 1.4.4 | Linux x86_64, glibc | `tools/bun.sh` |
| Eclipse Temurin Java | 25.0.5+8 (25.0.5.1+2 recorded) | Linux x86_64, glibc | `tools/java25.sh` |
| Oracle Java | 25.0.5 | Linux x86_64, glibc | `tools/oracle-java25.sh` |
| Eclipse Temurin Java | 8.0.514 (8u514-b01) | Linux x86_64, glibc | `tools/java8.sh` |
| h2load (nghttp2, built from source) | 1.71.0 | Linux x86_64, glibc | `tools/h2load.sh` |
| Node.js 16 | 16.20.2 | Linux x86_64, glibc | `tools/node16.sh` |
| Node.js 22 | 22.23.4, 22.23.5 | Linux x86_64, glibc | `tools/node22.sh` |
| Node.js 24 | 24.22.3, 24.23.0 | Linux x86_64, glibc | `tools/node24.sh` |
| Composer | 2.11.3 | Linux x86_64, glibc (needs PHP) | `tools/composer.sh` |

Bun's `bunx` entry point is a relative symlink to the `bun` executable.

## Default links

Commands that several release lines provide (`node`/`npm`/`npx` of node16, node22 and node24, `mvn` of maven39 and maven310)
go in `default_links`; each line's own command (`node16`, `mvn39`) goes in `links`. `claim_default_link`
(`lib/tool.sh`) gives a shared command to the first line installed and records the owner in
`TOOLSHED_STATE_DIR/defaults/<command>`; only `toolshed install --default TOOL` (`TOOLSHED_INSTALL_DEFAULT`, ignored for
dependencies and `toolshed update`) moves it. Never replace a file or link Toolshed did not install without `--default`.

## Discovering a specific version

`toolshed discover TOOL@VERSION` (`TOOLSHED_DISCOVER_VERSION`, read with `requested_discovery_version` in
`lib/update.sh`) records an older or skipped release, for example one a build still pins. Only descriptors with
`discover_version=yes` accept it, and their `tool_latest` must verify that the publisher lists that version.
Node lines (all in `$TOOLSHED_OPT_DIR/nodeNN/<version>`, none in NVM) use `node_latest` (nodejs.org's `index.json` and the release's `SHASUMS256.txt`); Composer checks the
Packagist GPG signature (fingerprint `161DFBE342889F01DDAC4E61CBB3D576F2A0946F`) and the published `.sha256sum`.

## Install guard

`install_tool` (`check_install_allowed` in `lib/tool.sh`) repairs the installed version but replaces a different one,
older, newer or unknown, only with `TOOLSHED_FORCE_UPDATE=1` (`toolshed install --force-update`, set by
`toolshed update` for its installs). There is no direction check: downgrades are allowed.

## Releases

`scripts/build.sh` writes install-only tarballs (`toolshed.tar.gz` and zstd `toolshed.tar.zst`, each with a `.sha256`,
top-level directory `toolshed/`) to `output/<version>/`, versioned `YYYY.MM.DD.HH` from the HEAD commit time in UTC;
`--dirty` builds from the working tree, marked `-dirty`. Only the directory (the release tag) and `toolshed/VERSION`
carry the version, not the file or directory names. In a checkout, `toolshed version` prints that version
plus `-<short hash>` (and `-dirty`). Its explicit allow-list
(`release_patterns`) leaves out discovery (`lib/update.sh`, `lib/provenance.sh`, `lib/discover-tool.sh`,
`lib/artifact_metadata.py`), maintainer scripts (`scripts/`), provenance, license texts (only `metadata/license/*.name.txt` ships), tests and CI; add a file there only when installs need it.
A release keeps every recorded version, so build-tool pins stay installable with newer releases; only tools whose
descriptor sets `release_versions=N` (claude and codex: 3) keep their newest N versions, by version order. Decision: count per tool, not per release line. A line that must stay installable gets its own
descriptor and table, like `java25` and `java8`, rather than old rows in one tool's table.

## Validation

Run `bash -n lib/*.sh tools/*.sh bin/toolshed` and `knockout.sh` (runs `tests/knockout-tests/`: Bash turbo
suites for the library functions and the Python unittests as a worker suite; `python3 -m unittest discover -s tests -v`
still works). Unit test new Bash functions in a `*.turbo.suite.sh`; shared helpers live in `tests/knockout-tests/lib/`. Test downloads, cache reuse, corruption,
interruption cleanup, paths containing spaces, execution from another directory,
and preservation of existing executables on failure. Smoke-test real downloads
in temporary configured directories, verifying installed files and checksums; running
each tool is not required.
Set `BUN_TEST_ARCHIVE` to the downloaded Bun ZIP when running the tests to include
the real Bun/Bunx installation and repeat-install smoke test; it is otherwise skipped.
Also test platform mapping, binary checksum failures, and skipping a matching
installation without a download cache. Confirm modified binaries are reinstalled
even when they still report the pinned version.

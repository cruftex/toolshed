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
  Exception: in a git checkout, `toolshed update`, `available` and `installed` first pull the checkout
  (`wants_pull` in `lib/toolshed.sh`); `--offline`/`TOOLSHED_OFFLINE` skips it. Installs never pull.
- Claude Code installs like every other tool. Keep its built-in updater disabled (`tool_after_install` in
  `tools/claude.sh`) so upgrades happen through the verified installer.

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
- Without a selection, the version comes from the recorded metadata (`default_version` in `lib/tool.sh`), never
  from the network. Never modify the checkout during installs or updates (apart from git's own pull above); record
  installations, pins and default-command owners in `TOOLSHED_STATE_DIR`.
- Requirement: users must be able to select and pin a specific version (1) explicitly with `TOOL@VERSION`, (2) by
  using another Toolshed release, whose defaults are fixed as of its commit time, or (3) by a timestamp,
  `--as-of TIME`. Explicit selections pin the tool; `toolshed update` and installs started by another tool's install
  never change pins (except `toolshed update TOOL@VERSION`, itself an explicit selection).
- Keep caches version-specific. Download through temporary files and only promote
  verified files. Fail without replacing installed executables on download,
  checksum, extraction, or version-check errors.

## Local discovery metadata

- Discovery never modifies the checkout by default, so `git pull` does not clash: it writes to
  `record_metadata_dir` (`TOOLSHED_METADATA_DIR`); `--into-checkout` (the discovery workflow) records into the
  checkout to commit the results.
- Read metadata only through `artifact_rows TOOL` and `license_file` (`lib/install.sh`), never the files directly:
  they merge the checkout's and the local metadata.

## Licenses

- Record each tool's license with discovery (`record_license` in `lib/update.sh`; `<component>/license` for extra
  components). Name it lowercase SPDX-style, for example `apache-2.0`, `gpl-2.0-classpath`, `oracle-nftc`.

## Provenance

- Don't hand-edit `metadata/provenance/`: `record_provenance` (`lib/provenance.sh`) keeps it canonical, so a new
  release only adds lines.
- Provenance keeps the relevant response headers of the checksum source and of the archive download (`headers`,
  `archive.headers`): those matching `provenance_header_patterns` (`lib/provenance.sh`), such as `last-modified`,
  `etag` and the digests CDNs add (`x-checksum-sha1`, `content-md5`). Extend the patterns rather than recording
  everything. The CDN digests are an extra validation point; nothing checks them yet.
- `lib/backfill-provenance.sh [--into-checkout] [--latest] TOOL...` (`backfill_provenance`) records the archive
  download for recorded releases that lack it, downloading and verifying each archive again. Tools with their own
  discovery (codex) are rediscovered with an empty `TOOLSHED_DOWNLOAD_DIR` instead.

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
  `version_env`, `version_match`, `checksum`, `license`, `license_file`,
  `components`, `platforms`, `platform_names`, `version_prefix`, `version_scheme`, `detect`, `discover`, `verify`, `cache`,
  `discover_version`, `release_versions`,
  `category`, `description`, `tags`, `strategy`. Use `strategy` to describe the destination of scripted installs. For bin and opt tools, the catalog derives the scheme from kind, home, and links.
  Each descriptor supplies one purpose category, a one-sentence description,
  and space-separated lowercase tags for the README catalog. Refresh it with `scripts/update-readme.sh`. Hooks: `tool_validate`, `tool_prepare`, `tool_vars`, `tool_before_install`,
  `tool_after_install`, `tool_latest`, `tool_license`, `tool_after_discovery`, `tool_install`, `tool_discover`,
  `tool_verify`.
- When a publisher serves every build at the same URL (hsdis), set `cache=versioned` (`tool_cache_path`) so each
  version keeps its own cached download, and use `archive=binary` with `kind=opt` for a package of one non-executable
  file (`member`, with `root=.`).
- When a download URL cannot be built from the version (such as a publisher build number), record it instead of
  pinning side files: `tool_latest` sets `discovered_url[<platform>]` (see `tool_url`).
- Validate and parse versions with the tool's `version_scheme` (`version_scheme_regex` in `lib/install.sh`), taking
  them from the publisher's own fields.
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
- Use the directories in `lib/env.sh`; it first sources the user's `~/.config/toolshed/env.sh` (`TOOLSHED_CONFIG`),
  then its values are defaults (`NAME=${NAME:-default}`). Exported, non-empty `TOOLSHED_*` variables override both.
  Tests must not inherit them: Python tests import `tests/toolshed_env.py` first and the Bash suites source
  `tests/knockout-tests/lib/helpers.sh`, which both drop them and set `TOOLSHED_CONFIG` empty.
  Do not invoke sudo or edit shell profiles; users put `TOOLSHED_BIN_DIR` on their `PATH` themselves
  (`warn_if_bin_dir_not_on_path` tells them how).
- Install self-contained, single-file executables into `TOOLSHED_EXEC_DIR` (`install_binary`) and packages with
  multiple runtime files into `$TOOLSHED_OPT_DIR/<tool>/<version>/`, preserving their layout; both live in
  `TOOLSHED_HOME`. `TOOLSHED_BIN_DIR` only gets links to them, so a command there is Toolshed's exactly when it links
  into `TOOLSHED_HOME` (`foreign_command`); regular files there are never Toolshed's, `--force-update` replaces them.
  Packages in the old `~/opt` are moved by `toolshed update` (`legacy_install`).
- Check prerequisites as needed, stage changes before replacing executables, and
  clean up temporary files on success, failure, or interruption.

## Default links

Commands that several release lines provide (`node`, `mvn`) go in `default_links`; each line's own command
(`node16`, `mvn39`) goes in `links` (see `claim_default_link`). Never replace a file or link Toolshed did not install
without `--default`, or a tool's own command another installer put in `TOOLSHED_BIN_DIR` (`foreign_command`) without
`--force-update`.

## Release lines

Each release line that must stay installable is its own tool with its own descriptor, like `java25` and `java8` or
`maven39` and `maven310` (`version_prefix` selects the line's releases). A tool owns everything it writes: its
artifact table `metadata/artifacts/<tool>.psv`, its provenance `metadata/provenance/<tool>.json` and its package
directory `$TOOLSHED_OPT_DIR/<tool>`. Nothing is shared between tools except content-addressed license files, so
there is no `table` setting. Why:

- Separate discovery: checks of different tools never write the same file, so the discovery workflow
  (`.github/scripts/discover.sh`) runs them in parallel, each in its own worktree, and merges their commits without
  conflicts; one slow or failing line does not hold up or undo another.
- Line retirement: a line that reaches its end of life is retired by deleting its descriptor, table and provenance
  (and users' `$TOOLSHED_OPT_DIR/<tool>`), without rewriting rows another line still needs. Pruning
  (`release_versions`, `prune_old_versions`) likewise only ever sees one line's versions.

## Discovering a specific version

`toolshed discover TOOL@VERSION` records an older or skipped release. Only descriptors with `discover_version=yes`
accept it (`requested_discovery_version`), and their `tool_latest` must verify that the publisher lists that version.

## Install guard

Installs repair the installed version but replace a different one only with `--force-update`
(`check_install_allowed`); downgrades are allowed.

## Releases

Releases ship only what installs need: add a file to `release_patterns` (`scripts/build.sh`) only when installs
need it. `release_versions=N` counts per tool, not per release line: a line that must stay installable gets its own
descriptor (see Release lines) rather than old rows in one tool's table.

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

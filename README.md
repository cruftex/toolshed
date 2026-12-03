# Toolshed

Toolshed installs verified, recorded versions of development tools. Installers do not use
sudo or edit shell profiles. As a normal user, commands go to `~/.local/bin` and packages to `~/opt`; run as root
(for example `sudo toolshed install yq`, or in a container) Toolshed installs system-wide into `/usr/local/bin` and
`/opt` (see [Configuration and updates](#configuration-and-updates)).

## Why use Toolshed?

Development tools change fast, and distributions package them late or not at all. The usual alternative,
`curl … | sh`, runs whatever script the server sends at that moment, unverified and often as root, and installs
whatever version is newest. Toolshed gives a team and its CI the same tools, at the same versions, verified,
without root.

- **Reproducible.** Every version is recorded with its download URL and checksum, so the same Toolshed release
  always installs the same versions, and any tool can be pinned to a version.
- **Supply-chain security.** Every download must match its recorded checksum before it is unpacked or run. New
  releases are checked against the publisher's checksums and signatures before they are recorded.
- **Full provenance in Git.** For every file, the repository records where it came from and how it was checked,
  and Git history shows when each version was added and by whom.
- **No repackaging, fully traceable.** Toolshed installs from the publisher's original downloads, never from rebuilt
  or repackaged copies, so every installed tool traces back to its publisher.
- **Updates you control.** Nothing updates itself. Updates move to recorded versions only, can wait until a release
  has been out for a few days, and leave pinned tools alone.
- **Shared through Git.** One person records a new release; everyone else gets it with their next update.
- **Works offline.** With the downloads cached, no network is needed: for CI, air-gapped machines and Docker builds.
- **No root needed.** No sudo and no edits to shell profiles; tools go into your home directory, or system-wide
  when run as root.
- **Release lines side by side.** For example Node.js 16, 22 and 24, with one of them providing `node`.
- **Small.** Bash and standard utilities; no daemon, no package database.

## Usage

Toolshed runs from a Git checkout, from a release tarball, or inside a Docker image build. Every way installs the
same verified downloads: each archive or executable must match the SHA-256 recorded in `metadata/artifacts/`
before it is unpacked or run.

Requirements: Bash, coreutils, curl and tar. Discovery (in a checkout) also needs jq and Python 3. Installs need jq
only to add Claude Code's updater setting to an existing `~/.claude/settings.json`, and Python 3 only to upgrade
an existing NVM installation.

### From Git

A checkout has every recorded version and can discover new releases:

```bash
git clone https://github.com/cruftex/toolshed.git
cd toolshed
bin/toolshed install toolshed          # link toolshed into ~/.local/bin
toolshed install node22 composer       # the default (newest recorded) versions
toolshed install node16@16.20.2        # a specific recorded version, pinned against toolshed update
toolshed update                        # git pull, then move unpinned tools to their default versions
toolshed update --offline node22       # without pulling, move only node22
toolshed available                     # git pull, then give an overview of available tools and versions
toolshed installed                     # git pull, then overview what is currently installed
```

`git pull` (which `toolshed update`, `available` and `installed` run first in a checkout) brings the versions others
have recorded. `toolshed install --as-of 2026-11-20 TOOL` installs what was
the default then (see [Default versions and install records](#default-versions-and-install-records)).

### From a release

A realease tarball only contains the relveant information to install and verify tools, additional metadata
from the release discovery process is in the Git repository. Releases are published on GitHub, each 
under a tag named after its version; only the tag carries the version, the files are
always `toolshed.tar.gz` and `toolshed.tar.zst`, unpacking to `toolshed/`:

Using a release is useful for automation, such like the Docker example above to pin down all
tools, their version and checksums with one sha256. To install newer verions, either toolshed needs
to be updated first, or, the discovery process can be used which checks all official distribution
sources for newer versions. For a developer working environment using the Git backed setup is
prefarable, since update information will come via Git pull very efficiently.

```bash
base=https://github.com/cruftex/toolshed/releases/download/2026.12.03.14
curl -fL -O "$base/toolshed.tar.gz" -O "$base/toolshed.tar.gz.sha256"
sha256sum -c toolshed.tar.gz.sha256
tar -xzf toolshed.tar.gz
cd toolshed
bin/toolshed install toolshed          # link toolshed into ~/.local/bin
toolshed install node22 composer
toolshed install node16@16.20.2        # a specific recorded version, pinned against toolshed update
toolshed update                        # git pull, then move unpinned tools to their default versions
toolshed update --offline node22       # without pulling, move only node22
toolshed available                     # git pull, then give an overview of available tools and versions
toolshed installed                     # overview what is currently installed
toolshed discover node22               # check official distribution for new Node 22,  verify, cache and record it
```

Without a selection, a release installs the defaults as of its commit time, so the same release always installs the
same versions. A release keeps every recorded version of the build tools, so `TOOL@VERSION` keeps working when you
move to a newer release. Only fast-moving tools (Claude Code, Codex) are cut to their newest three versions.

### Setting up PATH

Installed commands are found only when `TOOLSHED_BIN_DIR` is on your `PATH`. After an install, Toolshed warns when
it is not and prints a command for that directory. For the default `~/.local/bin`, paste this into Bash to add it
to `~/.bashrc` (once; repeating it changes nothing) and to use it in the current shell right away:

```bash
grep -qxF 'export PATH="$HOME/.local/bin:$PATH"' ~/.bashrc 2>/dev/null || printf '%s\n' 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc; export PATH="$HOME/.local/bin:$PATH"; hash -r
```

New shells pick it up from `~/.bashrc`. `/usr/local/bin`, used for root installs, is normally already on `PATH`.

### In Docker image builds

`ADD --checksum` verifies the release before `--unpack` extracts it. Run as root, Toolshed installs commands into
`/usr/local/bin` (already on `PATH`) and packages into `/opt`. The base image needs curl and CA certificates; the
official `php` images have them, and Composer needs PHP anyway (with `debian:*-slim`, install `ca-certificates curl`):

```dockerfile
# syntax=docker/dockerfile:1.17
FROM php:8.4-cli
ARG TOOLSHED_VERSION=2026.12.03.14
ADD --unpack=true --checksum=sha256:<the SHA-256 from that release's toolshed.tar.zst.sha256> \
    https://github.com/cruftex/toolshed/releases/download/${TOOLSHED_VERSION}/toolshed.tar.zst /opt/
RUN --mount=type=cache,target=/var/cache/toolshed/downloads \
    /opt/toolshed/bin/toolshed install node22@22.23.4 composer@2.11.3
```

- The cache mount keeps downloads between builds; cached files are verified again before use.
- A version that the Toolshed release has not recorded fails the build with `No pinned ... checksum`; nothing
  unverified is installed. Record it with `toolshed discover node22@VERSION` in a checkout, then use a release
  that contains it.

## Offline-first installs

Normal installs and `toolshed update` use verified cached downloads without
contacting external servers when all required files are cached. In a git checkout, `toolshed update`,
`toolshed available` and `toolshed installed` first fetch the checkout's upstream (`git pull --ff-only`); `--offline`
or `TOOLSHED_OFFLINE=1` skips that, and installs never pull. This reduces CI failures during outages and supports air-gapped installs 
and a reusable local tool repository. `toolshed discover` contacts publishers to find and cache new
releases.

## Available tools

These development tools vary in availability and release cadence across Linux distributions.
Browse by task below. Each tool name is the identifier to pass to `toolshed install`.
In the install scheme, `bin` and `opt` refer to `TOOLSHED_BIN_DIR` and `TOOLSHED_OPT_DIR`.
Run `toolshed available` for default and installed versions.

<!-- tools-table:start -->

### AI coding assistants

| Tool | Description | Tags | Install scheme |
| --- | --- | --- | --- |
| [claude](tools/claude.sh) | Use Anthropic’s Claude Code to explore, edit, and test a codebase from the terminal. | `ai` `coding` | Verified executable in bin |
| [codex](tools/codex.sh) | Use OpenAI’s Codex CLI to navigate a repository, edit code, and run commands. | `ai` `coding` | Two verified executables in bin |

### Build and code quality

| Tool | Description | Tags | Install scheme |
| --- | --- | --- | --- |
| [composer](tools/composer.sh) | Install and update the dependencies of PHP projects with Composer 2. | `php` `dependencies` | Verified executable in bin |
| [golangci-lint](tools/golangci-lint.sh) | Run multiple Go linters together to find bugs and style issues. | `go` `linting` | Verified executable in bin |
| [maven310](tools/maven310.sh) | Build and package JVM projects with the Apache Maven 3.10 release line. | `jvm` `build` | Verified package in opt, entry points linked in bin |
| [maven39](tools/maven39.sh) | Build and package JVM projects with Apache Maven 3.9, including on Java 8. | `jvm` `build` | Verified package in opt, entry points linked in bin |
| [mvnd](tools/mvnd.sh) | Speed up repeated Maven builds by keeping a JVM running between invocations. | `jvm` `build` | Verified package in opt, entry points linked in bin |

### Container images and supply-chain security

| Tool | Description | Tags | Install scheme |
| --- | --- | --- | --- |
| [cosign](tools/cosign.sh) | Sign container images and verify signatures and attestations. | `containers` `signing` | Verified executable in bin |
| [crane](tools/crane.sh) | Inspect and copy container images directly between registries. | `containers` `registries` | Verified executable in bin |
| [trivy](tools/trivy.sh) | Scan container images and source repositories for vulnerabilities, secrets, and misconfigurations. | `containers` `security` | Verified executable in bin |

### Developer utilities

| Tool | Description | Tags | Install scheme |
| --- | --- | --- | --- |
| [gh](tools/gh.sh) | Manage GitHub pull requests, issues, and workflow runs from the terminal. | `git` `collaboration` | Verified executable in bin |
| [toolshed](tools/toolshed.sh) | Install verified development tools and manage their recorded releases with the toolshed command. | `installation` `version-management` | Symlink in bin to toolshed in this checkout |
| [yq](tools/yq.sh) | Query and edit YAML and other structured data from the command line with Mike Farah’s yq. | `yaml` `data-processing` | Verified executable in bin |

### Kubernetes development and operations

| Tool | Description | Tags | Install scheme |
| --- | --- | --- | --- |
| [cloud-provider-kind](tools/cloud-provider-kind.sh) | Provision load balancers for Kubernetes services in local kind clusters. | `kubernetes` `networking` | Verified executable in bin |
| [clusterctl](tools/clusterctl.sh) | Initialize and upgrade Cluster API providers in a Kubernetes management cluster. | `kubernetes` `cluster-management` | Verified executable in bin |
| [controller-gen](tools/controller-gen.sh) | Generate Kubernetes resource definitions, RBAC manifests, and Go code from source markers. | `kubernetes` `code-generation` | Verified executable in bin |
| [helm](tools/helm.sh) | Package, install, and upgrade Kubernetes applications using charts. | `kubernetes` `deployment` | Verified executable in bin |
| [kind](tools/kind.sh) | Run local Kubernetes clusters with containers as nodes. | `kubernetes` `testing` | Verified executable in bin |
| [kubebuilder](tools/kubebuilder.sh) | Scaffold Go projects for Kubernetes APIs and controllers. | `kubernetes` `go` `code-generation` | Verified executable in bin |
| [kubeconform](tools/kubeconform.sh) | Validate Kubernetes manifests against resource schemas. | `kubernetes` `validation` | Verified executable in bin |
| [kubectl](tools/kubectl.sh) | Inspect cluster resources, apply manifests, and troubleshoot workloads from the command line. | `kubernetes` `cluster-management` | Verified executable in bin |
| [kustomize](tools/kustomize.sh) | Customize Kubernetes manifests with overlays and patches. | `kubernetes` `configuration` | Verified executable in bin |
| [setup-envtest](tools/setup-envtest.sh) | Manage local API server and etcd binaries for Kubernetes controller integration tests. | `kubernetes` `testing` | Verified executable in bin |

### Languages and runtimes

| Tool | Description | Tags | Install scheme |
| --- | --- | --- | --- |
| [bun](tools/bun.sh) | Run JavaScript and TypeScript, install packages, bundle applications, and run tests. | `javascript` `typescript` `runtime` | Verified executable in bin |
| [go](tools/go.sh) | Build, test, and format Go programs with the Go toolchain. | `go` `compiler` | Verified package in opt, entry points linked in bin |
| [java25](tools/java25.sh) | Compile and run Java 25 applications with the Eclipse Temurin JDK. | `jvm` `compiler` | Verified package in opt, entry points linked in bin (source [`profile.d/java25.sh`](profile.d/java25.sh)) |
| [java8](tools/java8.sh) | Build and run applications targeting Java 8 with the Eclipse Temurin JDK. | `jvm` `compiler` | Verified package in opt (source [`profile.d/java8.sh`](profile.d/java8.sh)) |
| [node16](tools/node16.sh) | Run JavaScript build tools that still need Node.js 16, the final release of its line. | `javascript` `runtime` | Verified package in opt, entry points linked in bin |
| [node22](tools/node22.sh) | Run server-side JavaScript and command-line tools with the Node.js 22 LTS line. | `javascript` `runtime` | Verified package in opt, entry points linked in bin |
| [node24](tools/node24.sh) | Run server-side JavaScript and command-line tools with the Node.js 24 LTS line. | `javascript` `runtime` | Verified package in opt, entry points linked in bin (source [`profile.d/node24.sh`](profile.d/node24.sh)) |
| [nvm](tools/nvm.sh) | Install Node.js releases and switch between them in the current shell. | `javascript` `version-management` | Verified Git archive in the NVM directory |
| [oracle-java25](tools/oracle-java25.sh) | Compile and run Java 25 applications with Oracle’s JDK distribution. | `jvm` `compiler` | Verified package in opt (source [`profile.d/oracle-java25.sh`](profile.d/oracle-java25.sh)) |

### Profiling and load testing

| Tool | Description | Tags | Install scheme |
| --- | --- | --- | --- |
| [async-profiler](tools/async-profiler.sh) | Profile CPU usage, allocations, and lock contention in JVM applications. | `jvm` `profiling` | Verified package in opt, entry points linked in bin |
| [h2load](tools/h2load.sh) | Benchmark HTTP servers under concurrent load with nghttp2’s HTTP/2 client. | `http` `load-testing` | Verified package in opt, entry points linked in bin |
| [shb](tools/shb.sh) | Generate HTTP traffic using Linux io_uring to benchmark HTTP/1.1, HTTP/2, and HTTP/3 servers. | `http` `load-testing` | Verified executable in bin |
| [vegeta](tools/vegeta.sh) | Send HTTP requests at a specified rate and report latency and throughput. | `http` `load-testing` | Verified executable in bin |
<!-- tools-table:end -->

Run `./bin/toolshed install toolshed` to link `toolshed` into `TOOLSHED_BIN_DIR`,
then run `toolshed available` to see each tool's default version, installed version, and recorded version count.
The link points into this checkout, which must remain in place.
Install tools with `toolshed install`; for example:

```bash
toolshed install bun kubectl
toolshed install maven39@3.9.16
toolshed install --as-of 2026-11-20 kubectl
```

Each tool is described by a single file, `tools/<tool>.sh`: a few `key=value`
settings (where it goes — `bin`, `opt` or `scripted` — download URL, archive
member, version check, license) and, where needed, small hook functions. The
generic install and discovery logic lives in `lib/`. After editing catalog fields in a descriptor,
run `scripts/update-readme.sh` to refresh the overview.

Java, Maven, Maven Daemon, Bun, Codex, Node, NVM, Composer, Go, kubectl, Helm, kind, clusterctl, and the controller and release tools currently support Linux
x86_64 with glibc. Claude also supports Linux arm64 with glibc; Vegeta supports
Linux and macOS on x86_64 and arm64. Installers reject unsupported platforms.
Use `TOOL@VERSION` to select a recorded version other than the default (`TOOLSHED_OVERRIDE_TOOL_VERSION` does the
same for scripts); availability depends on the platform.

## Default versions and install records

By default `toolshed install` takes the newest version in `metadata/artifacts/` that is complete for the current
platform. A delay is optional: with `--delay-days DAYS` (on `install` and `update`), or `TOOLSHED_DELAY_DAYS` set in
`lib/env.sh` for every command, only versions discovered at least that many days ago count, and if none is that old, the
oldest recorded version is taken. New releases then become the default that many days after discovery records them.

You can select versions in three ways:

- **A version:** `toolshed install yq@4.50.0` (or `TOOLSHED_OVERRIDE_TOOL_VERSION=4.50.0` for one tool).
- **A Toolshed release:** a release chooses its defaults as of its own commit time (its `VERSION`), so running
  an older release installs the versions that were the default then, whenever you run it. A checkout uses now.
- **A timestamp:** `toolshed install --as-of 2026-11-20 yq` takes the version that was the default at that time:
  only versions discovered by then count, and a delay counts back from it. `toolshed update --as-of TIME`
  moves all unpinned tools to their versions as of that time.

A version selected with `@VERSION`, `--as-of` or `TOOLSHED_OVERRIDE_TOOL_VERSION` is pinned in
`TOOLSHED_STATE_DIR/pinned/<tool>`: `toolshed update` skips the tool, and `toolshed installed` marks the version `(pinned)`. Installing
it again without a selection (`toolshed install --force-update TOOL`) removes the pin. The checkout is never changed.

Each successful install is recorded outside the checkout, in `TOOLSHED_STATE_DIR` (default
`~/.local/state/toolshed`): `installed/<tool>` holds the installed version, and `install.log` gets a
`time|tool|version|platform|selection|result` line, where `selection` is `default`, `version` (`TOOL@VERSION`),
`override`, `as-of=TIME`, `update`, `dependency` (installed by another tool's installer) or
`detected` (an installation from before these records, adopted by `toolshed update`) and `result` is `installed` or
`failed`. `toolshed log [TOOL]` prints the log; `toolshed installed` shows the detected version.

Choose a kubectl version compatible with your cluster. kubectl includes Kustomize, and the standalone
`kustomize` command is available separately. Go installs both `go` and `gofmt` and defaults to
`GOTOOLCHAIN=local` to avoid automatic toolchain downloads. setup-envtest downloads Kubernetes test
assets separately when requested.

## Version schemes

Versions appear in `TOOLSHED_OVERRIDE_TOOL_VERSION`, the artifact tables in `metadata/artifacts/`,
discovery and every `toolshed` report. Toolshed has to validate them, read them from a tool's own output, and order
them to decide whether an update exists. Products number their releases differently, so each descriptor declares
its scheme with `version_scheme` (default `semver2`). Versions are recorded the way the product itself numbers them,
never in a form that loses information.

| Scheme | Accepts | Recorded as | Standard |
| --- | --- | --- | --- |
| `semver2` | `MAJOR.MINOR.PATCH`, e.g. `1.27.4`; the version core only, without pre-release (`-rc1`) or build (`+4`) parts, because toolshed records releases | as given | [Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html) |
| `jdk-jep322` | `FEATURE.INTERIM.UPDATE[.PATCH[.EXTRA]]`, three to five numbers, e.g. `25.0.5.1` | at least three parts: GA `25` is `25.0.0`; installed JDKs are compared in the printed form without trailing zeros (`25`) | [JEP 322: Time-Based Release Versioning](https://openjdk.org/jeps/322) |
| `major-minor` | `MAJOR.MINOR[.PATCH]`, two or three numbers, e.g. `4.6` or `4.2.1`, for products that omit a zero patch part | as given | none; dotted numbers as the product prints them |

All schemes are dotted numbers compared part by part, with missing parts counting as zero
(`25.0.5` < `25.0.5.1` < `25.0.6`).

SemVer has exactly three numbers and cannot express a fourth one. A pre-release suffix sorts *before* the release,
and build metadata is ignored when comparing. Temurin 25.0.5.1+2, a JDK patch release, shows the problem:
Adoptium's API reports it as `25.0.5+100000002` in its `semver` field, which by SemVer's rules compares equal to
25.0.5. Java 25 therefore uses `jdk-jep322` and records `25.0.5.1`. Java 8 predates JEP 322 and uses `semver2` with
Adoptium's `8.0.<update>` form.

## Licenses

Each tool version's license text is stored once in `metadata/license/<sha256>.txt`, with its short name in `<sha256>.name.txt`; the tool's
`metadata/artifacts/<tool>.psv` lists it as a `/license` row with that SHA-256. For example,
`awk -F'|' '$2 ~ /license/' metadata/artifacts/oracle-java25.psv` gives the hash, and
`cat metadata/license/<hash>.name.txt` the name (Oracle JDK uses the Oracle No-Fee Terms and Conditions,
`oracle-nftc`; Eclipse Temurin uses GPLv2 with the Classpath Exception, `gpl-2.0-classpath`).
Licenses were backfilled for all current tools from the project's `LICENSE` file at the release tag
(Claude Code: its `LICENSE.md`, `proprietary`; Bun and Node.js include bundled third-party licenses, `mit+third-party`).
Discovery records the license automatically for every tool with discovery; mvnd and NVM have none yet
(the Node.js lines take the `LICENSE` file from the verified Node.js archive).

## Activation

Most commands are available in `TOOLSHED_BIN_DIR` after installation. Node.js lines (`node16`, `node22`, `node24`)
install into `$TOOLSHED_OPT_DIR/nodeNN/<version>` without NVM; the first line installed provides `node`, `npm` and
`npx` (see [Default line of a command](#default-line-of-a-command)). Source `profile.d/node24.sh` to put Node 24 first
on `PATH` in the current shell, or `profile.d/java25.sh` to set
`JAVA_HOME` and activate Eclipse Temurin Java. Oracle JDK is installed by
`toolshed install oracle-java25` into opt only (no `bin` links); source
`profile.d/oracle-java25.sh` to use it. Source `belts/n24j25.sh` to activate Node 24 and Java 25 in the
current shell. These scripts do not install missing tools.
The profiles select the version recorded as installed in `TOOLSHED_STATE_DIR`, including after an installation
with an override. Without a record (installs made before records existed), the Java profiles use the newest
installed version directory, and the Node profile the newest installed Node 24 directory.

Eclipse Temurin Java 8 (`toolshed install java8`) is a full JDK (compiler and runtime) installed into
`$TOOLSHED_OPT_DIR/java8/<version>` only; it adds no `bin` links, so `java` and `javac` in
`TOOLSHED_BIN_DIR` stay with Java 25. Opt in per shell by sourcing `profile.d/java8.sh`, which sets
`JAVA_HOME` and puts Java 8 first on `PATH`. Maven 3.9 runs on Java 8 and uses `JAVA_HOME`:

```bash
toolshed install maven39 java8
source /path/to/toolshed/profile.d/java8.sh
mvn39 -v        # Java version: 1.8.0_514, vendor: Temurin
mvn39 package
```

Java 8 versions are recorded in Adoptium's `8.0.<update>` form (`8.0.514` is `8u514`); the download URL,
which also carries the build number, is recorded in `metadata/artifacts/java8.psv`. Java 25 versions may have
four parts, e.g. `TOOLSHED_OVERRIDE_TOOL_VERSION=25.0.5.1 toolshed install java25`; see
[Version schemes](#version-schemes).

Maven installs provide `mvn39` and `mvn310` independently; the shared `mvn` command belongs to one line (see
[Default line of a command](#default-line-of-a-command)). Maven Daemon's `mvnd`
uses its own bundled Maven and does not enable the Maven Build Cache Extension.

### Default line of a command

Some release lines provide the same commands: `node16`, `node22` and `node24` all provide `node`, `npm` and `npx`, and
`maven39` and `maven310` both provide `mvn`. Each line always gets its own command (`node16`, `node22`, `mvn39`,
`mvn310`). The shared commands belong to the first line installed; installing another line leaves them alone and
says so. `toolshed install --default TOOL` makes TOOL's line the default, moving all of its shared commands:

```bash
toolshed install node22 node16     # node, npm and npx run Node 22; node16 runs Node 16
toolshed install --default node16  # node, npm and npx now run Node 16
```

The owner of each shared command is recorded in `TOOLSHED_STATE_DIR/defaults/<command>`, and `toolshed installed`
lists them. Updates and new versions of the default line move its commands along; `toolshed update` and installs
started by another tool never change the default. A shared command that was removed goes to the next line installed.
A file or link that Toolshed did not install is only replaced with `--default`. Descriptors declare shared commands
with `default_links`, using the same syntax as `links`.

nghttp2 publishes h2load only as source. `toolshed install h2load` verifies the pinned
source archive and builds only h2load into `$TOOLSHED_OPT_DIR/h2load/<version>/`,
without HTTP/3 or other optional features. The build needs a C++23 compiler with
`<print>` (GCC 14: `g++-14`; `CXX` selects another) and
`libev-dev libc-ares-dev libssl-dev zlib1g-dev pkg-config`. The built executable
depends on the local toolchain, so only the source archive's digest is pinned.

shb is an io_uring HTTP/1.1, HTTP/2 and HTTP/3 load generator; it needs Linux 6.0 or newer.
Upstream publishes statically linked (musl) executables for x86_64 and aarch64. shb has no
version flag, so `toolshed` identifies the installed version by the executable's recorded digest.

async-profiler installs into `$TOOLSHED_OPT_DIR/async-profiler/<version>/` with `asprof` and `jfrconv` linked
into `TOOLSHED_BIN_DIR`; `jfrconv` needs a `java` on the `PATH`. To load the agent at JVM startup, use
`-agentpath:$TOOLSHED_OPT_DIR/async-profiler/<version>/lib/libasyncProfiler.so`. Its releases are numbered
`4.6` or `4.2.1`, so it uses the `major-minor` [version scheme](#version-schemes).

## Managing installed tools

- `toolshed install TOOL` installs the selected version, or repairs it when it is already installed. It does not
  replace a different installed version, newer, older or unknown: `toolshed install --force-update TOOL[@VERSION]`
  does, so it updates or downgrades. For `toolshed` itself, `--force-update` replaces a link to another checkout
  or release.

- `toolshed installed [--offline] [--delay-days DAYS] [--as-of TIME]` checks configured locations and shows, per tool, the installed version (with
  `(pinned)` when `toolshed update` leaves it alone); under UPDATE what `toolshed update` would install (`-` when
  current or pinned, `(older)` when the default moved back); under AVAILABLE the newest recorded version; and under
  DEFAULT, for lines that share commands, `yes (node npm npx)` or `no`:

  ```text
  TOOL    INSTALLED         UPDATE  AVAILABLE  DEFAULT
  bun     1.4.4             1.4.5   1.4.5      -
  node16  16.20.2           -       16.20.2    yes (node npm npx)
  node22  22.23.4 (pinned)  -       22.23.5    no
  ```
- `toolshed available [--offline] [--delay-days DAYS] [--as-of TIME]` lists every tool with its default version,
  installed version and number of recorded versions.
- `toolshed update [--offline] [--delay-days DAYS] [--as-of TIME] [TOOL[@VERSION]...]` moves each installed, unpinned tool (or only the named ones) to
  its default version (see above) and records each installation. `TOOL@VERSION` installs that recorded version and
  pins it, like `toolshed install --force-update TOOL@VERSION`.
- In a git checkout whose branch tracks an upstream, `toolshed update`, `available` and `installed` first pull the
  checkout's upstream changes (`git pull --ff-only`). If the pull fails, `update` stops, while `available` and
  `installed` warn and show the local data. `--offline`, or `TOOLSHED_OFFLINE=1` in the environment, skips the
  pull; so does `toolshed update TOOL@VERSION...` when every named version is already recorded. Installs never pull,
  and release tarballs have no checkout to pull. Toolshed itself does not modify the checkout. Options may come
  anywhere among the arguments, and every command but `discover` accepts `--offline`. Use `toolshed update --delay-days DAYS` to take only releases known
  for that many days (`--delay-days 0` overrides a delay set in `lib/env.sh`). With a delay, the installed version remains
  eligible, including for repairs. With `--as-of TIME` (or
  from a release) tools can also move back to an older version.
- `toolshed version TOOL` prints the installed version of a tool. `toolshed version --verify TOOL` verifies the
  installation first: a single executable must have the
  verified bytes, and every file of a package's verified archive must be installed unchanged (files added later,
  such as global npm packages, are allowed); then the tool's version check runs. The verified download comes from
  the cache, or is downloaded unless `--offline`/`TOOLSHED_OFFLINE`. Tools built from source (h2load) and NVM only
  get the version check, as reported. `toolshed version`, `-V` and `--version` print Toolshed's own version.
- `toolshed discover TOOL[@VERSION]...` checks only the named tools. With `@VERSION`, tools that
  support it (`node16`, `node22`, `composer`) record that release instead of the newest one, for example an older
  version a build still pins.
- `toolshed discover` checks the publishers of the installed tools for new releases, verifies and caches them,
  and records their metadata. It does not install them; tools without an updater are reported and skipped.
  `toolshed discover --all` checks every tool that has a release discovery, installed or not. Discovery does not
  pull the checkout; `toolshed available`, `installed` and `update` bring the versions others have recorded.

Discovery does not modify the checkout, so `git pull` keeps working: it records into `TOOLSHED_METADATA_DIR`
(default `TOOLSHED_STATE_DIR/metadata`, that is `~/.local/state/toolshed/metadata`), which has the same layout as
the checkout's `metadata/` (`artifacts/`, `license/`, `provenance/`). Installs and reports read both: a version
recorded in either counts, also for default versions. Releases the checkout already holds are not recorded again,
and when a pull later brings a locally discovered release, the checkout's discovery time applies; the local rows are
then redundant and may be deleted. A checksum or URL recorded differently in the two makes that tool's table
unusable until resolved. Maintainers record into the checkout to commit the result with
`toolshed discover --into-checkout [TOOL[@VERSION]...]` (`lib/discover-tool.sh --into-checkout TOOL`), as the
discovery workflow does.

Successful discovery records the first verification time, checksum source URL,
effective URL, and connected peer IP in `provenance/`, per version and
platform. The IP is the network peer reported by curl; when a proxy is used it
may identify the proxy rather than the publisher. Missing values are recorded as
null. Update eligibility reads discovery times from `metadata/artifacts/` rather
than provenance. Existing entries without a recorded time are
not eligible for delayed updates until rediscovered; without a delay they are
eligible immediately. Tools without discovery keep their existing recorded versions.
When a verified rediscovery fills a missing peer address or effective URL, its
observation time is recorded separately; it does not change an existing discovery time.
Backfilled entries marked `timestamp_source: cache_mtime` use the verified local
cache file's modification time as an approximation of discovery time; their
checksum-source URL and peer remain unknown until observed during rediscovery.

Only tools found in Toolshed’s configured directories are considered. NVM is a separate tool; Toolshed's Node.js
lines do not use it. NVM updates
preserve Node versions and settings, and back up replaced files and any existing
Git metadata. NVM publishes no checksummed archive: when the archive is not cached, the install clones NVM's Git
repository (needs `git`) into `TOOLSHED_NVM_GIT_DIR`, checks the pinned tag and commit, and builds the archive with
`git archive`, verified against the recorded SHA-256. Later installs use the cached archive offline.

## Releases

A release is an install-only snapshot of a commit: the `toolshed` command, the library it needs for
installs, the tool descriptors, `metadata/artifacts/` and the license names (`metadata/license/*.name.txt`).
Discovery, provenance, license texts, tests and CI stay in the Git repository, so `toolshed discover` needs a checkout.
A release records every version of the checkout, so `TOOL@VERSION` pins keep working with newer releases. Tools
whose descriptor sets `release_versions=N` (Claude Code and Codex, with 3) keep only their newest N versions; use the
checkout for older ones. Release lines that must stay available have their own tool names, like `java25` and `java8`.
Releases are named after the commit time in UTC, `YYYY.MM.DD.HH`: the release tag carries it, the files do not
(`toolshed.tar.gz`, `toolshed.tar.zst`, unpacking to `toolshed/`). `toolshed version` prints it from `toolshed/VERSION`.
In a checkout it prints the same followed by the short commit hash, e.g. `2026.12.03.14-4c44852`, and `-dirty` for
uncommitted changes.

```bash
sha256sum -c toolshed.tar.gz.sha256
tar -xzf toolshed.tar.gz
toolshed/bin/toolshed install toolshed yq
```

Each release also comes as a smaller zstd archive, `toolshed.tar.zst` with its own `.sha256`; extract it
with `tar --zstd -xf toolshed.tar.zst` (needs `zstd`).

To move to a newer release, unpack it into an empty directory (or remove the old `toolshed/` first, so no stale files
stay) and run its `bin/toolshed install --force-update toolshed`.

Build one from a clean checkout with `scripts/build.sh`; it writes `output/<version>/toolshed.tar.gz` and
`toolshed.tar.zst`, each with its `.sha256`. The same commit builds the same bytes. `scripts/build.sh --dirty` tries a build from the working tree
without committing; its result is marked `-dirty`.

## Configuration and updates

Edit `lib/env.sh` to configure the download cache (default
`~/.cache/toolshed/downloads`), executable directory (`~/.local/bin`), package
directory (`~/opt`), install records (`~/.local/state/toolshed`), NVM directory, NVM Git cache, Claude settings file, and the optional
default delay before new releases are used (`TOOLSHED_DELAY_DAYS`, 0).
Run as root (effective UID 0), the first four default to system-wide locations instead: `/var/cache/toolshed/downloads`,
`/usr/local/bin`, `/opt` and `/var/lib/toolshed`. The NVM directory, NVM Git cache and Claude settings stay under
root's `$HOME`, as they are per user.
The values in `lib/env.sh` are defaults: an exported, non-empty `TOOLSHED_*` variable overrides them, for example
`TOOLSHED_BIN_DIR=/tmp/bin toolshed install yq`. Child installers started by `toolshed update` inherit the same overrides.
The tests drop exported `TOOLSHED_*` variables so they never touch the configured directories.

Release metadata in `metadata/artifacts/` uses pipe-separated
`version|artifact|sha256|discovered_at` rows. Artifact IDs contain the optional
component name, target platform, and source type, such as `/linux-x64/binary`
or `host/linux-x64/archive/tar.gz`. Tables may add a fifth `url` column with the
artifact's download URL, recorded by discovery when it cannot be derived from the version (the Temurin JDKs,
whose URLs carry a build number); installs then download from that URL, and the download cache path follows
from it. Like the digest, a recorded URL never changes. Claude's SHA-256 values come from its versioned
manifest, which discovery authenticates with Anthropic's signing key before it
downloads and checks each executable. Archive-backed single-executable
installs verify the archive and compare its extracted bytes on repeat installs.

Downloads are cached under `TOOLSHED_DOWNLOAD_DIR/<platform>/`. Existing
unpartitioned downloads are verified and copied into the platform cache on use;
the originals are left in place. NVM's prepared Git archive follows the same
layout. Normal installs remain offline when the required verified cache exists.

`toolshed discover [TOOL...]` discovers and caches verified releases without installing
them. Normal installs use the recorded default version unless a version is selected.
Claude’s built-in updater is disabled; use `toolshed discover` and `toolshed update`. Downloads, including cached files, are
verified before use. Checksums and download URLs are recorded in `metadata/artifacts/`, their sources
(checksum URL, peer address, TLS certificate) in `metadata/provenance/`, and smoke-test results in the commit
messages that add or update a tool.

The GitHub Actions discovery workflow runs daily and can also be started manually.
It runs discovery on Linux x86_64 for every tool with discovery, scanning every tool and commits each tool's verified metadata separately to `main`.
If a discovery fails, the workflow continues scanning other tools and reports a
failure after pushing successful commits. Repository settings must permit the
workflow token to push to `main`, including any applicable branch protection rules.

# Toolshed

Toolshed installs verified, recorded versions of development tools. Installers do not use
sudo or edit shell profiles. As a normal user, Toolshed keeps what it installs in `~/.toolshed` (executables in
`~/.toolshed/bin`, packages in `~/.toolshed/opt`) and links the commands into `~/.local/bin`; run as root (for example
`sudo toolshed install yq`, or in a container) it installs system-wide into `/usr/local/toolshed` with commands in
`/usr/local/bin` (see [Configuration and updates](#configuration-and-updates)). A command in `~/.local/bin` is
Toolshed's exactly when it links into `~/.toolshed`; Toolshed leaves other installers' commands alone.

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

## Alternatives

Toolshed is not a distribution: it builds and repackages nothing. It records the publisher's own releases (version,
download URL, SHA-256 and provenance) and installs exactly those. That keeps it current: the hourly discovery
workflow records new releases within an hour, Claude Code included, and you still decide when to take them (pins,
`--delay-days`, `--as-of`; see [Default versions and install records](#default-versions-and-install-records)).
Distributions rebuild and curate, which takes days to months and often leaves fast-moving tools out or outdated.
Version managers and direct downloads fetch the publisher's releases too, but usually resolve versions and
checksums at install time instead of from a reviewed record in Git.

**Distributions** build and curate packages:

| | New releases | Downloads | Verification | One SHA-256 verifies all | Docker builds | Offline | Root | Per-project versions |
|---|---|---|---|---|---|---|---|---|
| **Toolshed** | Recorded within an hour; taken when you update, optionally after a delay | Publisher's originals | Recorded in Git with provenance; checked before unpacking or running | Yes: pin the release's SHA-256 (`ADD --checksum`); it carries every tool's checksum, and releases build reproducibly from their commit | One verified `ADD` and `RUN toolshed install tool@version …`; cache mount; unrecorded versions fail the build | Yes, from the verified cache | No (system-wide when run as root) | No; release lines side by side, `profile.d` scripts |
| **Distro packages** (apt, dnf) | After packaging; often months, many tools missing | Rebuilt by the distribution | Signed repositories | Via the distribution's signing keys | `apt-get install`; easy, but versions lag | With a local mirror | Yes | No |
| **Homebrew** | Usually days | Rebuilt bottles | Checksums in formulae; usually latest only | No; formulae fetched at install time | Heavy; not meant for images | Limited; updates itself by default | Not after setup (default Linux prefix needs it once) | No |
| **Nix, Devbox** | After a nixpkgs update; days to weeks | Built or patched by Nix; binary cache | Fully pinned derivations | Yes, via a pinned nixpkgs revision (`flake.lock`) | Needs Nix in the image, or Nix-built images | Yes, with a populated store | Multi-user setup needs it | Yes |

**Version managers** fetch publisher releases, resolving versions at install time:

| | New releases | Downloads | Verification | One SHA-256 verifies all | Docker builds | Offline | Root | Per-project versions |
|---|---|---|---|---|---|---|---|---|
| **Toolshed** | Recorded within an hour; taken when you update, optionally after a delay | Publisher's originals | Recorded in Git with provenance; checked before unpacking or running | Yes: pin the release's SHA-256 (`ADD --checksum`); it carries every tool's checksum, and releases build reproducibly from their commit | One verified `ADD` and `RUN toolshed install tool@version …`; cache mount; unrecorded versions fail the build | Yes, from the verified cache | No (system-wide when run as root) | No; release lines side by side, `profile.d` scripts |
| **SDKMAN!** | When the vendor publishes to SDKMAN | Vendor downloads through SDKMAN's broker | Checksums where its API provides them | No | Installed by `curl \| bash`; needs shell init in the image | Installed versions only (`sdk offline`) | No; edits the shell profile | Yes (`.sdkmanrc`) |
| **asdf** | Immediately, as latest at install time | Publisher's, through plugin scripts | Depends on each plugin; many don't verify | No | Plugins and shims in the image | No | No | Yes (`.tool-versions`) |
| **mise** | Immediately, as latest at install time | Mostly publisher's | Depends on the backend; the aqua backend and the lockfile verify | Per project, with a lockfile | Single binary; shims or `mise exec` | Partly, with lockfile and cache | No | Yes |
| **aqua** | After its registry is updated | Publisher's originals | Registry, checksum file per project, Cosign and SLSA checks | Per project, through its checksum file | Works; configuration and checksum file per image | Partly, with its cache | No | Yes |

**Direct downloads** install one tool at a time:

| | New releases | Downloads | Verification | One SHA-256 verifies all | Docker builds | Offline | Root | Per-project versions |
|---|---|---|---|---|---|---|---|---|
| **Toolshed** | Recorded within an hour; taken when you update, optionally after a delay | Publisher's originals | Recorded in Git with provenance; checked before unpacking or running | Yes: pin the release's SHA-256 (`ADD --checksum`); it carries every tool's checksum, and releases build reproducibly from their commit | One verified `ADD` and `RUN toolshed install tool@version …`; cache mount; unrecorded versions fail the build | Yes, from the verified cache | No (system-wide when run as root) | No; release lines side by side, `profile.d` scripts |
| **`curl … \| sh`** install scripts | Immediately, latest | Publisher's, chosen by the script | None | No | One line per tool; unverified, runs remote code | No | Often | No |
| **eget, ubi** | Immediately, latest by default | Publisher's GitHub release assets | Optional, per call | No; one hash per tool, maintained by hand | One line per tool | No | No | No |
| **Hand-written `curl` and `sha256sum`** | When you edit the Dockerfile | Publisher's | Yes, per tool | No; one hash per tool and platform | Several lines per tool, each with its own URL scheme | No | Depends | No |

In a Dockerfile (full example in [In Docker image builds](#in-docker-image-builds)):

```dockerfile
RUN curl -fsSL https://claude.ai/install.sh | bash          # before: unverified, whatever is latest
RUN /opt/toolshed/bin/toolshed install claude kubectl helm   # after: the release's recorded, verified versions
```

**Content and coverage:**

| | Catalog | Focus | AI coding assistants (Claude Code, Codex) | Kubernetes tools | JVM (JDKs, Maven, Gradle) | Platforms |
|---|---|---|---|---|---|---|
| **Toolshed** | About 45 tools ([Available tools](#available-tools)) | Developer and CI tools: AI assistants, Kubernetes, JVM, Node.js, Go, supply chain | Both, recorded within an hour of release | Focused: 10 tools for clusters and operator development ([list](#kubernetes-development-and-operations): kubectl, Helm, kind, kustomize, clusterctl, kubebuilder, controller-gen, setup-envtest …); no k9s, Argo CD or Flux yet | Temurin 8, 21, 25; Oracle JDK 25; Maven 3.9, 3.10; mvnd; Gradle | Linux x86_64 and arm64 with glibc; some macOS |
| **Distro packages** | Tens of thousands | The whole operating system | No | Few, often outdated; kubectl usually from the upstream repository | One or two OpenJDK versions, the distribution's Maven and Gradle | Each distribution's |
| **Homebrew** | Thousands of formulae | General CLI tools and libraries, macOS first | Casks, macOS only | Broad: hundreds of formulae, including k9s, kubectx, stern, krew, Flux | Several OpenJDKs, Maven, Gradle | macOS, Linux |
| **Nix** | The largest (nixpkgs) | Everything; reproducible environments | Claude Code not in nixpkgs (proprietary); community flakes download the publisher's binary, verified only as far as each flake pins it | Broad: hundreds of packages, similar to Homebrew | Many JDKs | Linux, macOS |
| **SDKMAN!** | Dozens of candidates | The JVM ecosystem | No | None | Many vendors and versions; Kotlin, Scala, GraalVM … | Linux, macOS, WSL |
| **asdf, mise** | Hundreds of plugins (mise also uses the aqua registry) | Language runtimes per project | Through community plugins or mise's npm backend | Broad, through community plugins or the aqua registry | Through plugins | Linux, macOS |
| **aqua** | Thousands of registry entries | CLI tools from GitHub releases | Codex; Claude Code is not published as GitHub release assets | Broad: most Kubernetes CLIs published as GitHub releases | Little | Linux, macOS, Windows |
| **eget, ubi, `curl \| sh`** | Anything with a release asset or install script | Single tools | Yes, through the publishers' own install scripts, unpinned | Any with a release asset or install script, one at a time, unpinned | By hand | Any |

Proprietary tools such as Claude Code and Oracle JDK cannot be redistributed, so a distribution can at best ship a
downloader for them, which then has to verify the publisher's download itself. Toolshed is that downloader for every
tool: each download is checked against the SHA-256 recorded in Git before it is unpacked or run.

When something else fits better:

- Tool versions switched per project directory: mise, asdf or aqua.
- Many JVM SDKs and vendors (Kotlin, Scala, GraalVM, Zulu, Corretto …) switched per shell: SDKMAN!. Toolshed covers
  Temurin, Oracle JDK, Maven, mvnd and Gradle, verified like every other tool, with `profile.d/java*.sh` for
  per-shell selection (see [Activation](#activation)).
- A very large catalog, or a macOS-first workflow: Homebrew or Nix.
- Bit-for-bit reproducible builds of whole environments: Nix.

Toolshed fits when a team wants current publisher releases (Claude Code, Codex, kubectl …) without waiting for a
distribution, a verified replacement for `curl … | sh` in Dockerfiles and CI, the same versions everywhere, offline
builds, and every download traceable to its publisher in Git history.

The comparison describes typical setups as of December 2026; most of these tools can be configured more strictly.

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
`/usr/local/bin` (already on `PATH`), linked to executables and packages in `/usr/local/toolshed`. The base image needs curl and CA certificates; the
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
| [claude](tools/claude.sh) | Use Anthropic’s Claude Code to explore, edit, and test a codebase from the terminal. | `ai` `coding` | Verified executable, linked in bin |
| [codex](tools/codex.sh) | Use OpenAI’s Codex CLI to navigate a repository, edit code, and run commands. | `ai` `coding` | Two verified executables in bin |

### Build and code quality

| Tool | Description | Tags | Install scheme |
| --- | --- | --- | --- |
| [composer](tools/composer.sh) | Install and update the dependencies of PHP projects with Composer 2. | `php` `dependencies` | Verified executable, linked in bin |
| [golangci-lint](tools/golangci-lint.sh) | Run multiple Go linters together to find bugs and style issues. | `go` `linting` | Verified executable, linked in bin |
| [gradle](tools/gradle.sh) | Build JVM projects with Gradle (needs a Java installation to run). | `jvm` `build` | Verified package in opt, entry points linked in bin |
| [knockout.sh](tools/knockout.sh.sh) | Run test directories of shell scripts and Python unittests with TAP and JUnit XML reports. | `testing` `bash` `tap` `junit` | Verified executable, linked in bin |
| [maven310](tools/maven310.sh) | Build and package JVM projects with the Apache Maven 3.10 release line. | `jvm` `build` | Verified package in opt, entry points linked in bin |
| [maven39](tools/maven39.sh) | Build and package JVM projects with Apache Maven 3.9, including on Java 8. | `jvm` `build` | Verified package in opt, entry points linked in bin |
| [mvnd](tools/mvnd.sh) | Speed up repeated Maven builds by keeping a JVM running between invocations. | `jvm` `build` | Verified package in opt, entry points linked in bin |
| [shellcheck](tools/shellcheck.sh) | Find bugs and pitfalls in shell scripts with static analysis. | `shell` `linting` | Verified executable, linked in bin |
| [shfmt](tools/shfmt.sh) | Format and parse shell scripts consistently with shfmt. | `shell` `formatting` | Verified executable, linked in bin |

### Container images and supply-chain security

| Tool | Description | Tags | Install scheme |
| --- | --- | --- | --- |
| [cosign](tools/cosign.sh) | Sign container images and verify signatures and attestations. | `containers` `signing` | Verified executable, linked in bin |
| [crane](tools/crane.sh) | Inspect and copy container images directly between registries. | `containers` `registries` | Verified executable, linked in bin |
| [trivy](tools/trivy.sh) | Scan container images and source repositories for vulnerabilities, secrets, and misconfigurations. | `containers` `security` | Verified executable, linked in bin |

### Developer utilities

| Tool | Description | Tags | Install scheme |
| --- | --- | --- | --- |
| [gh](tools/gh.sh) | Manage GitHub pull requests, issues, and workflow runs from the terminal. | `git` `collaboration` | Verified executable, linked in bin |
| [jq](tools/jq.sh) | Query, filter and transform JSON from the command line. | `json` `data-processing` | Verified executable, linked in bin |
| [toolshed](tools/toolshed.sh) | Install verified development tools and manage their recorded releases with the toolshed command. | `installation` `version-management` | Symlink in bin to toolshed in this checkout |
| [yq](tools/yq.sh) | Query and edit YAML and other structured data from the command line with Mike Farah’s yq. | `yaml` `data-processing` | Verified executable, linked in bin |

### Kubernetes development and operations

| Tool | Description | Tags | Install scheme |
| --- | --- | --- | --- |
| [cloud-provider-kind](tools/cloud-provider-kind.sh) | Provision load balancers for Kubernetes services in local kind clusters. | `kubernetes` `networking` | Verified executable, linked in bin |
| [clusterctl](tools/clusterctl.sh) | Initialize and upgrade Cluster API providers in a Kubernetes management cluster. | `kubernetes` `cluster-management` | Verified executable, linked in bin |
| [controller-gen](tools/controller-gen.sh) | Generate Kubernetes resource definitions, RBAC manifests, and Go code from source markers. | `kubernetes` `code-generation` | Verified executable, linked in bin |
| [helm](tools/helm.sh) | Package, install, and upgrade Kubernetes applications using charts. | `kubernetes` `deployment` | Verified executable, linked in bin |
| [kind](tools/kind.sh) | Run local Kubernetes clusters with containers as nodes. | `kubernetes` `testing` | Verified executable, linked in bin |
| [kubebuilder](tools/kubebuilder.sh) | Scaffold Go projects for Kubernetes APIs and controllers. | `kubernetes` `go` `code-generation` | Verified executable, linked in bin |
| [kubeconform](tools/kubeconform.sh) | Validate Kubernetes manifests against resource schemas. | `kubernetes` `validation` | Verified executable, linked in bin |
| [kubectl](tools/kubectl.sh) | Inspect cluster resources, apply manifests, and troubleshoot workloads from the command line. | `kubernetes` `cluster-management` | Verified executable, linked in bin |
| [kustomize](tools/kustomize.sh) | Customize Kubernetes manifests with overlays and patches. | `kubernetes` `configuration` | Verified executable, linked in bin |
| [setup-envtest](tools/setup-envtest.sh) | Manage local API server and etcd binaries for Kubernetes controller integration tests. | `kubernetes` `testing` | Verified executable, linked in bin |

### Languages and runtimes

| Tool | Description | Tags | Install scheme |
| --- | --- | --- | --- |
| [bun](tools/bun.sh) | Run JavaScript and TypeScript, install packages, bundle applications, and run tests. | `javascript` `typescript` `runtime` | Verified executable, linked in bin |
| [deno](tools/deno.sh) | Run JavaScript and TypeScript with Deno, a secure runtime with built-in tooling. | `javascript` `typescript` `runtime` | Verified executable, linked in bin |
| [go](tools/go.sh) | Build, test, and format Go programs with the Go toolchain. | `go` `compiler` | Verified package in opt, entry points linked in bin |
| [java21](tools/java21.sh) | Compile and run Java 21 LTS applications with the Eclipse Temurin JDK. | `jvm` `compiler` | Verified package in opt, entry points linked in bin (source [`profile.d/java21.sh`](profile.d/java21.sh)) |
| [java25](tools/java25.sh) | Compile and run Java 25 applications with the Eclipse Temurin JDK. | `jvm` `compiler` | Verified package in opt, entry points linked in bin (source [`profile.d/java25.sh`](profile.d/java25.sh)) |
| [java8](tools/java8.sh) | Build and run applications targeting Java 8 with the Eclipse Temurin JDK. | `jvm` `compiler` | Verified package in opt (source [`profile.d/java8.sh`](profile.d/java8.sh)) |
| [node16](tools/node16.sh) | Run JavaScript build tools that still need Node.js 16, the final release of its line. | `javascript` `runtime` | Verified package in opt, entry points linked in bin |
| [node22](tools/node22.sh) | Run server-side JavaScript and command-line tools with the Node.js 22 LTS line. | `javascript` `runtime` | Verified package in opt, entry points linked in bin |
| [node24](tools/node24.sh) | Run server-side JavaScript and command-line tools with the Node.js 24 LTS line. | `javascript` `runtime` | Verified package in opt, entry points linked in bin (source [`profile.d/node24.sh`](profile.d/node24.sh)) |
| [nvm](tools/nvm.sh) | Install Node.js releases and switch between them in the current shell. | `javascript` `version-management` | Verified Git archive in the NVM directory |
| [oracle-java25](tools/oracle-java25.sh) | Compile and run Java 25 applications with Oracle’s JDK distribution. | `jvm` `compiler` | Verified package in opt (source [`profile.d/oracle-java25.sh`](profile.d/oracle-java25.sh)) |
| [pnpm](tools/pnpm.sh) | Install JavaScript dependencies quickly and disk-efficiently with pnpm. | `javascript` `package-manager` | Verified package in opt, entry points linked in bin |
| [uv](tools/uv.sh) | Manage Python versions, virtual environments and packages with Astral’s uv. | `python` `package-manager` | Verified package in opt, entry points linked in bin |

### Profiling and load testing

| Tool | Description | Tags | Install scheme |
| --- | --- | --- | --- |
| [async-profiler](tools/async-profiler.sh) | Profile CPU usage, allocations, and lock contention in JVM applications. | `jvm` `profiling` | Verified package in opt, entry points linked in bin |
| [h2load](tools/h2load.sh) | Benchmark HTTP servers under concurrent load with nghttp2’s HTTP/2 client. | `http` `load-testing` | Verified package in opt, entry points linked in bin |
| [hsdis](tools/hsdis.sh) | Show the machine code the JIT compiles with -XX:+PrintAssembly, using the HotSpot disassembler plugin for Java 25. | `jvm` `profiling` `disassembler` | Verified package in opt |
| [shb](tools/shb.sh) | Generate HTTP traffic using Linux io_uring to benchmark HTTP/1.1, HTTP/2, and HTTP/3 servers. | `http` `load-testing` | Verified executable, linked in bin |
| [vegeta](tools/vegeta.sh) | Send HTTP requests at a specified rate and report latency and throughput. | `http` `load-testing` | Verified executable, linked in bin |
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

Tools support Linux x86_64 and arm64 with glibc; Vegeta also supports macOS on both. Maven Daemon supports Linux
x86_64 only. Releases recorded before a tool gained arm64 support have x86_64 records only, so on arm64 the default
is the newest release recorded for it. Installers reject unsupported platforms.
Use `TOOL@VERSION` to select a recorded version other than the default (`TOOLSHED_OVERRIDE_TOOL_VERSION` does the
same for scripts); availability depends on the platform.

## Default versions and install records

By default `toolshed install` takes the newest version in `metadata/artifacts/` that is complete for the current
platform. A delay is optional: with `--delay-days DAYS` (on `install` and `update`), or `TOOLSHED_DELAY_DAYS` set in the
configuration file (`~/.config/toolshed/env.sh`) for every command, only versions discovered at least that many days ago count, and if none is that old, the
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

Each install is recorded outside the checkout, in `TOOLSHED_STATE_DIR` (default `~/.local/state/toolshed`), with
the version and why it was chosen. `toolshed log [TOOL]` prints the log; `toolshed installed` shows the detected
version.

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
| `date` | `YYYY.MM.DD`, e.g. `2026.08.21`, for builds that carry no version, only a date (hsdis: the `Last-Modified` day of its download) | as given | none; the publisher's date |

All schemes are dotted numbers compared part by part, with missing parts counting as zero
(`25.0.5` < `25.0.5.1` < `25.0.6`).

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
on `PATH` in the current shell, or `profile.d/java25.sh` (`profile.d/java21.sh`) to set
`JAVA_HOME` and put that Eclipse Temurin Java first. The Temurin lines `java21` and `java25` each provide their own
`java21`/`java25` command; `java`, `javac` and the other JDK commands belong to the first one installed. Oracle JDK is installed by
`toolshed install oracle-java25` into opt only (no `bin` links); source
`profile.d/oracle-java25.sh` to use it. Source `belts/n24j25.sh` to activate Node 24 and Java 25 in the
current shell. These scripts do not install missing tools.
The profiles select the version recorded as installed in `TOOLSHED_STATE_DIR`, including after an installation
with an override. Without a record (installs made before records existed), the Java profiles use the newest
installed version directory, and the Node profile the newest installed Node 24 directory.

Eclipse Temurin Java 8 (`toolshed install java8`) is a full JDK (compiler and runtime) installed into
`$TOOLSHED_OPT_DIR/java8/<version>` only; it adds no `bin` links, so `java` and `javac` in
`TOOLSHED_BIN_DIR` stay with the default Java line. Opt in per shell by sourcing `profile.d/java8.sh`, which sets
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

Some release lines provide the same commands: `node16`, `node22` and `node24` all provide `node`, `npm` and `npx`,
`maven39` and `maven310` both provide `mvn`, and `java21` and `java25` provide `java`, `javac` and the other JDK
commands. Each line always gets its own command (`node16`, `node22`, `mvn39`, `mvn310`, `java21`, `java25`). The shared commands belong to the first line installed; installing another line leaves them alone and
says so. `toolshed install --default TOOL` makes TOOL's line the default, moving all of its shared commands:

```bash
toolshed install node22 node16     # node, npm and npx run Node 22; node16 runs Node 16
toolshed install --default node16  # node, npm and npx now run Node 16
```

A `java25` installed before the Java lines shared their commands keeps working; run `toolshed install java25` once to
add the `java25` command and record it as the owner of `java` and the other JDK commands.

The owner of each shared command is recorded in `TOOLSHED_STATE_DIR/defaults/<command>`, and `toolshed installed`
lists them. Updates and new versions of the default line move its commands along; `toolshed update` and installs
started by another tool never change the default. A shared command that was removed goes to the next line installed.
A file or link that Toolshed did not install is only replaced with `--default`.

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
- A command in `TOOLSHED_BIN_DIR` that is a regular file or links outside Toolshed's directories (for example `pnpm`
  linked into NVM's Node) is not Toolshed's: `toolshed installed` lists it as such, `toolshed update` leaves it alone,
  and `toolshed install` replaces it only with `--force-update`.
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
  for that many days (`--delay-days 0` overrides a delay set in `~/.config/toolshed/env.sh`). With a delay, the installed version remains
  eligible, including for repairs. With `--as-of TIME` (or
  from a release) tools can also move back to an older version.
- `toolshed version TOOL` prints the installed version of a tool. `toolshed version --verify TOOL` first checks that
  the installed files are the verified ones (it may download the original to compare, unless `--offline`).
  `toolshed version`, `-V` and `--version` print Toolshed's own version.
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
recorded in either counts, also for default versions. Maintainers record into the checkout to commit the result with
`toolshed discover --into-checkout [TOOL[@VERSION]...]` (`lib/discover-tool.sh --into-checkout TOOL`), as the
discovery workflow does.

Discovery records where each release came from in `provenance/`: when it was first verified, the checksum source,
the download URL, the server's address and its TLS certificate. Versions without a recorded discovery time are
not eligible for delayed updates until rediscovered; without a delay they are eligible immediately.

Only tools found in Toolshed’s configured directories are considered. NVM is a separate tool; Toolshed's Node.js
lines do not use it. NVM updates preserve Node versions and settings, and back up replaced files. NVM publishes no
checksummed archive, so the first install needs `git` to build the pinned one; later installs work offline.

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

Configure Toolshed in `~/.config/toolshed/env.sh` (`$XDG_CONFIG_HOME/toolshed/env.sh`; `TOOLSHED_CONFIG` names
another file, and set but empty none is read), which `lib/env.sh` sources before its defaults, with plain assignments
such as `TOOLSHED_HOME=/data/toolshed`. It sets the download cache (default `~/.cache/toolshed/downloads`), the command directory on
your `PATH` (`TOOLSHED_BIN_DIR`, `~/.local/bin`), Toolshed's own directory (`TOOLSHED_HOME`, `~/.toolshed`) with
its executables (`TOOLSHED_EXEC_DIR`, `~/.toolshed/bin`) and packages (`TOOLSHED_OPT_DIR`, `~/.toolshed/opt`),
install records (`~/.local/state/toolshed`), NVM directory, NVM Git cache, Claude settings file, and the optional
default delay before new releases are used (`TOOLSHED_DELAY_DAYS`, 0).
Run as root (effective UID 0), these default to system-wide locations instead: `/var/cache/toolshed/downloads`,
`/usr/local/bin`, `/usr/local/toolshed` (with `bin/` and `opt/`) and `/var/lib/toolshed`. The NVM directory, NVM Git
cache and Claude settings stay under root's `$HOME`, as they are per user.
`TOOLSHED_BIN_DIR` only gets links; the files are in `TOOLSHED_HOME`. Installing a new version of a package removes
the versions it replaces unless one is pinned or still linked (`TOOLSHED_KEEP_VERSIONS=1` keeps them all).

Older Toolshed versions wrote executables straight into `~/.local/bin` and packages into `~/opt` (as root `/opt`).
A regular file in `~/.local/bin` is never taken for Toolshed's, whoever wrote it: `toolshed installed` lists it as
not Toolshed's, and `toolshed install --force-update TOOL...` replaces it with a link to a verified copy.
`toolshed update` moves packages from `~/opt` into `~/.toolshed` (from the verified download cache, downloading only
what is not cached); the old package directories are left for you to delete, as a running JDK or Node may still use
them. If moving fails, the old install keeps working.
The values in `lib/env.sh` and the configuration file are defaults: an exported, non-empty `TOOLSHED_*` variable
overrides them, for example `TOOLSHED_BIN_DIR=/tmp/bin toolshed install yq`. Child installers started by `toolshed update` inherit the same overrides.
The tests drop exported `TOOLSHED_*` variables and set `TOOLSHED_CONFIG` empty so they never touch the configured
directories.

Release metadata lives in `metadata/artifacts/<tool>.psv`: one row per version and artifact with its SHA-256,
discovery time and, where it cannot be derived from the version, its download URL. Recorded digests and URLs never
change.

Downloads are cached under `TOOLSHED_DOWNLOAD_DIR/<platform>/` and verified on every use. Normal installs remain
offline when the required verified cache exists.

`toolshed discover [TOOL...]` discovers and caches verified releases without installing
them. Set `TOOLSHED_GITHUB_TOKEN` to a GitHub token (for example `$(gh auth token)`) for discovery: unauthenticated
GitHub API requests are rate limited. A publisher answering "too many requests" (HTTP 429) makes discovery skip
that tool with a warning. Normal installs use the recorded default version unless a version is selected.
Claude’s built-in updater is disabled; use `toolshed discover` and `toolshed update`. Downloads, including cached files, are
verified before use. Checksums and download URLs are recorded in `metadata/artifacts/`, their sources
(checksum URL, peer address, TLS certificate) in `metadata/provenance/`, and smoke-test results in the commit
messages that add or update a tool.

The GitHub Actions discovery workflow runs hourly and can also be started manually.
It runs discovery on Linux x86_64 and then on Linux arm64, each for every tool with discovery built for that
platform, and commits each tool's verified metadata separately to `main`. Every leg verifies all platforms' downloads
but extracts and smoke-tests only its own, so the arm64 leg tests the arm64 archives the x86_64 leg recorded.
If a discovery fails, the workflow continues scanning other tools and reports a
failure after pushing successful commits. Repository settings must permit the
workflow token to push to `main`, including any applicable branch protection rules.

## License

Copyright 2026 Jens Wilke. Toolshed is licensed under the Apache License 2.0, see [LICENSE](LICENSE). The tools it
installs keep their own licenses, recorded per version (see [Licenses](#licenses)). To contribute, see
[CONTRIBUTING.md](CONTRIBUTING.md).

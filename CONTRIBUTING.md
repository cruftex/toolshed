# Contributing to Toolshed

Thanks for helping. Toolshed installs verified, recorded tool versions, so most contributions are either a new or
updated tool, or a change to the shared install and discovery logic. [AGENTS.md](AGENTS.md) holds the detailed
project rules; it is written for AI coding agents and human contributors alike.

## Before you start

Open an issue before adding a new tool or making a larger change, so we can agree on the approach. Linux x86_64 
and aarch64 with glibc is the main platform; other platforms are welcome where the publisher provides verified downloads.

## Setup

```bash
git clone https://github.com/cruftex/toolshed.git
cd toolshed
bin/toolshed install toolshed
```

The tests need `knockout.sh` on the `PATH` (`bin/toolshed install knockout.sh`), Python 3 and jq
(`python3 -m unittest discover -s tests` runs the Python tests alone); discovery also needs jq and Python 3.

## Adding or updating a tool

- Each tool is one descriptor, `tools/<tool>.sh`: a few `key=value` settings and, where needed, small hook functions.
  Start from a similar tool.
- Record releases with `toolshed discover --into-checkout TOOL`. It downloads each supported platform's file,
  verifies it against the publisher's checksums or signatures, and records the version, digest, license and
  provenance in `metadata/`. Never edit `metadata/` by hand. Set `TOOLSHED_GITHUB_TOKEN` (for example
  `TOOLSHED_GITHUB_TOKEN=$(gh auth token)`) to avoid GitHub's low API rate limit for unauthenticated requests.
- DO NOT run `scripts/update-readme.sh`.
- Smoke-test the install in temporary directories, for example
  `TOOLSHED_BIN_DIR=/tmp/t/bin TOOLSHED_HOME=/tmp/t/home TOOLSHED_STATE_DIR=/tmp/t/state toolshed install TOOL`,
  and describe the test and its result in the commit message.

## Code changes

Toolshed is Bash with standard utilities; Python only where it has a real advantage. Put reusable mechanics in
`lib/`, keep descriptors declarative, and give new library functions a unit test in a
`tests/knockout-tests/*.turbo.suite.sh`. Document a detail as a comment at the code that implements it; README is for
users, AGENTS.md for rules that span files.

## Checks before a pull request

```bash
bash -n lib/*.sh tools/*.sh bin/toolshed
cd tests && knockout.sh
```

## Commits and pull requests

Keep commits small and focused, and say why in the message. One pull request per topic.

## License

Contributions are accepted under the [Apache License 2.0](LICENSE), the project's license (section 5 of the
license: inbound = outbound). There is no contributor license agreement.

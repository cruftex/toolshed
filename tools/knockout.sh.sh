kind=bin
category='Build and code quality'
description='Run test directories of shell scripts and Python unittests with TAP and JUnit XML reports.'
tags='testing bash tap junit'
repo=cruftex/knockout.sh
tag=v
asset=knockout.sh
archive=binary
checksum=sha256sum:.sha256
platforms='linux-x64 linux-aarch64'
license=apache-2.0
version_match='{version}'

# The tool is named knockout.sh, like its command and the project's domain, so the name cannot clash with another
# knockout; hence the descriptor file name knockout.sh.sh.
# knockout.sh is one platform-independent Bash script; each platform records the same digest. A release embeds its
# version, which `knockout.sh --version` prints alone.

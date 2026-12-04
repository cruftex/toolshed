kind=bin
category='Languages and runtimes'
description='Run JavaScript and TypeScript, install packages, bundle applications, and run tests.'
tags='javascript typescript runtime'
repo=oven-sh/bun
tag=bun-v
asset='bun-{platform}.zip'
platforms='linux-x64 linux-aarch64'
member='bun-{platform}/bun'
archive=zip
# bunx is a relative symlink to the bun executable.
links=bun=bunx
version_match='{version}'
license=mit+third-party
license_file=LICENSE.md

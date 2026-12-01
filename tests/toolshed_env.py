"""Import first in every test module: drops exported TOOLSHED_* variables from this process's environment.

The repository's `env` file only supplies defaults, so an exported TOOLSHED_* value (for example a developer's
TOOLSHED_BIN_DIR) would otherwise redirect installers run by the tests into real directories. Subprocesses inherit
the cleaned environment whether or not a test passes `env=`.
"""

import os

for _name in [name for name in os.environ if name.startswith('TOOLSHED_')]:
    del os.environ[_name]

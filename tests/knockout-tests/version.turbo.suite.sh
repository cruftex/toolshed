#!/usr/bin/env bash
# Unit tests for the version schemes in lib/install.sh.
set -euo pipefail
source <(knockout.sh fn-suite)
source "$TESTSUITE_DIR/../../lib/install.sh"
source "$TESTSUITE_DIR/lib/helpers.sh"

# SCHEME VERSION accepted|rejected. semver2: the SemVer 2.0.0 version core MAJOR.MINOR.PATCH, without pre-release or
# build parts; jdk-jep322: recorded JEP 322 versions have three to five numeric parts; major-minor: MAJOR.MINOR with an
# optional PATCH; date: YYYY.MM.DD.
d_version_valid() {
    cat <<'ROWS'
semver2 1.2.3 accepted
semver2 0.0.0 accepted
semver2 25.0.5 accepted
semver2 1.27.10 accepted
semver2 25 rejected
semver2 1.2 rejected
semver2 1.2.3.4 rejected
semver2 1.2.3-rc1 rejected
semver2 1.2.3+4 rejected
semver2 v1.2.3 rejected
semver2 '' rejected
semver2 ' 1.2.3' rejected
semver2 1..3 rejected
jdk-jep322 25.0.0 accepted
jdk-jep322 25.0.5 accepted
jdk-jep322 25.0.5.1 accepted
jdk-jep322 25.0.5.1.2 accepted
jdk-jep322 25 rejected
jdk-jep322 25.0 rejected
jdk-jep322 25.0.5.1.2.3 rejected
jdk-jep322 25.0.5+8 rejected
jdk-jep322 25.0.5-ea rejected
jdk-jep322 25.0.5. rejected
major-minor 4.6 accepted
major-minor 4.2.1 accepted
major-minor 0.0 accepted
major-minor 10.20.30 accepted
major-minor 4 rejected
major-minor 4.2.1.1 rejected
major-minor 4.6-rc1 rejected
major-minor v4.6 rejected
major-minor 4.6. rejected
major-minor '' rejected
major-minor 4..6 rejected
date 2026.08.21 accepted
date 2027.12.01 accepted
date 2026.8.21 rejected
date 26.08.21 rejected
date 2026.08 rejected
date 2026-08-21 rejected
date 2026.08.21.1 rejected
date '' rejected
ROWS
}

t_version_valid() {
    echo "# $1: [$2] is $3"
    local actual=rejected
    if version_valid "$2" "$1"; then actual=accepted; fi
    assert_eq "$actual" "$3" "$1 [$2]"
}

t_major_minor_versions_sort_numerically() {
    echo "# major-minor versions are recorded as given and sort numerically"
    assert_eq "$(printf '%s\n' 4.6 4.2.1 4.10 4.2 | sort -V | paste -sd, -)" 4.2,4.2.1,4.6,4.10 order
}

t_date_versions_sort_by_day() {
    echo "# date versions are zero-padded, so they sort by day"
    assert_eq "$(printf '%s\n' 2026.10.02 2026.08.21 2025.12.31 2026.08.03 | sort -V | paste -sd, -)" \
        2025.12.31,2026.08.03,2026.08.21,2026.10.02 order
}

t_scheme_defaults_to_the_loaded_tool() {
    echo "# without an explicit scheme, the loaded tool's version_scheme applies (semver2 when none is loaded)"
    assert_eq "$(tool_version_scheme)" semver2 'no tool'
    ! version_valid 25.0.5.1 || fail 'four parts accepted without a tool'
    declare -gA tool=([version_scheme]=jdk-jep322)
    assert_eq "$(tool_version_scheme)" jdk-jep322 'loaded tool'
    version_valid 25.0.5.1 || fail 'four parts rejected for a jdk-jep322 tool'
    tool=()
    assert_eq "$(tool_version_scheme)" semver2 'tool without setting'
}

t_unknown_scheme_fails() {
    echo "# an unknown scheme is an error, not an invalid version"
    local error
    error=$( (version_valid 1.2.3 calver) 2>&1) && fail 'unknown scheme accepted'
    [[ $error == *'Unknown version scheme: calver'* ]] || fail "unexpected error: $error"
    ! (version_regex calver) 2>/dev/null || fail 'unknown scheme has a regex'
    error=$( (version_valid 1.2.3 semver) 2>&1) && fail 'old scheme name semver accepted'
    [[ $error == *'Unknown version scheme: semver'* ]] || fail "unexpected error: $error"
    declare -gA tool=([version_scheme]=semver)
    ! (version_valid 1.2.3) 2>/dev/null || fail 'descriptor with old scheme name accepted'
}

# FUNCTION INPUT EXPECTED: JEP 322 prints versions without trailing zero parts; records pad them to three parts.
d_jdk_version_forms() {
    cat <<'ROWS'
jdk_display_version 25.0.0 25
jdk_display_version 25.0.5 25.0.5
jdk_display_version 25.0.5.1 25.0.5.1
jdk_display_version 25.0.5.0 25.0.5
jdk_display_version 25.0.10 25.0.10
jdk_recorded_version 25 25.0.0
jdk_recorded_version 25.1 25.1.0
jdk_recorded_version 25.0.5.1 25.0.5.1
ROWS
}

t_jdk_version_forms() {
    echo "# $1 $2 is $3"
    assert_eq "$("$1" "$2")" "$3" "$1 $2"
}

t_java_is_installed_compares_the_printed_form() {
    echo "# java_is_installed checks a recorded version against what the JDK prints"
    local jdk
    case_dir=$(mktemp -d "${TMPDIR:-/tmp}/toolshed test.XXXXXXXX")
    trap 'rm -rf -- "$case_dir"' EXIT
    jdk="$case_dir/j d k"
    mkdir -p -- "$jdk/bin"
    printf '#!/bin/sh\necho "openjdk 25 2025-09-16 LTS"\n' > "$jdk/bin/java"
    printf '#!/bin/sh\necho "javac 25"\n' > "$jdk/bin/javac"
    chmod +x -- "$jdk/bin/java" "$jdk/bin/javac"
    java_is_installed "$jdk" 25.0.0 || fail 'GA rejected'
    ! java_is_installed "$jdk" 25.0.5 || fail 'other version accepted'
    printf '#!/bin/sh\necho "openjdk 25.0.5.1 2026-11-18 LTS"\n' > "$jdk/bin/java"
    printf '#!/bin/sh\necho "javac 25.0.5.1"\n' > "$jdk/bin/javac"
    java_is_installed "$jdk" 25.0.5.1 || fail 'patch release rejected'
    ! java_is_installed "$jdk" 25.0.5 || fail 'patch release accepted as its update'
}

testsuite_main "$@"

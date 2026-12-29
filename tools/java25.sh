kind=opt
category='Languages and runtimes'
description='Compile and run Java 25 applications with the Eclipse Temurin JDK.'
tags='jvm compiler'
repo=adoptium/temurin25-binaries
url=recorded
platforms='linux-x64 linux-aarch64'
root='*'
# The line's own command; java, javac and the other JDK commands belong to the first Java line installed
# (`toolshed install --default java25` moves them).
links=bin/java=java25
default_links='bin/*'
executable=java25
# Detected by its version directory, so installs from before `java25` existed are found and repaired.
detect=dirs
version_scheme=jdk-jep322
license=gpl-2.0-classpath

# Versions follow JEP 322 and may have four parts (25.0.5.1); GA releases are recorded as 25.0.0.

tool_validate() {
    java_is_installed "$1" "$2"
}

# Link an installed hsdis disassembler plugin into the JDK (tools/hsdis.sh).
tool_after_install() {
    link_hsdis "$TOOLSHED_OPT_DIR/java25/$1"
}

tool_latest() {
    adoptium_latest 25 "$1"
}

tool_license() {
    adoptium_license 25 "$2" "$3"
}

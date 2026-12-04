kind=opt
category='Languages and runtimes'
description='Compile and run Java 21 LTS applications with the Eclipse Temurin JDK.'
tags='jvm compiler'
repo=adoptium/temurin21-binaries
url=recorded
platforms='linux-x64 linux-aarch64'
root='*'
# The line's own command; java, javac and the other JDK commands belong to the first Java line installed
# (`toolshed install --default java21` moves them).
links=bin/java=java21
default_links='bin/*'
executable=java21
# Detected by its version directory, so installs from before `java21` existed are found and repaired.
detect=dirs
version_scheme=jdk-jep322
license=gpl-2.0-classpath

# Versions follow JEP 322 and may have four parts (21.0.5.1); GA releases are recorded as 21.0.0.

tool_validate() {
    java_is_installed "$1" "$2"
}

tool_latest() {
    adoptium_latest 21 "$1"
}

tool_license() {
    adoptium_license 21 "$2" "$3"
}

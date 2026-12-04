kind=opt
category='Build and code quality'
description='Build and package JVM projects with Apache Maven 3.9, including on Java 8.'
tags='jvm build'
repo=apache/maven
tag=maven-
url='https://repo.maven.apache.org/maven2/org/apache/maven/apache-maven/{version}/apache-maven-{version}-bin.tar.gz'
platforms='linux-x64 linux-aarch64'
root='apache-maven-{version}'
version_prefix=3.9.
discover_version=yes
links=bin/mvn=mvn39
default_links=bin/mvn
executable=mvn39
license=apache-2.0

tool_validate() {
    maven_is_installed "$1" "$2"
}

tool_latest() {
    maven_latest 3.9 "$1"
}

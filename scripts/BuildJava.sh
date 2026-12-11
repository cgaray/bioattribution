#!/usr/bin/env bash
set -eu -o pipefail
. "$(dirname "$0")/load_config.sh"
cd "${javapath}"
mkdir -p "${javapath}/biosampleparser"
rm -f "${javapath}"/biosampleparser/*.class
javac -cp "${classpath}" -d "${javapath}" *.java

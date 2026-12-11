#!/usr/bin/env bash
set -eu -o pipefail
# shellcheck source=load_config.sh
. "$(dirname "$0")/load_config.sh"
cd "${javapath}"
mkdir -p "${javapath}/biosampleparser"
rm -f "${javapath}"/biosampleparser/*.class
javac -cp "${classpath}" -d "${javapath}" ./*.java

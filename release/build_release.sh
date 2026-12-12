#!/usr/bin/env bash
# Builds the release files for one version of bioattribution.
#
#   release/build_release.sh <version> [output-dir]
#
# <version> is a semantic version such as 1.0.0 (a leading "v" is dropped).
# It must have a "## [<version>]" section in CHANGELOG.md.
#
# Writes to <output-dir> (default: dist/):
#   bioattribution-<version>.tar.gz   install bundle (see below)
#   bioattribution-<version>.zip      the same files as a zip
#   release-notes.md                  the CHANGELOG.md section for <version>
#   SHA256SUMS                        checksums of the two archives
#
# The bundle holds the committed files of HEAD that an installation uses:
# scripts/, JAVA/ (sources and the bundled jars), the LabKey module in
# datatools/, the README, CHANGELOG, license and the original MITRE
# documentation. Tests, CI files and this directory are left out. It adds
#   VERSION                                    the version number
#   JAVA/bioattribution-parser-<version>.jar   the parser, compiled for Java 8
# install.py still compiles the parser itself, exactly as from a git checkout;
# the jar is for running the parser by hand:
#   java -jar JAVA/bioattribution-parser-<version>.jar
# It finds the JDBC driver and XOM through its manifest, so keep it in JAVA/.
#
# Only committed files go in: uncommitted changes and ignored files (such as
# config.properties) are never packaged. Needs git, javac 8+, jar, tar, gzip,
# zip and sha256sum.
set -eu -o pipefail

if [ $# -lt 1 ] || [ $# -gt 2 ]; then
  echo "usage: $0 <version> [output-dir]" >&2
  exit 2
fi
version="${1#v}"
if ! [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]]; then
  echo "Version must look like 1.2.3 or 1.2.3-rc.1, got '$1'." >&2
  exit 2
fi

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
outdir="$(mkdir -p "${2:-${repo}/dist}" && cd "${2:-${repo}/dist}" && pwd)"
name="bioattribution-${version}"
cd "$repo"

notes="$("${repo}/release/release_notes.sh" "$version")"

# The parser's classpath, from the same place the pipeline reads it.
jdbc_jar="$(sed -n 's|^classpath=.*/\(postgresql-[^:/"]*\.jar\).*|\1|p' scripts/load_config.sh)"
xom_jar="$(sed -n 's|^classpath=.*/\(xom-[^:/"]*\.jar\).*|\1|p' scripts/load_config.sh)"
for jar_file in "$jdbc_jar" "$xom_jar"; do
  if [ -z "$jar_file" ] || ! git cat-file -e "HEAD:JAVA/${jar_file}" 2>/dev/null; then
    echo "Could not find the parser's jars from scripts/load_config.sh in JAVA/." >&2
    exit 1
  fi
done

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
stage="${work}/${name}"
mkdir -p "$stage"

# Committed files only, with the development-only paths removed.
git archive --format=tar HEAD | tar -x -C "$stage"
rm -rf "${stage}/.github" "${stage}/tests" "${stage}/release" \
       "${stage}/.gitignore" "${stage}/.gitattributes" "${stage}/.shellcheckrc"
printf '%s\n' "$version" > "${stage}/VERSION"

# Compile the parser for Java 8, whichever JDK runs this.
mkdir -p "${work}/classes"
if javac --release 8 -version >/dev/null 2>&1; then
  target=(--release 8)
else
  target=(-source 8 -target 8)
fi
javac "${target[@]}" -nowarn -encoding UTF-8 \
  -cp "${stage}/JAVA/${jdbc_jar}:${stage}/JAVA/${xom_jar}" \
  -d "${work}/classes" "${stage}"/JAVA/*.java
cat > "${work}/manifest.txt" <<MANIFEST
Main-Class: biosampleparser.BioSampleParser
Class-Path: ${jdbc_jar} ${xom_jar}
Implementation-Title: bioattribution BioSample parser
Implementation-Version: ${version}
MANIFEST
jar_name="bioattribution-parser-${version}.jar"
# Fixed timestamps keep the archives the same from one build to the next.
epoch="$(git log -1 --format=%ct HEAD)"
find "${work}/classes" -exec touch -h -d "@${epoch}" {} +
(cd "${work}/classes" && jar cfm "${stage}/JAVA/${jar_name}" "${work}/manifest.txt" biosampleparser)

find "$stage" -exec touch -h -d "@${epoch}" {} +
rm -f "${outdir}/${name}.tar.gz" "${outdir}/${name}.zip"
(cd "$work" && tar --sort=name --owner=0 --group=0 --numeric-owner --mtime="@${epoch}" \
   -cf - "$name" | gzip -9n > "${outdir}/${name}.tar.gz")
(cd "$work" && find "$name" -print | LC_ALL=C sort | zip -X -q -@ "${outdir}/${name}.zip")
printf '%s\n' "$notes" > "${outdir}/release-notes.md"
(cd "$outdir" && sha256sum "${name}.tar.gz" "${name}.zip" > SHA256SUMS)

echo "Built ${name} in ${outdir}:"
(cd "$outdir" && ls -l "${name}.tar.gz" "${name}.zip" release-notes.md SHA256SUMS)

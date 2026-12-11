#!/usr/bin/env bash
set -eux -o pipefail
. "$(dirname "$0")/load_config.sh"

count_files() {
  # Counts <prefix>N.xml files only (not the .long overflow file written by split_xml.awk).
  find "$1" -maxdepth 1 -type f -name "$2[0-9]*.xml" | wc -l
}

# Updating BioProject and BioSample records in the Database
java -cp "${classpath}" biosampleparser.BioSampleParser rebuilddb "${scriptpath}/config.properties"
countbiosamples=$(count_files "${biosamplefilepath}" FtpBioSample)
countbioprojects=$(count_files "${bioprojectfilepath}" FtpBioProject)
if ! java -cp "${classpath}" biosampleparser.BioSampleParser loadnewdata "${countbiosamples}" "${biosamplefilepath}/FtpBioSample" "${countbioprojects}" "${bioprojectfilepath}/FtpBioProject" "${idMapDir}/FilteredMappedIDs.out" "${scriptpath}/geomap.tsv" "${scriptpath}/config.properties" > "${javapath}/error.out" 2>&1; then
  echo "BioSampleParser failed; last lines of ${javapath}/error.out:" >&2
  tail -n 40 "${javapath}/error.out" >&2
  exit 1
fi
grep -E "^(Loaded|Skipped|Failed)" "${javapath}/error.out" || true

rm -f "${scriptpath}"/*.out

#!/usr/bin/env bash
set -eux -o pipefail
# shellcheck source=load_config.sh
. "$(dirname "$0")/load_config.sh"

count_files() {
  # Counts <prefix>N.xml and <prefix>N.xml.gz files only (not the .long
  # overflow file written by split_xml.awk).
  # -L counts links to split files too, as main.nf (Nextflow) stages them.
  find -L "$1" -maxdepth 1 -type f \( -name "$2[0-9]*.xml" -o -name "$2[0-9]*.xml.gz" \) | wc -l
}

# Updating BioProject and BioSample records in the Database.
# loadnewdata builds the new tables in a staging schema and swaps them in only
# if the whole load succeeds, so a failure here leaves the existing data as it
# was.  (Do not run "rebuilddb" first: it drops the live tables immediately.)
countbiosamples=$(count_files "${biosamplefilepath}" FtpBioSample)
countbioprojects=$(count_files "${bioprojectfilepath}" FtpBioProject)
if [ "${countbiosamples}" -eq 0 ] || [ "${countbioprojects}" -eq 0 ]; then
  echo "No split BioSample or BioProject files found (did DataSplit.sh run?); leaving the database unchanged." >&2
  exit 1
fi
if ! java -cp "${classpath}" biosampleparser.BioSampleParser loadnewdata "${countbiosamples}" "${biosamplefilepath}/FtpBioSample" "${countbioprojects}" "${bioprojectfilepath}/FtpBioProject" "${idMapDir}/FilteredMappedIDs.out" "${scriptpath}/geomap.tsv" "${scriptpath}/config.properties" > "${javapath}/error.out" 2>&1; then
  echo "BioSampleParser failed; the database still holds the previous data. Last lines of ${javapath}/error.out:" >&2
  tail -n 40 "${javapath}/error.out" >&2
  exit 1
fi
grep -E "^(Loaded|Skipped|Failed)" "${javapath}/error.out" || true

rm -f "${scriptpath}"/*.out

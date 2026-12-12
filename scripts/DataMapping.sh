#!/usr/bin/env bash
set -eux -o pipefail
# shellcheck source=load_config.sh
. "$(dirname "$0")/load_config.sh"

# Maps BioProject ids to BioSample ids with NCBI elink.  Needs only
# bioproject.xml, so it can run while the BioSample file is still being
# downloaded, split or loaded.
#
# Input:  ${bioprojectfilepath}/bioproject.xml
# Output: ${idMapDir}/FilteredMappedIDs.out (BioProject<id> TAB BioSample<id>)
#
# Pairs naming a sample that is not in the BioSample download are kept here;
# the loader skips every pair whose sample or project it did not store.

rm -f "${idMapDir}"/*appedIDs.out "${idMapDir}"/PRJNA_*.out "${scriptpath}/BioSampleIDs.out"
grep '<ArchiveID accession="PRJNA' "${bioprojectfilepath}/bioproject.xml" > "${idMapDir}/PRJNA_ID.out" || true
awk -F "\"" '{print $6;}' "${idMapDir}/PRJNA_ID.out" > "${idMapDir}/PRJNA_parsedID.out"
python "${scriptpath}/mapBioSampleBioProjectIDs.py" "${idMapDir}" "${scriptpath}"
mv "${idMapDir}/MappedIDs.out" "${idMapDir}/FilteredMappedIDs.out"

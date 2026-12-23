#!/usr/bin/env bash
set -eux -o pipefail
cd "$(dirname "$0")"
# Runs the whole update.  Each step is also a script of its own, with the
# files it reads and writes listed at its top, so a workflow manager can run
# them separately (main.nf does this with Nextflow):
#
#   DataDownload.sh bioproject -> DataSplit.sh bioproject
#                              -> DataMapping.sh            (elink, needs only bioproject.xml)
#   DataDownload.sh biosample  -> DataSplit.sh biosample
#   all of the above           -> DataUpdate.sh             (load)
#
# Here the BioProject side (split and elink mapping) runs in the background
# while the BioSample file is downloaded and split.
date
./DataDownload.sh bioproject
( ./DataSplit.sh bioproject && ./DataMapping.sh ) &
bioproject_side=$!

./DataDownload.sh biosample
./DataSplit.sh biosample
date
if ! wait "${bioproject_side}"; then
  echo "Splitting bioproject.xml or mapping BioProjects to BioSamples failed; the database is unchanged." >&2
  exit 1
fi
date
# Update database with data contained in latest download
./DataUpdate.sh
date

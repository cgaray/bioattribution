#!/usr/bin/env bash
set -eux -o pipefail
# shellcheck source=load_config.sh
. "$(dirname "$0")/load_config.sh"

# Download BioSample XML
rm -f "${biosamplefilepath}/biosample_set.xml" "${biosamplefilepath}/biosample_set.xml.gz"
wget -O "${biosamplefilepath}/biosample_set.xml.gz" https://ftp.ncbi.nlm.nih.gov/biosample/biosample_set.xml.gz
gunzip "${biosamplefilepath}/biosample_set.xml.gz"

# Download BioProject XML
rm -f "${bioprojectfilepath}/bioproject.xml"
wget -O "${bioprojectfilepath}/bioproject.xml" https://ftp.ncbi.nlm.nih.gov/bioproject/bioproject.xml

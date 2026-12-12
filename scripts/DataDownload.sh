#!/usr/bin/env bash
set -eux -o pipefail
# shellcheck source=load_config.sh
. "$(dirname "$0")/load_config.sh"

# Downloads the BioProject and BioSample XML from NCBI.
# Output: ${bioprojectfilepath}/bioproject.xml
#         ${biosamplefilepath}/biosample_set.xml.gz
# The BioSample file stays compressed (about 5 GB instead of over 60 GB):
# DataSplit.sh reads it as a stream.  Each file can be fetched on its own
# with "DataDownload.sh bioproject" or "DataDownload.sh biosample", so that
# DataMapping.sh can start as soon as bioproject.xml is in place.
what="${1:-all}"
case "${what}" in
  all|bioproject|biosample) ;;
  *) echo "usage: $0 [all|bioproject|biosample]" >&2; exit 2 ;;
esac

if [ "${what}" != biosample ]; then
  rm -f "${bioprojectfilepath}/bioproject.xml" "${bioprojectfilepath}/bioproject.xml.part"
  wget -O "${bioprojectfilepath}/bioproject.xml.part" https://ftp.ncbi.nlm.nih.gov/bioproject/bioproject.xml
  mv "${bioprojectfilepath}/bioproject.xml.part" "${bioprojectfilepath}/bioproject.xml"
fi

if [ "${what}" != bioproject ]; then
  # An uncompressed copy left by an older version is out of date and large.
  rm -f "${biosamplefilepath}/biosample_set.xml" "${biosamplefilepath}/biosample_set.xml.gz" "${biosamplefilepath}/biosample_set.xml.gz.part"
  wget -O "${biosamplefilepath}/biosample_set.xml.gz.part" https://ftp.ncbi.nlm.nih.gov/biosample/biosample_set.xml.gz
  # Catch a truncated download now rather than halfway through the split.
  gzip -t "${biosamplefilepath}/biosample_set.xml.gz.part"
  mv "${biosamplefilepath}/biosample_set.xml.gz.part" "${biosamplefilepath}/biosample_set.xml.gz"
fi

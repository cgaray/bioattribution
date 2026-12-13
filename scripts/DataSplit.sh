#!/usr/bin/env bash
set -eux -o pipefail
# shellcheck source=load_config.sh
. "$(dirname "$0")/load_config.sh"

# Splits the downloads into files of 10,000 BioSamples or 20,000 BioProjects.
# Input:  ${biosamplefilepath}/biosample_set.xml.gz (or an uncompressed
#         biosample_set.xml), ${bioprojectfilepath}/bioproject.xml
# Output: ${biosamplefilepath}/FtpBioSample<N>.xml, ${bioprojectfilepath}/FtpBioProject<N>.xml
# "DataSplit.sh biosample" or "DataSplit.sh bioproject" splits just one; with
# no argument both are split at the same time.
what="${1:-all}"
case "${what}" in
  all|bioproject|biosample) ;;
  *) echo "usage: $0 [all|bioproject|biosample]" >&2; exit 2 ;;
esac

# mawk runs split_xml.awk about 2.5 times as fast as gawk, with the same output.
if command -v mawk > /dev/null; then
  awk_cmd="mawk"
else
  awk_cmd="awk"
fi
# pigz decompresses faster than gzip when it is installed.
if command -v pigz > /dev/null; then
  gunzip_cmd="pigz -dc"
else
  gunzip_cmd="gzip -dc"
fi

split_biosample() {
  rm -f "${biosamplefilepath}"/FtpBioSample*.xml "${biosamplefilepath}/FtpBioSample.long"
  local input="${biosamplefilepath}/biosample_set.xml.gz"
  if [ ! -f "${input}" ] && [ -f "${biosamplefilepath}/biosample_set.xml" ]; then
    input="${biosamplefilepath}/biosample_set.xml"
  fi
  case "${input}" in
    *.gz) ${gunzip_cmd} "${input}" ;;
    *) cat "${input}" ;;
  esac | "${awk_cmd}" -v filePrefix="${biosamplefilepath}/FtpBioSample" -v openingTag="<BioSampleSet>" -v closingTag="</BioSampleSet>" -v beginTag1="<BioSample>" -v beginTag2="<BioSample " -v endTag="</BioSample>" -v maxRecords="10000" -f "${scriptpath}/split_xml.awk"
}

split_bioproject() {
  rm -f "${bioprojectfilepath}"/FtpBioProject*.xml "${bioprojectfilepath}/FtpBioProject.long"
  "${awk_cmd}" -v filePrefix="${bioprojectfilepath}/FtpBioProject" -v openingTag="<PackageSet>" -v closingTag="</PackageSet>" -v beginTag1="<Package>" -v beginTag2="<Package " -v endTag="</Package>" -v maxRecords="20000" -f "${scriptpath}/split_xml.awk" "${bioprojectfilepath}/bioproject.xml"
}

case "${what}" in
  biosample) split_biosample ;;
  bioproject) split_bioproject ;;
  all)
    split_bioproject &
    bioproject_pid=$!
    split_biosample
    wait "${bioproject_pid}"
    ;;
esac

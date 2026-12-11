"""Map BioProject IDs to BioSample IDs using NCBI E-utilities elink.

Usage: python mapBioSampleBioProjectIDs.py <idMapDir> <scriptpath>
Reads <idMapDir>/PRJNA_parsedID.out and writes <idMapDir>/MappedIDs.out and
<scriptpath>/BioSampleIDs.out.
"""
from __future__ import print_function

import os
import sys
import time
import xml.dom.minidom
from xml.parsers.expat import ExpatError

import requests

ELINK_URL = "https://eutils.ncbi.nlm.nih.gov/entrez/eutils/elink.fcgi"
BATCH_SIZE = 200
MAX_ATTEMPTS = 4
# NCBI allows at most 3 requests per second without an API key.
REQUEST_INTERVAL = 0.4


def batch(iterable, n=1):
    length = len(iterable)
    for ndx in range(0, length, n):
        yield iterable[ndx:min(ndx + n, length)]


def strip_quotes(path):
    # Older callers wrapped the paths in literal double quotes.
    if len(path) >= 2 and path[0] == path[-1] == '"':
        return path[1:-1]
    return path


def fetch_links(id_batch):
    """Return the elink XML for one batch of BioProject IDs, retrying on failure."""
    params = [("dbfrom", "bioproject"), ("db", "biosample")]
    params.extend(("id", index) for index in id_batch)
    for attempt in range(1, MAX_ATTEMPTS + 1):
        try:
            response = requests.post(ELINK_URL, data=params, timeout=120)
            if response.status_code == 200:
                return response.text
            reason = "HTTP %d" % response.status_code
        except requests.RequestException as error:
            reason = str(error)
        print("elink attempt %d of %d failed: %s" % (attempt, MAX_ATTEMPTS, reason),
              file=sys.stderr)
        time.sleep(2 ** attempt)
    return None


def main():
    if len(sys.argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    mappath = strip_quotes(sys.argv[1])
    scriptpath = strip_quotes(sys.argv[2])

    with open(os.path.join(mappath, 'PRJNA_parsedID.out')) as index_file:
        xml_index = [line.strip() for line in index_file if line.strip()]

    failed_batches = 0
    with open(os.path.join(mappath, 'MappedIDs.out'), 'w') as outfile, \
            open(os.path.join(scriptpath, 'BioSampleIDs.out'), 'w') as biosample_out:
        for id_batch in batch(xml_index, BATCH_SIZE):
            text = fetch_links(id_batch)
            time.sleep(REQUEST_INTERVAL)
            if text is None:
                failed_batches += 1
                print("Giving up on BioProject batch starting at " + id_batch[0], file=sys.stderr)
                continue
            try:
                dom = xml.dom.minidom.parseString(text.encode('utf-8'))
            except ExpatError:
                failed_batches += 1
                print("Unparseable elink response for batch starting at " + id_batch[0],
                      file=sys.stderr)
                continue
            for link_set in dom.getElementsByTagName('LinkSet'):
                id_list = link_set.getElementsByTagName('IdList')
                if not id_list:
                    continue
                id_nodes = id_list[0].getElementsByTagName('Id')
                if not id_nodes or id_nodes[0].firstChild is None:
                    continue
                bioproject_id = id_nodes[0].firstChild.nodeValue.strip()
                seen_ids = set()
                for link in link_set.getElementsByTagName('Link'):
                    link_ids = link.getElementsByTagName('Id')
                    if not link_ids or link_ids[0].firstChild is None:
                        continue
                    biosample_id = link_ids[0].firstChild.nodeValue.strip()
                    if biosample_id in seen_ids:
                        continue
                    seen_ids.add(biosample_id)
                    outfile.write("BioProject" + bioproject_id + "\tBioSample" + biosample_id + "\n")
                    biosample_out.write(biosample_id + "\n")

    if failed_batches:
        print("%d batch(es) could not be mapped" % failed_batches, file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())

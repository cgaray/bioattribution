"""Map BioProject IDs to BioSample IDs using NCBI E-utilities elink.

Usage: python mapBioSampleBioProjectIDs.py <idMapDir> <scriptpath>
Reads <idMapDir>/PRJNA_parsedID.out and writes <idMapDir>/MappedIDs.out and
<scriptpath>/BioSampleIDs.out.

elink takes about 0.1 s of server time per BioProject, so a request for 200
projects takes about 20 s, and with over a million projects one request at a
time would take more than a day.  NCBI limits how often requests start (3 per
second, or 10 per second with an API key), not how many are open, so many
requests run at once while the rate at which they start stays within the
limit.  With the defaults a full run takes about an hour without a key, and an
estimated 15 to 20 minutes with one.  (Asking elink for the union of several projects is much
faster, but it does not say which project each sample belongs to, and the bulk
files on the NCBI FTP site, such as SRA_Accessions.tab, miss about 40% of the
links elink reports, so neither can replace these requests.)

Environment variables (all optional):
  NCBI_API_KEY        your NCBI API key, which raises the rate limit
  NCBI_EMAIL          a contact address NCBI can use if the job causes problems
  BIOATT_ELINK_WORKERS  requests in flight at once (default 40, or 120 with
                        an API key: enough to keep the request rate near the
                        limit while each request takes about 20 s)
"""
from __future__ import print_function

import os
import sys
import threading
import time
import xml.dom.minidom
from multiprocessing.pool import ThreadPool
from xml.parsers.expat import ExpatError

import requests

ELINK_URL = "https://eutils.ncbi.nlm.nih.gov/entrez/eutils/elink.fcgi"
BATCH_SIZE = 200
MAX_ATTEMPTS = 4
API_KEY = os.environ.get("NCBI_API_KEY", "").strip()
EMAIL = os.environ.get("NCBI_EMAIL", "").strip()
# NCBI allows at most 3 requests per second without an API key and 10 with
# one.  Stay a little under the limit.
REQUEST_INTERVAL = 0.11 if API_KEY else 0.35
# Requests in flight at once.  At about 20 s a request, 40 open requests start
# about 2 a second, under the 3 per second limit; at 60, NCBI starts answering
# some requests with HTTP 429 (they are retried, but it wastes time).
DEFAULT_WORKERS = 120 if API_KEY else 40


class RateLimiter(object):
    """Spaces out the start of requests made from several threads."""

    def __init__(self, interval):
        self.interval = interval
        self.lock = threading.Lock()
        self.next_start = 0.0

    def wait(self):
        with self.lock:
            now = time.time()
            start = max(now, self.next_start)
            self.next_start = start + self.interval
        if start > now:
            time.sleep(start - now)


RATE_LIMITER = RateLimiter(REQUEST_INTERVAL)
# A batch that still fails after MAX_ATTEMPTS (usually HTTP 429 at busy times)
# is tried again on a slow pass, one batch at a time, with longer waits, while
# the other batches go on.  Without it, one unlucky batch out of 5,000 failed
# the whole hour-long mapping.
SLOW_RETRY_LOCK = threading.Lock()


def batch(iterable, n=1):
    length = len(iterable)
    for ndx in range(0, length, n):
        yield iterable[ndx:min(ndx + n, length)]


def strip_quotes(path):
    # Older callers wrapped the paths in literal double quotes.
    if len(path) >= 2 and path[0] == path[-1] == '"':
        return path[1:-1]
    return path


def retry_delay(attempt, response=None, slow=False):
    """Seconds to wait before the next attempt: NCBI's Retry-After when it
    sends one, otherwise 2, 4, 8 s (or 30, 60, 90 s on the slow pass)."""
    if response is not None:
        try:
            return min(float(response.headers.get("Retry-After", "")), 300.0)
        except ValueError:
            pass
    return 30.0 * attempt if slow else 2.0 ** attempt


def fetch_links(id_batch, slow=False):
    """Return the elink XML for one batch of BioProject IDs, retrying on failure."""
    params = [("dbfrom", "bioproject"), ("db", "biosample"), ("tool", "bioattribution")]
    if API_KEY:
        params.append(("api_key", API_KEY))
    if EMAIL:
        params.append(("email", EMAIL))
    params.extend(("id", index) for index in id_batch)
    for attempt in range(1, MAX_ATTEMPTS + 1):
        RATE_LIMITER.wait()
        response = None
        try:
            response = requests.post(ELINK_URL, data=params, timeout=120)
            if response.status_code == 200:
                return response.text
            reason = "HTTP %d" % response.status_code
        except requests.RequestException as error:
            reason = str(error)
        print("elink %sattempt %d of %d failed: %s" %
              ("slow " if slow else "", attempt, MAX_ATTEMPTS, reason), file=sys.stderr)
        if attempt < MAX_ATTEMPTS:
            time.sleep(retry_delay(attempt, response, slow))
    return None


def parse_links(text):
    """Return the (BioProject id, BioSample id) pairs in one elink response,
    or None if the response is not valid XML."""
    try:
        dom = xml.dom.minidom.parseString(text.encode('utf-8'))
    except ExpatError:
        return None
    pairs = []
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
            pairs.append((bioproject_id, biosample_id))
    dom.unlink()
    return pairs


def map_batch(id_batch):
    """Fetch and parse one batch.  Returns (id_batch, pairs or None, reason)."""
    text = fetch_links(id_batch)
    if text is None:
        with SLOW_RETRY_LOCK:
            print("Trying BioProject batch starting at %s again, slowly" % id_batch[0],
                  file=sys.stderr)
            text = fetch_links(id_batch, slow=True)
    if text is None:
        return id_batch, None, "Giving up on BioProject batch starting at "
    pairs = parse_links(text)
    if pairs is None:
        return id_batch, None, "Unparseable elink response for batch starting at "
    return id_batch, pairs, None


def worker_count():
    value = os.environ.get("BIOATT_ELINK_WORKERS", "").strip()
    if not value:
        return DEFAULT_WORKERS
    try:
        count = int(value)
    except ValueError:
        count = 0
    if count < 1:
        print("BIOATT_ELINK_WORKERS must be a positive integer, not " + repr(value),
              file=sys.stderr)
        sys.exit(2)
    return count


def main():
    if len(sys.argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    mappath = strip_quotes(sys.argv[1])
    scriptpath = strip_quotes(sys.argv[2])
    workers = worker_count()

    with open(os.path.join(mappath, 'PRJNA_parsedID.out')) as index_file:
        xml_index = [line.strip() for line in index_file if line.strip()]
    batches = list(batch(xml_index, BATCH_SIZE))
    print("Mapping %d BioProjects in %d batches, %d at a time" %
          (len(xml_index), len(batches), workers), file=sys.stderr)

    failed_batches = 0
    started = time.time()
    pool = ThreadPool(workers)
    try:
        with open(os.path.join(mappath, 'MappedIDs.out'), 'w') as outfile, \
                open(os.path.join(scriptpath, 'BioSampleIDs.out'), 'w') as biosample_out:
            # imap returns the results in batch order, so the output is the
            # same as when the batches ran one after another.
            for done, (id_batch, pairs, reason) in enumerate(pool.imap(map_batch, batches), 1):
                if pairs is None:
                    failed_batches += 1
                    print(reason + id_batch[0], file=sys.stderr)
                else:
                    for bioproject_id, biosample_id in pairs:
                        outfile.write("BioProject" + bioproject_id + "\tBioSample" + biosample_id + "\n")
                        biosample_out.write(biosample_id + "\n")
                if done % 100 == 0 or done == len(batches):
                    print("%d of %d batches done after %d s" %
                          (done, len(batches), time.time() - started), file=sys.stderr)
    finally:
        pool.close()
        pool.join()

    if failed_batches:
        print("%d batch(es) could not be mapped" % failed_batches, file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())

# Changelog

All notable changes to this project are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html): a new major version
means a change to the database tables, the `config.properties` settings or the
way the scripts are run that needs action from an existing installation.

## [1.0.0] - 2026-12-12

First tagged release. It packages the pipeline and LabKey module as they are on
`master` after the 2026 repair work (pull requests #1 to #12), with no
behaviour changes of its own. Installation is unchanged: unpack the archive and
run `python scripts/install.py`, as described in the README.

### Requirements

- Java 8 or newer, bash, awk, wget, Python 2.7 or 3 with `requests`.
- PostgreSQL 8.4 or newer (tested on 16), including SCRAM password
  authentication. The database user needs to own the database (create schemas
  and tables); superuser rights are no longer needed.

### Pipeline scripts (#1, #9, #10)

- `DataMapping.sh` no longer aborts when there is nothing to filter, and
  `getIds.awk` can write `deletedIDs.txt` again.
- `split_xml.awk` escapes `&` and `<` correctly (it used to produce
  `RR&Damp;D`), keeps each output file open instead of leaking memory (peak
  10.4 GB down to 60 MB on real data), and its oversized-record `.long` files
  no longer break `DataUpdate.sh`.
- NCBI files are downloaded over HTTPS.
- Scripts read `config.properties` through `load_config.sh` instead of running
  it as shell code; the database password never enters the shell.
  `install.py` hides the password as it is typed and writes the config file
  readable only by its owner.
- `DataUpdate.sh` stops and shows the end of `error.out` when the parser fails.
- `mapBioSampleBioProjectIDs.py` uses HTTPS, retries failed requests, fails the
  run instead of silently dropping batches, and runs several elink requests at
  once while staying under NCBI's rate limit. A full mapping takes about 4 hours
  instead of about 30. New optional environment variables:
  `BIOATT_ELINK_WORKERS` (requests in flight, default 10), `NCBI_API_KEY` and
  `NCBI_EMAIL`. No key is stored in the repository.
- The Python scripts run on Python 2 and 3.

### Database update (#6)

- An update loads into a `bioatt_load_staging` schema and replaces the live
  tables in one transaction only once the load succeeds. A failed update
  (bad download, crash, lost connection, or no samples or projects) leaves the
  previous data in place, and LabKey can read the live tables during the load.
  `DataUpdate.sh` no longer runs `rebuilddb`.

### Parser (#2, #5, #7, #9, #11)

- Bundles pgJDBC 42.7.15 in place of the 2012 driver, which could not log in to
  current PostgreSQL servers.
- Streams the XML one record at a time with StAX, so memory no longer grows with
  the split file size (about 250 MB peak on 4.2 million real BioSamples).
- Each record runs in its own savepoint, so one bad record is skipped and
  reported instead of failing the whole load. Fatal errors exit with status 1.
- Missing optional elements no longer crash the run.
- Corrected stored values: missing attributes are NULL instead of
  `BioSample`/`BioProject`; backslashes and quotes are kept intact;
  `accession_id` holds the `SAMN…` accession; `computed_serovar` is filled for
  names like `… serovar Typhimurium str. LT2`; every cross-reference `<Id>` is
  kept; contacts no longer inherit the previous contact's email; and an owner
  with no contact keeps its institution (this affected about 80% of samples).
- The project/sample mapping is streamed from the client, and pairs naming an
  unknown project or sample are skipped.
- Security: XML values can no longer be executed as SQL during the load.

### LabKey module (#3, #4, #11, #12)

- `StrainMetadata.sql` uses the tables and columns the parser creates and
  returns one row per sample.
- The geodata map keeps geocoding past missing locations and shows values as
  text.
- The search pages handle apostrophes, count each sample once, trim SRA lists,
  and the serovar box searches `computed_serovar`.
- Error messages are shown on the page instead of throwing.
- The bundled Google Maps API key is removed. Each installation adds its own;
  the README explains how to get and restrict one.
- Removed unused copies of pages and scripts (`labkey/`, `datatools/web/js/`
  `mapReport.js`, `geocode.js`, `heatmapReport.js`). The module installs as
  `externalModules/datatools`.

### Release files

- `bioattribution-1.0.0.tar.gz` and `.zip`: scripts, Java sources and bundled
  jars, the LabKey module, documentation, and
  `JAVA/bioattribution-parser-1.0.0.jar` (the parser compiled for Java 8).
- `SHA256SUMS`: checksums of both archives.

[1.0.0]: https://github.com/cgaray/bioattribution/releases/tag/v1.0.0

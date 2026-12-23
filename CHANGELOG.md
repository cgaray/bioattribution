# Changelog

All notable changes to this project are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html): a new major version
means a change to the database tables, the `config.properties` settings or the
way the scripts are run that needs action from an existing installation.

## [Unreleased]

### Added
- `main.nf`: a [Nextflow](https://www.nextflow.io) pipeline that runs the same
  scripts as `DataUpload.sh`, one stage per task. `-resume` picks up after a
  failure without downloading or mapping again, and reruns a stage when a
  script it uses changes. Profiles for Docker, Apptainer and Slurm, a
  `Dockerfile` with the tools every stage needs, and a `test` profile that
  loads the test fixtures. `DataUpload.sh` still works as before. See
  "Running with Nextflow" in the README.

### Changed
- Release builds check the version tag against the tested commit. The 2016
  source release remains notes-only.
- The database loader changed in [#15](https://github.com/cgaray/bioattribution/pull/15).
  Its reported timing and output comparison come from the author’s benchmark.
- `DataMapping.sh` keeps 40 elink requests open at once (120 with
  `NCBI_API_KEY`) instead of 10, still within NCBI's limit on how often
  requests start. The full BioProject to BioSample mapping takes about
  an hour instead of about 4 hours.
- `DataMapping.sh` needs only `bioproject.xml`. It no longer reads the whole
  BioSample file to drop pairs naming samples that are not in it, because the
  loader already skips those pairs; `getIds.awk`, `BEGIN` and `END` are gone.
- The parser stores 5,000 records at a time with one `COPY` per table and
  builds the foreign key indexes after the load, parsing the split files on
  several threads (`BIOATT_PARSER_THREADS`). A rejected batch is redone one
  record at a time, so a bad record is still skipped on its own. The database
  comes out the same, ids included, about 7 times faster.
- `DataDownload.sh` keeps `biosample_set.xml.gz` compressed (about 5 GB
  instead of over 60 GB on disk) and checks it with `gzip -t`; downloads go
  to a `.part` file first. `DataSplit.sh` splits it straight from the
  compressed stream, with mawk when it is installed (about 2.5 times as fast
  as gawk, same files) and pigz when it is installed, and splits the
  BioProject file at the same time.
- `DataUpload.sh` maps BioProjects to BioSamples while the BioSample file is
  downloaded and split. `DataDownload.sh` and `DataSplit.sh` take an optional
  `bioproject` or `biosample` argument to do one file.
- `DataSplit.sh` writes the split files gzip-compressed
  (`FtpBioSample<N>.xml.gz`, `FtpBioProject<N>.xml.gz`) and the parser reads
  them directly. The full BioSample set (62.3 million samples in December
  2026) takes about 7 GB this way instead of 172 GB, which no longer fit on
  most disks. `BIOATT_SPLIT_GZIP=0` writes plain `.xml` files as before.
- The README lists the disk space a full load needs, measured on the
  December 2026 NCBI data: about 10 GB of downloads, 8 GB of split files and
  an estimated 75 GB of database.

### Fixed
- One elink batch failing four times in a row (HTTP 429 at busy times) failed
  the whole hour-long mapping, and with it the update. Such a batch is now
  tried again on its own with longer waits (honouring `Retry-After`) while
  the rest go on, and the mapping fails only if that also fails.

## [2.0.0] - 2026-12-12

The pipeline and LabKey module as they are on `master` after the 2026 repair
work (pull requests #1 to #12 on this repository), packaged with no behaviour
changes of its own. To install, unpack the archive and run
`python scripts/install.py`, as described in the README.

This is a new major version because an existing 1.0.0 installation has to act
when it upgrades:

- Java 8 or newer is required (the bundled JDBC driver needs it).
- The database user needs to be able to create schemas, and the database needs
  room for a second copy of the data while an update runs.
- Several stored values change (see "Parser" below), so reload the data rather
  than mixing old and new rows.
- Install the LabKey module as `externalModules/datatools`, and add your own
  Google Maps API key; none is bundled any more.
- Re-run `install.py`: the scripts read `config.properties` differently.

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

- `bioattribution-2.0.0.tar.gz` and `.zip`: scripts, Java sources and bundled
  jars, the LabKey module, documentation, and
  `JAVA/bioattribution-parser-2.0.0.jar` (the parser compiled for Java 8).
- `SHA256SUMS`: checksums of both archives.

## [1.0.0] - 2016-08-16

The original MITRE release as last updated in August 2016 (commit `6bc956a`,
"Fix issue where diff results in premature exit of bash script"). Tagged in
2026 as the baseline the later fixes are measured against; no files were
changed. It was written for Java 7, Python 2.7 and PostgreSQL 9.1.

Known problems, all fixed in 2.0.0:

- The bundled 2012 JDBC driver cannot log in to current PostgreSQL servers.
- `DataUpdate.sh` drops every table before loading, so a failed update leaves
  the database empty.
- The parser loads each whole split file into memory and can run out of it;
  one bad record fails the entire load; some values are stored incorrectly;
  and XML values starting with `$&$` are executed as SQL.
- `split_xml.awk` corrupts `&` and `<` escaping, and the BioProject mapping
  takes over a day.
- `geodata.html` and the README contain a Google Maps API key, and the
  LabKey query and map pages reference tables and variables that don't exist.

This version has no packaged release files; use the source archive GitHub
provides for the `v1.0.0` tag.

[2.0.0]: https://github.com/cgaray/bioattribution/releases/tag/v2.0.0
[1.0.0]: https://github.com/cgaray/bioattribution/releases/tag/v1.0.0

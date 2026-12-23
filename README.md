# Bioattribution

This project brings public NCBI metadata into PostgreSQL for disease outbreak investigations. A Java parser reads BioSample and BioProject records. A [LabKey](https://www.labkey.org) module lets investigators explore SRA data.

[Releases](https://github.com/cgaray/bioattribution/releases) · [Change history](CHANGELOG.md) · [Installation](#installation)

System requirements
===================

The application requires Linux, Java 8 or newer, Python with `requests`, PostgreSQL, Bash, awk and wget. The browser interface uses JavaScript.

Release builds use Eclipse Temurin JDK 25 and target Java 8. See [Tests](#tests) for the CI configuration.

Processing time
--------------------
We have observed data download, data processing, and database import times of between 7 hours and 8 hours on a dual-processor (Intel Xeon E7-2830 2.13 GhZ) machine with 16 gigabytes of memory. 

The Java parser reads each XML file one record at a time, so its memory use does not grow with the size of the split files. The number of records per file can be changed in the `scripts/DataSplit.sh` script.

Project files
=============

- `JAVA/` contains the Java sources. The [classpath](scripts/load_config.sh) names the two required libraries, PostgreSQL JDBC and XOM.
- `scripts/` contains installation and maintenance scripts.
- `datatools/` contains the LabKey module.

Releases
========
See [GitHub releases](https://github.com/cgaray/bioattribution/releases) for downloads.

- **1.0.0** preserves the 2016 source. The release workflow adds notes only.
- **2.0.0** packages the same files as ZIP and tar.gz, including a prebuilt Java 8 parser. See [the packaging script](https://github.com/cgaray/bioattribution/blob/v2.0.0/release/build_release.sh) for contents and standalone use.

Check both downloads with `sha256sum -c SHA256SUMS`. Unpack either archive and follow Installation below. The installer recompiles the parser.

### For maintainers

Add the version to [CHANGELOG.md](CHANGELOG.md) and push the matching tag (for example, `v2.1.0`). A tag push runs automated checks on that commit before publication.

**Manual rebuilds can replace existing files.** This workflow refuses to package a tag unless it points to the commit that passed checks. Older tags retain their original workflow. For historical notes only, select master and enter `v1.0.0`.

Installation
============
I. Setup 
A. Hardware Requirements
This software was tested on a Xeon X5550 @2.67 GHz.  Disk space needed for a full load (NCBI data of December 2026: 62.3 million BioSamples, 1.15 million BioProjects): about 10 GB for the downloads (biosample_set.xml.gz 5.1 GB, bioproject.xml 4.2 GB), 8 GB for the split files, which DataSplit.sh writes gzip-compressed (the BioSample set alone is 172 GB as plain XML), 1.2 GB for the elink mapping, and an estimated 95 GB for the PostgreSQL database, plus room for PostgreSQL's write-ahead log (up to `max_wal_size`). A load of 20.8 million BioSamples taken from across the whole set made a 32 GB database: about 1.4 KB per BioSample, 140 bytes per BioProject-BioSample pair and 1 GB for the BioProjects. An update builds the new tables next to the old ones before swapping them in, so allow twice the database size when the database already holds data.

B. Pre-requisite Postgresql
Postgresql database needs to be installed and database needs to be created prior to running the install.py script. The username, password, server, and databasename will be needed to run the installation script. The user needs permission to create schemas and tables in the database (for example, it owns the database), and room for a second copy of the data while an update runs; superuser rights are not required, because the BioProject/BioSample mapping is now streamed from the client rather than read from a file on the database server.

C. install.py
Run python install.py: It creates a config.properties file, builds the JAVA code, and moves the resulting class files into a biosampleparser sub-directory. Please answer the questions with results that correspond to your environment.  Note that directories entered should contain absolute paths.  The script will attempt to make directories if they are missing, but the parent directory must exist.  This is a sample run

	Please select where the biosample will be downloaded:/path/to/biosampledownload
	You entered /path/to/biosampledownload.  /path/to/biosampledownload does not exist and will be created if you confirm.
	Is this correct? (Y or N)y
	Please select where the bioproject will be downloaded:/path/to/bioprojectdownload
	You entered /path/to/bioprojectdownload.  /path/to/bioprojectdownload does not exist and will be created if you confirm.
	Is this correct? (Y or N)y
	Please select directory where the mapping between Samples and Projects will go:/path/to/mapping
	You entered /path/to/mapping.  /path/to/mapping does not exist and will be created if you confirm.=
	Is this correct? (Y or N)y
	Please select where the scripts are:/path/to/scripts
	You entered /path/to/scripts.
	Is this correct? (Y or N)y
	Please select where the JAVA directory is
	Should not include biosampleparser/ directory:/path/to/JAVA
	You entered /path/to/JAVA.
	Is this correct? (Y or N)y
	Please enter the server where postgres is:localhost
	You entered localhost.
	Is this correct? (Y or N)y
	Please enter the name of the database:db_name
	You entered db_name.
	Is this correct? (Y or N)y
	Please enter username of the database:username
	You entered username.
	Is this correct? (Y or N)y
	Please enter the username's password:          (input is not shown)
	You entered ********.
	Is this correct? (Y or N)y
	Cleaning scripts syntax
	dos2unix: converting file BuildJava.sh to Unix format ...
	dos2unix: converting file DataDownload.sh to Unix format ...
	dos2unix: converting file DataMapping.sh to Unix format ...
	dos2unix: converting file DataSplit.sh to Unix format ...
	dos2unix: converting file DataUpdate.sh to Unix format ...
	dos2unix: converting file DataUpload.sh to Unix format ...
	dos2unix: converting file testupdate.sh to Unix format ...
	Making scripts executable
	Building Java files

II. After these paths have been configured, and the java code has been compiled, DataUpload.sh is the script which executes all the necessary helper programs to populate the database with the latest information from BioSample and BioProject.  It calls DataDownload.sh (to download files), DataSplit.sh (to split the files to a manageable size for Java) DataMapping.sh (to map BioSample IDs to BioProject IDs) and DataUpdate.sh (to populate the posrgresql database).  I.e. running ./DataUpload from the scripts/ directory should populate the database with all the information. The BioSample download stays compressed and is split straight from the .gz, and the BioProject split and the mapping run while the BioSample file is downloaded and split. Each script lists the files it reads and writes at its top, and DataDownload.sh and DataSplit.sh take `bioproject` or `biosample` to handle one file, so the steps can also be run one by one. Installing mawk (and pigz) makes the split faster; it falls back to awk and gzip. The split files are written gzip-compressed (`FtpBioSample<N>.xml.gz`) and the parser reads them as they are; set `BIOATT_SPLIT_GZIP=0` to write plain `.xml` files. If an elink request still fails after its retries (NCBI answers HTTP 429 at busy times), the mapping tries that batch again on its own with longer waits before it gives up. 
Updates are safe to fail: DataUpdate.sh loads the new data into a temporary `bioatt_load_staging` schema and only replaces the existing tables once the whole load has succeeded, all in one transaction. If anything fails (a bad download, a crash, a lost connection, or a load that produced no samples), the database keeps the previous data and stays readable throughout the load. Do not run `BioSampleParser rebuilddb` as part of an update: it drops the existing tables straight away. The parser reads the split files on several threads (`BIOATT_PARSER_THREADS`, default one fewer than the number of CPUs, at most 8) and stores 5,000 records at a time with one `COPY` per table, building the foreign key indexes once at the end; if PostgreSQL rejects anything in a batch, that batch is redone one record at a time with `INSERT`s, so a bad record is still skipped on its own. The database ends up exactly as with the old record-by-record load, ids included, about 7 times faster.
Note: The Java parser streams each XML file one BioSample or BioProject record at a time, so the size of the files made by DataSplit.sh (the maxRecords setting) no longer affects memory use. Earlier versions loaded each whole file into memory and could fail with an OutOfMemoryError on large files.
Note: DataMapping.sh asks NCBI E-utilities (elink) which BioSamples belong to each of the roughly one million BioProjects. It needs only bioproject.xml. NCBI spends about 0.1 s on each project, so a request for 200 projects takes about 20 s; NCBI limits how often requests start, not how many are open, so mapBioSampleBioProjectIDs.py keeps many requests open while starting no more than 3 a second (10 with an API key). With the defaults the mapping takes about an hour without a key (measured: 300 batches of 200 real BioProjects in 210 s), and an estimated 15 to 20 minutes with one; with 10 requests in flight it took about 4 hours, and one at a time over a day. The bulk files on the NCBI FTP site (the BioSample XML's own links, SRA_Accessions.tab, the assembly summaries) together miss about 40% of the pairs elink reports, so they cannot replace it. These optional environment variables change how it runs:
- `NCBI_API_KEY`: your NCBI API key (from your NCBI account settings). It raises the limit to 10 requests per second. Keep it in the environment, not in a committed file.
- `NCBI_EMAIL`: a contact address NCBI can use if the job causes a problem.
- `BIOATT_ELINK_WORKERS`: how many requests are in flight at once (default 40, or 120 with `NCBI_API_KEY`). Above about 60 without a key NCBI starts answering some requests with HTTP 429; they are retried, but no faster. NCBI asks that large jobs run on weekends or between 9 pm and 5 am US Eastern time on weekdays.

Running with Nextflow
---------------------
`main.nf` runs the same update with [Nextflow](https://www.nextflow.io) (24.10 or newer, which needs Java 17 or newer) instead of `DataUpload.sh`. It runs the same scripts, one stage per task:

    DOWNLOAD_BIOPROJECT -> SPLIT_BIOPROJECT
                        -> MAP_BIOPROJECT_BIOSAMPLE (elink)
    DOWNLOAD_BIOSAMPLE  -> SPLIT_BIOSAMPLE
    BUILD_PARSER
    all of the above    -> LOAD_DATABASE

What it adds over `DataUpload.sh`:

- **Resume after a failure.** Run the same command again with `-resume` and only the stages that failed or whose inputs changed run again. If the load fails (a lost connection, a wrong password), a resumed run loads again from the split files and mapping it already has, without downloading 10 GB or spending an hour on elink. A stage also runs again when a script it uses changes.
- **Containers and clusters.** `-profile docker` or `-profile apptainer` runs every stage in an image with the tools it needs, and `-profile slurm` submits each stage as a cluster job. Nextflow's other executors (AWS Batch, Google Batch, Kubernetes and more) work the same way through your own config file.
- **A record of each run.** Nextflow keeps each stage's output, log and timing; add `-with-report` or `-with-trace` for a summary.

`install.py` is not needed. Nextflow gives each task its own copy of the scripts and writes their settings for it. Run it from any directory (it keeps its working files in `work/` there):

    export PGPASSWORD=...           # the database password, never a parameter
    export NCBI_API_KEY=...         # optional, as for DataMapping.sh
    nextflow run /path/to/bioattribution --db_host dbserver --db_name bioatt --db_user bioatt

Parameters (all optional except `--db_name` and `--db_user`):

- `--db_host` (default `localhost`), `--db_port` (default `5432`), `--db_name`, `--db_user`: the database to load, which needs the same rights as for `DataUpdate.sh`. The password comes from `PGPASSWORD` and is deleted from the task directory when the load ends.
- `--snapshot`: a label for the NCBI downloads, by default today's date (UTC). With `-resume`, the files are downloaded again only when it changes, so a resumed run on the same day uses the files it has, and a run on a later day fetches new ones. Pass a fixed label to keep using one download.
- `--bioproject_xml`, `--biosample_xml`: use files already on disk instead of downloading them. `--biosample_xml` can be `biosample_set.xml.gz` or uncompressed.
- `--mapping`: use an existing BioProject to BioSample mapping (`FilteredMappedIDs.out` from an earlier run) instead of asking elink.
- `--outdir` (default `results`): where the mapping (`FilteredMappedIDs.out`) and the parser's log (`load.log`) are copied.

The environment variables `NCBI_API_KEY`, `NCBI_EMAIL`, `BIOATT_ELINK_WORKERS` and `BIOATT_PARSER_THREADS` work as described above; the load uses as many parser threads as the task has CPUs (8 by default) unless `BIOATT_PARSER_THREADS` is set.

Profiles (combine them with commas, for example `-profile slurm,apptainer`):

- `test`: loads the small files in `tests/fixtures/initial` instead of NCBI data. Only `--db_name` and `--db_user` are needed. It replaces every table in that database.
- `docker`: runs each stage in the `bioattribution` image. Build it once with `docker build -t bioattribution .` from this directory. The image holds only tools, so it does not need rebuilding when the scripts change. If the database runs on the same machine, add `docker.runOptions = '--network host'` in a config file passed with `-c`, so the tasks can reach it at `localhost`.
- `apptainer`: runs each stage in `bioattribution.sif` in this directory, built from the Docker image with `apptainer build bioattribution.sif docker-daemon://bioattribution:latest`.
- `slurm`: submits the split, build and load stages to Slurm. The downloads and the mapping run on the machine running Nextflow, because cluster nodes often have no internet access. Set your account or partition with `process.clusterOptions` in a config file passed with `-c`.

The split files are not parallelised across tasks: the load has to be one transaction so that a failed update leaves the database as it was, and the parser already reads the split files on several threads. The download and mapping of BioProjects run alongside the BioSample download and split, as in `DataUpload.sh`.

Tests
-----
`tests/run_tests.sh` builds the parser and runs the real pipeline scripts against small synthetic BioSample and BioProject files in `tests/fixtures/`, then checks what ended up in PostgreSQL. NCBI is never contacted: `tests/stubs/` stands in for `wget` and for the E-utilities call in `DataMapping.sh`. It checks that records with quotes, backslashes, `&`, `<` and empty elements load correctly, that a record whose SQL fails is skipped on its own, that mappings to unknown projects or samples are skipped, and that a failed update (bad XML, no projects, no files, a missing mapping file, a view on a live table) leaves the existing data untouched.

The tests drop every table in the database they use, so they only run against a database you name:

    createdb bioatt_test
    BIOATT_TEST_DATABASE=bioatt_test PGHOST=localhost PGUSER=you PGPASSWORD=... tests/run_tests.sh

`tests/run_nextflow_tests.sh` loads the same test files with `DataUpload.sh` and with `main.nf` and checks that the database comes out the same. It also checks that `-resume` reruns only what changed, that a failed load leaves the database as it was and can be resumed, and that no password is left behind. It takes the same settings as `tests/run_tests.sh`, plus `NEXTFLOW` for the path to Nextflow if it is not on the `PATH`.

CI checks pull requests and pushes to master. It tests the standalone application on Temurin 25 and PostgreSQL 18, with a second Java 8 compatibility check, and runs `tests/run_nextflow_tests.sh` and the `docker` profile on Nextflow 24.10 and 26.10. These tests do not start LabKey Server. See [LabKey’s supported versions](https://www.labkey.org/wiki/home/Documentation/page.view?name=supported) for server requirements.

Connecting LabKey to Postgres
-----------------------------
The LabKey project provides [instructions](https://www.labkey.org/wiki/home/Documentation/page.view?name=externalPostgresql&_docid=wiki%3A97d16462-c1dc-102e-bae9-987439a6cbac) that will allow you to connect LabKey to the PostgreSQL database that is generated with the provided Java program.  	

LabKey Module
-------------
We provide a LabKey module that is designed to work with the database generated with the provided java program. For more on modules please refer to the LabKey [documentation](https://www.labkey.org/wiki/home/Documentation/page.view?name=moduleqvr).

Within the labkey module, located at `datatools`, there are two webpart html files in `views`. These files, called `geodata.html` and `metadata.html`. Within these files, there are two code snippets that will need to be modified to work with the name of the schema of your database: 

		_qwp1 = new LABKEY.QueryWebPart({renderTo       : "grid",
                						 title          : "SRA Search",
	                                     schemaName     : <DATABASE_NAME>,
        	                             dataRegionName : "metaDataRegion",
                	                     sql            : _query.toString()
              							});
and

		LABKEY.Query.GetData.getRawData({source  : {type      : 'sql',
		                                            schemaName: <DATABASE_NAME>,
		                                            sql       : _query.toString()
		                                           },
		                                 success : onSuccess,
		                                 failure : onError
		                                });

Replace `<DATABASE_NAME>` with the name of your scheme, which defaults to `bioatt`.

In order to install the LabKey module, move the `datatools` directory to the `externalModules` folder of your labkey installation. For example, if LabKey is installed at `/usr/local/labkey`, `datatools` would be located at `/usr/local/labkey/externalModules/datatools`.

Google Maps API Key
===================

The map on the `geodata` page uses the Google Maps JavaScript API, which needs an API key.
No key is included in this repository: each installation must use its own. Until a key is
added, the map area shows a message explaining that a key is missing.

1. Get a key by following Google's instructions at
   https://developers.google.com/maps/documentation/javascript/get-api-key
   (this needs a Google Cloud project with billing enabled and the
   Maps JavaScript API turned on).
2. Restrict the key in the Google Cloud console, under APIs & Services > Credentials:
   - Application restrictions: choose **Websites** and add your LabKey server's address,
     for example `https://labkey.example.org/*`.
   - API restrictions: choose **Restrict key** and select only **Maps JavaScript API**.

   A browser key is visible to anyone who opens the page, so without these restrictions
   others could use it and the usage would be billed to you.
3. Edit `datatools/views/geodata.html` and replace `YOUR_GOOGLE_MAPS_API_KEY` with your key
   on this line:

   ```
   <script type="text/javascript" src="https://maps.googleapis.com/maps/api/js?key=YOUR_GOOGLE_MAPS_API_KEY"></script>
   ```

   If the module is already installed, make the same change in the copy under LabKey's
   `externalModules/datatools/views/` folder, then restart LabKey.
4. Don't commit your key. If you keep a fork of this repository, keep the edited
   `geodata.html` out of version control, for example with
   `git update-index --skip-worktree datatools/views/geodata.html`.

©2015 The MITRE Corporation. ALL RIGHTS RESERVED. Approved for Public Release; Distribution Unlimited. Case Number 15-0792.

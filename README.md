System architecture
====================
![LabKey system architecture](labkey_system_diagram.png)

This platform is built on the [LabKey data platform](https://www.labkey.org), an open-source data management platform designed for biological data, and uses a [PostgreSQL](http://www.postgresql.org/) database designed for capture of metadata useful for disease outbreak investigations. The platform also employs [D3.js](http://d3js.org/), [R](http://www.r-project.org/), and open-source MITRE geospatial tools. 

Here, we provide a Java program that parses xml files from NCBI describing data from the [BioSample](http://www.ncbi.nlm.nih.gov/biosample) and [BioProject](http://www.ncbi.nlm.nih.gov/bioproject/) databases. We also provide a LabKey module that, when placed into LabKey's `External Modules` folder will allow projects to be created that enable a user to interact with SRA data from within LabKey.

System requirements
===================

Hardware requirements
--------------------
* Linux server

Software requirements
---------------------
- Java 8 or newer (originally tested with 1.7.0_02; the bundled PostgreSQL JDBC driver needs Java 8+)
- Python (version 2.7.3; the scripts also run on Python 3) with the `requests` package
- Shell (bash)
- Awk (version 3.1.8)
- JavaScript
- wget (version 1.13.4)
- PostgreSQL (originally tested with 9.1; the bundled JDBC driver supports PostgreSQL 8.4 and newer, including SCRAM authentication)

Note: The system was tested under the software with version provided in parentheses. Other versions may or may not work.

Processing time
--------------------
We have observed data download, data processing, and database import times of between 7 hours and 8 hours on a dual-processor (Intel Xeon E7-2830 2.13 GhZ) machine with 16 gigabytes of memory. 

The Java parser reads each XML file one record at a time, so its memory use does not grow with the size of the split files. The number of records per file can be changed in the `scripts/DataSplit.sh` script.

Project organization
====================

`JAVA`
------		

There are 26 java files and 3 jar files

This code is used to create and update a Posrgres Database with the XML metadata downloaded from NCBI BioSample and NCBI BioProject.

The names of 26 java files required for the project

- BioSampleParser.java
- BooleanColumn.java
- CharColumn.java
- Check_Host.java
- Collection_Owner_Table.java
- Collection_Table.java
- Cross_Reference_Table.java
- GenericTableColumn.java
- Human_Host_Table.java
- IntegerColumn.java
- Non_Human_Host_Table.java
- NumericColumn.java
- Owner_Table.java
- Project_Publication_Table.java
- Project_Sample_Table.java
- Project_Table.java
- Sample_Table.java
- Study_Method_Table.java
- Submitter_Table.java
- TableColumn.java
- TableColumnTypeException.java
- TableRow.java
- TableSQL.java
- TextColumn.java
- TimestampColumn.java
- VarcharColumn.java

The names of 3 jar files required for the project

- commons-lang3-3.1.jar
- xom-1.2.8.jar
- postgresql-42.7.15.jar

`scripts`
----------
There are a total of 11 files in this directory

- BuildJava.sh
- DataDownload.sh
- DataMapping.sh
- DataSplit.sh
- DataUpdate.sh
- DataUpload.sh
- geomap.tsv
- getBioSampleID.py
- install.py
- mapBioSampleBioProjectIDs.py
- split_xml.awk

Releases
========
Tagged releases are on the [GitHub releases page](https://github.com/cgaray/bioattribution/releases), and `CHANGELOG.md` lists what each one changed. Each release has a `.tar.gz` and a `.zip` with the same files: `scripts/`, `JAVA/` (sources and the bundled jars), the LabKey module in `datatools/`, this README, the changelog, the license and the original documentation, plus a `VERSION` file. Tests and CI files are left out, and no API keys are included. Check a download against `SHA256SUMS` with `sha256sum -c SHA256SUMS`.

Unpack the archive and follow the Installation steps below; `install.py` compiles the parser as it does from a git checkout. The archive also has the parser prebuilt for Java 8 as `JAVA/bioattribution-parser-<version>.jar`, which runs on its own with `java -jar JAVA/bioattribution-parser-<version>.jar` as long as it stays in `JAVA/` next to the PostgreSQL and XOM jars.

To make a release, add a `## [x.y.z]` section to `CHANGELOG.md` on `master`, then push a matching tag:

    git tag -a v1.2.3 -m "bioattribution 1.2.3"
    git push origin v1.2.3

`.github/workflows/release.yml` runs the full CI on the tagged commit, builds the archives with `release/build_release.sh` and publishes the release with that changelog section as its notes. `release/build_release.sh 1.2.3` builds the same files locally into `dist/`. Version 1.0.0 is the original 2016 code, which predates the workflow: its release is made by running the Release workflow by hand with the tag `v1.0.0`, and has notes only.

Installation
============
I. Setup 
A. Hardware Requirements
This software was tested on a Xeon X5550 @2.67 GHz.  It requires at least 24 GB of Disk Space for the NCBI data and 10 GB for the postgresql database.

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

II. After these paths have been configured, and the java code has been compiled, DataUpload.sh is the script which executes all the necessary helper programs to populate the database with the latest information from BioSample and BioProject.  It calls DataDownload.sh (to download files), DataSplit.sh (to split the files to a manageable size for Java) DataMapping.sh (to map BioSample IDs to BioProject IDs) and DataUpdate.sh (to populate the posrgresql database).  I.e. running ./DataUpload from the scripts/ directory should populate the database with all the information. The BioSample download stays compressed and is split straight from the .gz, and the BioProject split and the mapping run while the BioSample file is downloaded and split. Each script lists the files it reads and writes at its top, and DataDownload.sh and DataSplit.sh take `bioproject` or `biosample` to handle one file, so the steps can also be run one by one. Installing mawk (and pigz) makes the split faster; it falls back to awk and gzip. 
Updates are safe to fail: DataUpdate.sh loads the new data into a temporary `bioatt_load_staging` schema and only replaces the existing tables once the whole load has succeeded, all in one transaction. If anything fails (a bad download, a crash, a lost connection, or a load that produced no samples), the database keeps the previous data and stays readable throughout the load. Do not run `BioSampleParser rebuilddb` as part of an update: it drops the existing tables straight away. The parser reads the split files on several threads (`BIOATT_PARSER_THREADS`, default one fewer than the number of CPUs, at most 8) and stores 5,000 records at a time with one `COPY` per table, building the foreign key indexes once at the end; if PostgreSQL rejects anything in a batch, that batch is redone one record at a time with `INSERT`s, so a bad record is still skipped on its own. The database ends up exactly as with the old record-by-record load, ids included, about 7 times faster.
Note: The Java parser streams each XML file one BioSample or BioProject record at a time, so the size of the files made by DataSplit.sh (the maxRecords setting) no longer affects memory use. Earlier versions loaded each whole file into memory and could fail with an OutOfMemoryError on large files.
Note: DataMapping.sh asks NCBI E-utilities (elink) which BioSamples belong to each of the roughly one million BioProjects. It needs only bioproject.xml. NCBI spends about 0.1 s on each project, so a request for 200 projects takes about 20 s; NCBI limits how often requests start, not how many are open, so mapBioSampleBioProjectIDs.py keeps many requests open while starting no more than 3 a second (10 with an API key). With the defaults the mapping takes about an hour without a key (measured: 300 batches of 200 real BioProjects in 210 s), and an estimated 15 to 20 minutes with one; with 10 requests in flight it took about 4 hours, and one at a time over a day. The bulk files on the NCBI FTP site (the BioSample XML's own links, SRA_Accessions.tab, the assembly summaries) together miss about 40% of the pairs elink reports, so they cannot replace it. These optional environment variables change how it runs:
- `NCBI_API_KEY`: your NCBI API key (from your NCBI account settings). It raises the limit to 10 requests per second. Keep it in the environment, not in a committed file.
- `NCBI_EMAIL`: a contact address NCBI can use if the job causes a problem.
- `BIOATT_ELINK_WORKERS`: how many requests are in flight at once (default 40, or 120 with `NCBI_API_KEY`). Above about 60 without a key NCBI starts answering some requests with HTTP 429; they are retried, but no faster. NCBI asks that large jobs run on weekends or between 9 pm and 5 am US Eastern time on weekdays.

Tests
-----
`tests/run_tests.sh` builds the parser and runs the real pipeline scripts against small synthetic BioSample and BioProject files in `tests/fixtures/`, then checks what ended up in PostgreSQL. NCBI is never contacted: `tests/stubs/` stands in for `wget` and for the E-utilities call in `DataMapping.sh`. It checks that records with quotes, backslashes, `&`, `<` and empty elements load correctly, that a record whose SQL fails is skipped on its own, that mappings to unknown projects or samples are skipped, and that a failed update (bad XML, no projects, no files, a missing mapping file, a view on a live table) leaves the existing data untouched.

The tests drop every table in the database they use, so they only run against a database you name:

    createdb bioatt_test
    BIOATT_TEST_DATABASE=bioatt_test PGHOST=localhost PGUSER=you PGPASSWORD=... tests/run_tests.sh

GitHub Actions (`.github/workflows/ci.yml`) runs these tests on Java 8 and 21 against PostgreSQL 16, and lints the shell, awk and Python scripts, on every pull request and every push to master.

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

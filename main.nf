#!/usr/bin/env nextflow
/*
 * Bioattribution update pipeline, as a Nextflow workflow.
 *
 * Runs the same scripts as scripts/DataUpload.sh, one stage per task:
 *
 *   DOWNLOAD_BIOPROJECT -> SPLIT_BIOPROJECT ----------------\
 *                       -> MAP_BIOPROJECT_BIOSAMPLE (elink) -+-> LOAD_DATABASE
 *   DOWNLOAD_BIOSAMPLE  -> SPLIT_BIOSAMPLE -----------------/
 *   BUILD_PARSER --------------------------------------------/
 *
 * Each task gets its own copy of scripts/ with a config.properties that points
 * at the task's directory, so the scripts run unchanged.  "-resume" reruns only
 * the stages whose inputs changed; the load swaps the new tables in within one
 * transaction (see DataUpdate.sh), so a failed or repeated load leaves the
 * database readable.  See "Running with Nextflow" in README.md.
 */

// Where to put the mapping file and the load log.
params.outdir = 'results'
// Use files already on disk instead of downloading them from NCBI.
params.bioproject_xml = null   // bioproject.xml
params.biosample_xml = null    // biosample_set.xml.gz or biosample_set.xml
// Use an existing BioProject-to-BioSample mapping instead of asking elink
// (a FilteredMappedIDs.out from an earlier run).
params.mapping = null
// Downloads are cached under this label: with -resume, the NCBI files are
// fetched again only when it changes.  Defaults to today's date (UTC).
params.snapshot = new Date().format('yyyy-MM-dd', TimeZone.getTimeZone('UTC'))
// The database to load.  The password is never a parameter: set PGPASSWORD
// in the environment that runs Nextflow.
params.db_host = 'localhost'
params.db_port = 5432
params.db_name = null
params.db_user = null

// Shell lines that give a task its own copy of scripts/ and a
// config.properties for it.  The parser path is set by the tasks that use it.
def workspace(String javapath = '$PWD/java') {
    """
    rm -rf bioatt_scripts biosample bioproject idmap
    cp -RL scripts_src bioatt_scripts
    rm -f bioatt_scripts/config.properties bioatt_scripts/*.out
    chmod u+x bioatt_scripts/*.sh
    mkdir -p biosample bioproject idmap
    cat > bioatt_scripts/config.properties <<CONFIG
    biosamplefilepath=\$PWD/biosample
    bioprojectfilepath=\$PWD/bioproject
    idMapDir=\$PWD/idmap
    scriptpath=\$PWD/bioatt_scripts
    javapath=${javapath}
    CONFIG
    """.stripIndent()
}

// The named files from scripts/.
def scriptFiles(List names) {
    names.collect { name -> file("${projectDir}/scripts/${name}", checkIfExists: true) }
}

process DOWNLOAD_BIOPROJECT {
    tag "${snapshot}"

    input:
    path scripts_src, stageAs: 'scripts_src/*'
    val snapshot

    output:
    path 'bioproject/bioproject.xml'

    script:
    """
    ${workspace()}
    bioatt_scripts/DataDownload.sh bioproject
    """
}

process DOWNLOAD_BIOSAMPLE {
    tag "${snapshot}"

    input:
    path scripts_src, stageAs: 'scripts_src/*'
    val snapshot

    output:
    path 'biosample/biosample_set.xml.gz'

    script:
    """
    ${workspace()}
    bioatt_scripts/DataDownload.sh biosample
    """
}

process SPLIT_BIOPROJECT {
    input:
    path scripts_src, stageAs: 'scripts_src/*'
    path xml, stageAs: 'input/*'

    output:
    path 'bioproject/FtpBioProject[0-9]*.xml*'

    script:
    """
    ${workspace()}
    ln -s "\$PWD/${xml}" bioproject/bioproject.xml
    bioatt_scripts/DataSplit.sh bioproject
    """
}

process SPLIT_BIOSAMPLE {
    input:
    path scripts_src, stageAs: 'scripts_src/*'
    path xml, stageAs: 'input/*'

    output:
    path 'biosample/FtpBioSample[0-9]*.xml*'

    script:
    def name = xml.name.endsWith('.gz') ? 'biosample_set.xml.gz' : 'biosample_set.xml'
    """
    ${workspace()}
    ln -s "\$PWD/${xml}" biosample/${name}
    bioatt_scripts/DataSplit.sh biosample
    """
}

process MAP_BIOPROJECT_BIOSAMPLE {
    publishDir "${params.outdir}", mode: 'copy'

    input:
    path scripts_src, stageAs: 'scripts_src/*'
    path xml, stageAs: 'input/*'

    output:
    path 'FilteredMappedIDs.out'

    script:
    """
    ${workspace()}
    ln -s "\$PWD/${xml}" bioproject/bioproject.xml
    bioatt_scripts/DataMapping.sh
    mv idmap/FilteredMappedIDs.out FilteredMappedIDs.out
    """
}

process BUILD_PARSER {
    input:
    path java_src, stageAs: 'java_src/*'
    path scripts_src, stageAs: 'scripts_src/*'

    output:
    path 'parser'

    script:
    """
    ${workspace('$PWD/JAVA')}
    cp -RL java_src JAVA
    rm -rf JAVA/biosampleparser
    bioatt_scripts/BuildJava.sh
    mkdir parser
    cp -R JAVA/biosampleparser JAVA/*.jar parser/
    """
}

process LOAD_DATABASE {
    publishDir "${params.outdir}", mode: 'copy'

    input:
    path scripts_src, stageAs: 'scripts_src/*'
    path parser, stageAs: 'parser'
    path bioproject_files, stageAs: 'split_bioproject/*'
    path biosample_files, stageAs: 'split_biosample/*'
    path mapping, stageAs: 'mapping/*'

    output:
    path 'load.log'

    script:
    """
    ${workspace()}
    # The parser writes its log next to its classes, so link them into a
    # directory of this task's own.
    mkdir java
    ln -s "\$PWD"/parser/* java/
    ln -s "\$PWD"/split_bioproject/* bioproject/
    ln -s "\$PWD"/split_biosample/* biosample/
    ln -s "\$PWD/${mapping}" idmap/FilteredMappedIDs.out

    # The database settings, with the password from the environment.  The
    # file is deleted when the task ends, whatever happens.
    trap 'rm -f bioatt_scripts/config.properties' EXIT
    chmod 600 bioatt_scripts/config.properties
    password="\${PGPASSWORD:-}"
    {
      printf 'SERVERNAME=%s:%s\\n' '${params.db_host}' '${params.db_port}'
      printf 'DATABASE_NAME=%s\\n' '${params.db_name}'
      printf 'USERNAME=%s\\n' '${params.db_user}'
      printf 'PASSWORD=%s\\n' "\${password//\\\\/\\\\\\\\}"
    } >> bioatt_scripts/config.properties

    # One parser thread per CPU given to this task, unless set already.
    export BIOATT_PARSER_THREADS="\${BIOATT_PARSER_THREADS:-${task.cpus}}"

    status=0
    bioatt_scripts/DataUpdate.sh || status=\$?
    cp java/error.out load.log || true
    exit \$status
    """
}

workflow {
    if (!params.db_name || !params.db_user) {
        error "Set --db_name and --db_user (and PGPASSWORD in the environment). See 'Running with Nextflow' in README.md."
    }
    [params.db_host, params.db_name, params.db_user].each { v ->
        if (v.toString() =~ /['\\\n]/) {
            error "Database settings may not contain quotes, backslashes or newlines: ${v}"
        }
    }

    // Each stage gets just the scripts it runs, so that -resume reruns a
    // stage when one of them changes, and only then.
    download_scripts = channel.value(scriptFiles(['load_config.sh', 'DataDownload.sh']))
    split_scripts = channel.value(scriptFiles(['load_config.sh', 'DataSplit.sh', 'split_xml.awk']))
    map_scripts = channel.value(scriptFiles(['load_config.sh', 'DataMapping.sh', 'mapBioSampleBioProjectIDs.py']))
    build_scripts = channel.value(scriptFiles(['load_config.sh', 'BuildJava.sh']))
    load_scripts = channel.value(scriptFiles(['load_config.sh', 'DataUpdate.sh', 'geomap.tsv']))
    java_src = channel.value(files("${projectDir}/JAVA/*.{java,jar}", checkIfExists: true))

    bioproject_xml = params.bioproject_xml
        ? channel.value(file(params.bioproject_xml, checkIfExists: true))
        : DOWNLOAD_BIOPROJECT(download_scripts, params.snapshot)
    biosample_xml = params.biosample_xml
        ? channel.value(file(params.biosample_xml, checkIfExists: true))
        : DOWNLOAD_BIOSAMPLE(download_scripts, params.snapshot)

    mapping = params.mapping
        ? channel.value(file(params.mapping, checkIfExists: true))
        : MAP_BIOPROJECT_BIOSAMPLE(map_scripts, bioproject_xml)

    LOAD_DATABASE(
        load_scripts,
        BUILD_PARSER(java_src, build_scripts),
        SPLIT_BIOPROJECT(split_scripts, bioproject_xml),
        SPLIT_BIOSAMPLE(split_scripts, biosample_xml),
        mapping
    )
}

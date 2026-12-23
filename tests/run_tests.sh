#!/usr/bin/env bash
# Test harness for the BioSample/BioProject pipeline.
#
# Builds the Java parser, runs the real pipeline scripts against the small
# synthetic fixtures in tests/fixtures/ and checks what ends up in PostgreSQL.
# NCBI is never contacted: tests/stubs/ provides stand-ins for wget (used by
# DataDownload.sh) and for the E-utilities call in DataMapping.sh.
#
# Needs: bash, awk, gzip, java/javac (8+), python3, psql, and a PostgreSQL
# database the tests may wipe.  Connection settings come from the usual libpq
# variables (PGHOST, PGPORT, PGUSER, PGPASSWORD).  The database must be named
# explicitly, because every table in it is dropped:
#
#   BIOATT_TEST_DATABASE=bioatt_test PGHOST=localhost PGUSER=bioatt \
#     PGPASSWORD=... tests/run_tests.sh
#
# Exits 0 when every check passes, 1 otherwise.
set -u -o pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fixtures="${repo}/tests/fixtures"

if [ -z "${BIOATT_TEST_DATABASE:-}" ]; then
  echo "Set BIOATT_TEST_DATABASE to a database these tests may wipe (all its tables are dropped)." >&2
  exit 2
fi
export PGDATABASE="${BIOATT_TEST_DATABASE}"
export PGHOST="${PGHOST:-localhost}"
export PGPORT="${PGPORT:-5432}"
export PGUSER="${PGUSER:-$(id -un)}"
export PGOPTIONS="${PGOPTIONS:-} -c client_min_messages=warning"

passed=0
failed=0
pass() { passed=$((passed + 1)); echo "  ok   $1"; }
fail() {
  failed=$((failed + 1))
  echo "  FAIL $1"
  if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::error title=Test failed::$1"; fi
}
section() { echo; echo "== $1"; }

# check <description> <expected> <actual>
check() {
  if [ "$2" = "$3" ]; then
    pass "$1"
  else
    fail "$1"
    printf '       expected: %s\n       actual:   %s\n' "$2" "$3"
  fi
}

# q <sql>: runs a query and prints the result unaligned, without headers.
q() { psql -X -q -At -v ON_ERROR_STOP=1 -c "$1"; }

# check_sql <description> <expected> <sql>
check_sql() {
  local actual
  if ! actual="$(q "$3" 2>&1)"; then
    fail "$1"
    echo "       query failed: ${actual}"
    return
  fi
  check "$1" "$2" "$actual"
}

# A fingerprint of every table in the live schema, to show a failed load
# changed nothing.
snapshot() {
  local tables t out=""
  tables="$(q "SELECT tablename FROM pg_tables WHERE schemaname = current_schema() ORDER BY tablename")"
  for t in $tables; do
    out+="${t}:$(q "SELECT count(*) || '/' || coalesce(md5(string_agg(x::text, '|' ORDER BY x::text)), '-') FROM \"${t}\" x") "
  done
  echo "$out"
}

staging_schema_count() {
  q "SELECT count(*) FROM pg_namespace WHERE nspname = 'bioatt_load_staging'"
}

reset_database() {
  q "DROP SCHEMA IF EXISTS bioatt_load_staging CASCADE" >/dev/null
  q "DO \$\$ DECLARE r record; BEGIN
       FOR r IN SELECT viewname FROM pg_views WHERE schemaname = current_schema() LOOP
         EXECUTE format('DROP VIEW IF EXISTS %I CASCADE', r.viewname);
       END LOOP;
       FOR r IN SELECT tablename FROM pg_tables WHERE schemaname = current_schema() LOOP
         EXECUTE format('DROP TABLE IF EXISTS %I CASCADE', r.tablename);
       END LOOP;
     END \$\$" >/dev/null
}

# ---------------------------------------------------------------------------
# Workspace: a copy of scripts/ and JAVA/ with its own config.properties, so
# the tests never touch a real installation's configuration or data files.
work="$(mktemp -d)"
if [ -z "${BIOATT_KEEP_WORKDIR:-}" ]; then
  trap 'rm -rf "${work}"' EXIT
else
  echo "Keeping work directory ${work}"
fi
cp -R "${repo}/scripts" "${work}/scripts"
cp -R "${repo}/JAVA" "${work}/JAVA"
rm -f "${work}/scripts/config.properties" "${work}/scripts/"*.out
mkdir -p "${work}/biosample" "${work}/bioproject" "${work}/idmap"
cat > "${work}/scripts/config.properties" <<EOF
biosamplefilepath=${work}/biosample
bioprojectfilepath=${work}/bioproject
idMapDir=${work}/idmap
scriptpath=${work}/scripts
javapath=${work}/JAVA
SERVERNAME=${PGHOST}:${PGPORT}
DATABASE_NAME=${PGDATABASE}
USERNAME=${PGUSER}
PASSWORD=${PGPASSWORD:-}
EOF
chmod 600 "${work}/scripts/config.properties"
log="${work}/log"
mkdir -p "${log}"

# Puts a fixture set in place the way DataSplit.sh and DataMapping.sh would,
# splitting at max_records records per file so loads span several files.
stage_split() {
  local dir="$1" max_records="$2"
  rm -f "${work}"/biosample/FtpBioSample* "${work}"/bioproject/FtpBioProject*
  awk -v filePrefix="${work}/biosample/FtpBioSample" -v openingTag="<BioSampleSet>" -v closingTag="</BioSampleSet>" \
      -v beginTag1="<BioSample>" -v beginTag2="<BioSample " -v endTag="</BioSample>" -v maxRecords="${max_records}" \
      -f "${work}/scripts/split_xml.awk" "${dir}/biosample_set.xml"
  awk -v filePrefix="${work}/bioproject/FtpBioProject" -v openingTag="<PackageSet>" -v closingTag="</PackageSet>" \
      -v beginTag1="<Package>" -v beginTag2="<Package " -v endTag="</Package>" -v maxRecords="${max_records}" \
      -f "${work}/scripts/split_xml.awk" "${dir}/bioproject.xml"
  cp "${dir}/MappedIDs.tsv" "${work}/idmap/FilteredMappedIDs.out"
}

# run_logged <name> <command...>: runs a command, keeping its output in the log.
run_logged() {
  local name="$1"; shift
  "$@" > "${log}/${name}.log" 2>&1
}

show_log() {
  echo "       --- last lines of ${1}.log"
  tail -n 30 "${log}/${1}.log" | sed 's/^/       /'
  if [ -f "${work}/JAVA/error.out" ]; then
    echo "       --- last lines of JAVA/error.out"
    tail -n 30 "${work}/JAVA/error.out" | sed 's/^/       /'
  fi
}

well_formed() {
  python3 -I -c 'import sys, xml.dom.minidom; xml.dom.minidom.parse(sys.argv[1])' "$1" 2>/dev/null
}

if ! q "SELECT 1" >/dev/null; then
  echo "Cannot connect to database ${PGDATABASE} on ${PGHOST}:${PGPORT} as ${PGUSER}." >&2
  exit 2
fi
reset_database

# ---------------------------------------------------------------------------
section "Build"
if run_logged build "${work}/scripts/BuildJava.sh"; then
  pass "BuildJava.sh compiles the parser"
else
  fail "BuildJava.sh compiles the parser"
  show_log build
  echo; echo "Cannot continue without a parser build."
  exit 1
fi
check "BioSampleParser.class is built" "yes" \
  "$([ -f "${work}/JAVA/biosampleparser/BioSampleParser.class" ] && echo yes || echo no)"

# ---------------------------------------------------------------------------
section "split_xml.awk"
split_dir="${work}/splittest"
mkdir -p "${split_dir}"
awk -v filePrefix="${split_dir}/S" -v openingTag="<BioSampleSet>" -v closingTag="</BioSampleSet>" \
    -v beginTag1="<BioSample>" -v beginTag2="<BioSample " -v endTag="</BioSample>" -v maxRecords="2" \
    -f "${work}/scripts/split_xml.awk" "${fixtures}/initial/biosample_set.xml"
check "5 records at 2 per file make 3 files" "3" "$(find "${split_dir}" -name 'S[0-9]*.xml' | wc -l | tr -d ' ')"
records=0
all_well_formed=yes
for f in "${split_dir}"/S[0-9]*.xml; do
  records=$((records + $(grep -c '<BioSample ' "$f")))
  well_formed "$f" || all_well_formed="no (${f##*/})"
done
check "every record lands in exactly one file" "5" "${records}"
check "split files are well-formed XML (bare & and < are escaped)" "yes" "${all_well_formed}"
check "R&D is escaped as R&amp;D" "1" "$(grep -c 'Smith R&amp;D Labs' "${split_dir}"/S*.xml | awk -F: '{s+=$2} END {print s}')"
# With compress set, each chunk goes through that command as <prefix>N.xml.gz;
# a quote in the path must survive the shell.
gz_dir="${work}/split test's gz"
mkdir -p "${gz_dir}"
awk -v filePrefix="${gz_dir}/S" -v compress="gzip -1" -v openingTag="<BioSampleSet>" -v closingTag="</BioSampleSet>" \
    -v beginTag1="<BioSample>" -v beginTag2="<BioSample " -v endTag="</BioSample>" -v maxRecords="2" \
    -f "${work}/scripts/split_xml.awk" "${fixtures}/initial/biosample_set.xml"
same_gz=yes
for i in 0 1 2; do
  gzip -dc "${gz_dir}/S${i}.xml.gz" | cmp -s - "${split_dir}/S${i}.xml" || same_gz="no (S${i})"
done
check "compressed chunks hold the same XML as plain ones" "3 0 yes" \
  "$(find "${gz_dir}" -name 'S[0-9]*.xml.gz' | wc -l | tr -d ' ') $(find "${gz_dir}" -name 'S[0-9]*.xml' | wc -l | tr -d ' ') ${same_gz}"

# ---------------------------------------------------------------------------
section "Full pipeline (DataUpload.sh with NCBI downloads stubbed)"
export BIOATT_FIXTURE_DIR="${fixtures}/initial"
export BIOATT_STUB_LOG="${log}/stub-urls.txt"
if PATH="${repo}/tests/stubs:${PATH}" run_logged upload "${work}/scripts/DataUpload.sh"; then
  pass "DataUpload.sh succeeds"
else
  fail "DataUpload.sh succeeds"
  show_log upload
fi
check "both NCBI files were requested" "2" "$(wc -l < "${BIOATT_STUB_LOG}" | tr -d ' ')"
check "the BioSample download stays compressed" "yes no" \
  "$([ -f "${work}/biosample/biosample_set.xml.gz" ] && echo yes || echo no) $([ -f "${work}/biosample/biosample_set.xml" ] && echo yes || echo no)"
check "no partial downloads are left behind" "0" \
  "$(find "${work}/biosample" "${work}/bioproject" -name '*.part' | wc -l | tr -d ' ')"
check "DataSplit.sh splits the compressed download into compressed chunks" "5" \
  "$(gzip -dc "${work}"/biosample/FtpBioSample[0-9]*.xml.gz | grep -c '<BioSample ')"
check "DataSplit.sh leaves no plain chunks by default" "0" \
  "$(find "${work}/biosample" "${work}/bioproject" -name 'Ftp*[0-9].xml' | wc -l | tr -d ' ')"
check "DataMapping.sh extracts the BioProject ids" "2001 2002 " "$(tr '\n' ' ' < "${work}/idmap/PRJNA_parsedID.out")"
check "DataMapping.sh passes on the elink pairs for the loader to filter" "1" \
  "$(grep -c 'BioSample9999' "${work}/idmap/FilteredMappedIDs.out")"
check "parser reports the failed record" "1" "$(grep -c '^Failed to store BioSample 1005' "${work}/JAVA/error.out")"
check "parser reports 1 failed record in total" "Failed 1 records (see messages above)" "$(grep '^Failed [0-9]' "${work}/JAVA/error.out")"
check "the COPY batch holding the failing record is redone one record at a time" "1" \
  "$(grep -c '^A batch of .* records was rejected' "${work}/JAVA/error.out")"
check "parser reports 2 skipped records (empty sample, package without ArchiveID)" \
  "Skipped 2 records with no usable data" "$(grep '^Skipped ' "${work}/JAVA/error.out")"

check_sql "samples loaded (empty 1003 skipped, failing 1005 rolled back)" \
  "BioSample1001,BioSample1002,BioSample1004" "SELECT string_agg(sample_id, ',' ORDER BY sample_id) FROM sample"
check_sql "quote and backslash survive in a title" \
  "Isolate from O'Brien lab, run C:\\data\\run1" "SELECT sample_project_title FROM sample WHERE sample_id = 'BioSample1001'"
check_sql "double quotes survive in an attribute" \
  'LT2 "lab" strain' "SELECT strain_name FROM sample WHERE sample_id = 'BioSample1001'"
check_sql "a value that starts with \$&\$ is stored as text, not run as SQL" \
  "\$&\$upper('x')" "SELECT isolate FROM sample WHERE sample_id = 'BioSample1002'"
check_sql "SRA id, organism and serovar for 1001" \
  "SRS1001|Salmonella enterica subsp. enterica serovar Typhimurium|90371|Typhimurium" \
  "SELECT sra || '|' || organism || '|' || ncbi_taxon_id || '|' || computed_serovar FROM sample WHERE sample_id = 'BioSample1001'"
check_sql "serovar and strain computed from the taxonomy name" \
  "Enteritidis|P125109" "SELECT computed_serovar || '|' || computed_strain_name FROM sample WHERE sample_id = 'BioSample1002'"
check_sql "empty <Title/> is stored as NULL" \
  "t" "SELECT sample_project_title IS NULL FROM sample WHERE sample_id = 'BioSample1004'"
check_sql "escaped & and < come back as text" \
  "water & sediment, depth < 5 m" "SELECT isolation_source FROM sample WHERE sample_id = 'BioSample1004'"
check_sql "submission date is a timestamp" \
  "2014-03-05 10:20:30" "SELECT submission_date FROM sample WHERE sample_id = 'BioSample1001'"
check_sql "owner with contact, apostrophe in the name" \
  "Centers for Disease Control|CDC|Ann|O'Brien|ann.obrien@example.org" \
  "SELECT institution || '|' || institution_abbreviation || '|' || fname || '|' || lname || '|' || email FROM owner WHERE sample_id = 'BioSample1001'"
check_sql "owner name with R&D" \
  "Smith R&D Labs" "SELECT string_agg(institution, ',') FROM owner WHERE sample_id = 'BioSample1004'"
check_sql "no owner row for a sample without <Owner>" \
  "0" "SELECT count(*) FROM owner WHERE sample_id = 'BioSample1002'"
check_sql "every submitter row points at the owner row of its own sample" \
  "0" "SELECT count(*) FROM submitter s LEFT JOIN owner o ON o.owner_id = s.owner_id AND o.sample_id = s.sample_id WHERE o.owner_id IS NULL"
check_sql "the owner sequence continues after the highest owner id" \
  "yes" "SELECT CASE WHEN last_value >= (SELECT max(owner_id) FROM owner) THEN 'yes' ELSE 'no' END FROM owner_owner_id_seq"
check_sql "foreign key indexes are built after the load" \
  "submitter_owner_id_idx submitter_sample_id_idx" \
  "SELECT string_agg(indexname, ' ' ORDER BY indexname) FROM pg_indexes WHERE tablename = 'submitter' AND indexname LIKE '%_idx'"
check_sql "geo_loc_name is normalized through geomap.tsv" \
  "USA: Boston|Boston, Massachusetts, United States of America|2014" \
  "SELECT geo_loc_name || '|' || geo_loc_name_mod || '|' || collection_year FROM collection WHERE sample_id = 'BioSample1001'"
check_sql "human host row" \
  "Homo sapiens|F|P-17" "SELECT host || '|' || gender || '|' || host_subject_id FROM human_host WHERE sample_id = 'BioSample1001'"
check_sql "non-human host goes to non_human_host" \
  "BioSample1002" "SELECT string_agg(sample_id, ',') FROM non_human_host"
check_sql "projects loaded (package without ArchiveID skipped)" \
  "BioProject2001,BioProject2002" "SELECT string_agg(project_id, ',' ORDER BY project_id) FROM project"
check_sql "project fields, with quotes and a backslash" \
  "Salmonella survey|The 'quoted' Salmonella survey|Backslash \\ and \"double quotes\" in a description.|eWhole|Salmonella enterica|LT2|eSequencing" \
  "SELECT project_name || '|' || project_title || '|' || description || '|' || target_capture || '|' || organism_name || '|' || strain || '|' || method_type FROM project WHERE project_id = 'BioProject2001'"
check_sql "project owner from <Organization>" \
  "Centers for Disease Control|CDC|Sequencing core" \
  "SELECT institution || '|' || institution_abbreviation || '|' || other_contact_info FROM owner WHERE project_id = 'BioProject2001'"
check_sql "mappings: duplicates collapsed, unknown project and unloaded sample skipped" \
  "BioProject2001-BioSample1001,BioProject2001-BioSample1002,BioProject2002-BioSample1004" \
  "SELECT string_agg(project_id || '-' || sample_id, ',' ORDER BY project_id, sample_id) FROM project_sample"
check "staging schema is gone after a successful load" "0" "$(staging_schema_count)"

# ---------------------------------------------------------------------------
section "Failed loads keep the existing data"
before="$(snapshot)"
check_sql "baseline has data to protect" "3" "SELECT count(*) FROM sample"

# A split file that is cut off part way through a record.
stage_split "${fixtures}/update" 10
head -c 200 "${fixtures}/update/biosample_set.xml" > "${work}/biosample/FtpBioSample0.xml"
if run_logged fail-truncated "${work}/scripts/DataUpdate.sh"; then
  fail "DataUpdate.sh fails on truncated XML"
else
  pass "DataUpdate.sh fails on truncated XML"
fi
check "truncated XML: live data unchanged" "${before}" "$(snapshot)"
check "truncated XML: no staging schema left" "0" "$(staging_schema_count)"

# A load that produces no projects must not replace the live tables.
stage_split "${fixtures}/update" 10
cat > "${work}/bioproject/FtpBioProject0.xml" <<'EOF'
<PackageSet>
<Package><Project><Project><ProjectDescr><Title>no id</Title></ProjectDescr></Project></Project></Package>
</PackageSet>
EOF
if run_logged fail-noprojects "${work}/scripts/DataUpdate.sh"; then
  fail "DataUpdate.sh refuses a load with no projects"
else
  pass "DataUpdate.sh refuses a load with no projects"
fi
check "no projects: live data unchanged" "${before}" "$(snapshot)"

# DataSplit.sh did not run, so there is nothing to load.
rm -f "${work}"/biosample/FtpBioSample* "${work}"/bioproject/FtpBioProject*
if run_logged fail-nofiles "${work}/scripts/DataUpdate.sh"; then
  fail "DataUpdate.sh refuses to run with no split files"
else
  pass "DataUpdate.sh refuses to run with no split files"
fi
check "no split files: live data unchanged" "${before}" "$(snapshot)"

# The mapping file is missing, so the load fails after every record was parsed.
stage_split "${fixtures}/update" 10
rm -f "${work}/idmap/FilteredMappedIDs.out"
if run_logged fail-nomapping "${work}/scripts/DataUpdate.sh"; then
  fail "DataUpdate.sh fails when the mapping file is missing"
else
  pass "DataUpdate.sh fails when the mapping file is missing"
fi
check "missing mapping file: live data unchanged" "${before}" "$(snapshot)"
check "missing mapping file: no staging schema left" "0" "$(staging_schema_count)"

# A view on a live table blocks the swap; the whole load must roll back
# rather than drop the view.
q "CREATE VIEW sample_titles AS SELECT sample_id, sample_project_title FROM sample" >/dev/null
stage_split "${fixtures}/update" 10
if run_logged fail-view "${work}/scripts/DataUpdate.sh"; then
  fail "DataUpdate.sh fails when a view depends on a live table"
else
  pass "DataUpdate.sh fails when a view depends on a live table"
fi
check "dependent view: live data unchanged" "${before}" "$(snapshot)"
check_sql "dependent view: view still exists" "1" "SELECT count(*) FROM pg_views WHERE viewname = 'sample_titles' AND schemaname = current_schema()"
q "DROP VIEW sample_titles" >/dev/null

# ---------------------------------------------------------------------------
section "A successful update replaces the data"
stage_split "${fixtures}/update" 2
check "update fixture is split into several files" "2" "$(find "${work}/biosample" -name 'FtpBioSample[0-9]*.xml' | wc -l | tr -d ' ')"
for attempt in first second; do
  stage_split "${fixtures}/update" 2
  if run_logged "update-${attempt}" "${work}/scripts/DataUpdate.sh"; then
    pass "DataUpdate.sh succeeds (${attempt} run)"
  else
    fail "DataUpdate.sh succeeds (${attempt} run)"
    show_log "update-${attempt}"
  fi
  check_sql "only the new samples remain (${attempt} run)" \
    "BioSample1101,BioSample1102,BioSample1103" "SELECT string_agg(sample_id, ',' ORDER BY sample_id) FROM sample"
  check_sql "only the new project remains (${attempt} run)" \
    "BioProject2101" "SELECT string_agg(project_id, ',') FROM project"
  check_sql "new mappings loaded (${attempt} run)" "3" "SELECT count(*) FROM project_sample"
  check_sql "old owners are gone (${attempt} run)" "0" "SELECT count(*) FROM owner WHERE sample_id = 'BioSample1001'"
  check_sql "owner with no contact keeps its institution (${attempt} run)" \
    "1|European Bioinformatics Institute|EBI|true" \
    "SELECT count(*) || '|' || max(institution) || '|' || max(institution_abbreviation) || '|' || bool_and(fname IS NULL) FROM owner WHERE sample_id = 'BioSample1101'"
  check "no staging schema left (${attempt} run)" "0" "$(staging_schema_count)"
done

# ---------------------------------------------------------------------------
echo
echo "${passed} passed, ${failed} failed"
[ "${failed}" -eq 0 ]

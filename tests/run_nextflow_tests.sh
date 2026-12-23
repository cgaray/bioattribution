#!/usr/bin/env bash
# Tests main.nf, the Nextflow version of the pipeline.
#
# Loads the fixtures in tests/fixtures/ with scripts/DataUpload.sh and with
# main.nf and checks that both leave the same data in PostgreSQL.  Then checks
# that "-resume" reruns only what changed, that a failed load leaves the
# database as it was and can be resumed, and that no database password is
# left in Nextflow's work directory.  NCBI is never contacted: tests/stubs/
# stands in for wget and for the E-utilities call, as in run_tests.sh.
#
# Needs what run_tests.sh needs, plus Nextflow (24.10 or newer, which needs
# Java 17 or newer).  The database must be named explicitly, because every
# table in it is dropped:
#
#   BIOATT_TEST_DATABASE=bioatt_test PGHOST=localhost PGUSER=bioatt \
#     PGPASSWORD=... NEXTFLOW=/path/to/nextflow tests/run_nextflow_tests.sh
#
# Exits 0 when every check passes, 1 otherwise.
set -u -o pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fixtures="${repo}/tests/fixtures"
nextflow="${NEXTFLOW:-nextflow}"

if [ -z "${BIOATT_TEST_DATABASE:-}" ]; then
  echo "Set BIOATT_TEST_DATABASE to a database these tests may wipe (all its tables are dropped)." >&2
  exit 2
fi
export PGDATABASE="${BIOATT_TEST_DATABASE}"
export PGHOST="${PGHOST:-localhost}"
export PGPORT="${PGPORT:-5432}"
export PGUSER="${PGUSER:-$(id -un)}"
export PGOPTIONS="${PGOPTIONS:-} -c client_min_messages=warning"
export NXF_ANSI_LOG=false

passed=0
failed=0
pass() { passed=$((passed + 1)); echo "  ok   $1"; }
fail() {
  failed=$((failed + 1))
  echo "  FAIL $1"
  if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::error title=Test failed::$1"; fi
}
section() { echo; echo "== $1"; }
check() {
  if [ "$2" = "$3" ]; then
    pass "$1"
  else
    fail "$1"
    printf '       expected: %s\n       actual:   %s\n' "$2" "$3"
  fi
}
q() { psql -X -q -At -v ON_ERROR_STOP=1 -c "$1"; }

# A fingerprint of every table in the live schema.
snapshot() {
  local tables t out=""
  tables="$(q "SELECT tablename FROM pg_tables WHERE schemaname = current_schema() ORDER BY tablename")"
  for t in $tables; do
    out+="${t}:$(q "SELECT count(*) || '/' || coalesce(md5(string_agg(x::text, '|' ORDER BY x::text)), '-') FROM \"${t}\" x") "
  done
  echo "$out"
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

work="$(mktemp -d)"
if [ -z "${BIOATT_KEEP_WORKDIR:-}" ]; then
  trap 'rm -rf "${work}"' EXIT
else
  echo "Keeping work directory ${work}"
fi
log="${work}/log"
mkdir -p "${log}"

if ! q "SELECT 1" >/dev/null; then
  echo "Cannot connect to database ${PGDATABASE} on ${PGHOST}:${PGPORT} as ${PGUSER}." >&2
  exit 2
fi
if ! "${nextflow}" -version > "${log}/version.log" 2>&1; then
  echo "Cannot run Nextflow (${nextflow}); set NEXTFLOW to its path." >&2
  cat "${log}/version.log" >&2
  exit 2
fi

# classic <fixture set>: loads a fixture set with DataUpload.sh and prints
# the resulting snapshot.
classic() {
  local dir="${work}/classic"
  rm -rf "${dir}"
  mkdir -p "${dir}/biosample" "${dir}/bioproject" "${dir}/idmap"
  cp -R "${repo}/scripts" "${dir}/scripts"
  cp -R "${repo}/JAVA" "${dir}/JAVA"
  rm -f "${dir}/scripts/config.properties" "${dir}/scripts/"*.out
  cat > "${dir}/scripts/config.properties" <<EOF
biosamplefilepath=${dir}/biosample
bioprojectfilepath=${dir}/bioproject
idMapDir=${dir}/idmap
scriptpath=${dir}/scripts
javapath=${dir}/JAVA
SERVERNAME=${PGHOST}:${PGPORT}
DATABASE_NAME=${PGDATABASE}
USERNAME=${PGUSER}
PASSWORD=${PGPASSWORD:-}
EOF
  "${dir}/scripts/BuildJava.sh" > "${log}/classic-$1.log" 2>&1 &&
    BIOATT_FIXTURE_DIR="${fixtures}/$1" PATH="${repo}/tests/stubs:${PATH}" \
      "${dir}/scripts/DataUpload.sh" >> "${log}/classic-$1.log" 2>&1
}

# nf <log name> <fixture set> <nextflow arguments...>: runs main.nf from the
# test's own launch directory, with NCBI stubbed, writing a trace file.
nf_dir="${work}/nextflow"
mkdir -p "${nf_dir}"
pipeline="${repo}/main.nf"
nf() {
  local name="$1" set="$2"; shift 2
  rm -f "${nf_dir}/trace-${name}.txt"
  (cd "${nf_dir}" &&
    BIOATT_FIXTURE_DIR="${fixtures}/${set}" PATH="${repo}/tests/stubs:${PATH}" \
      "${nextflow}" run "${pipeline}" \
        --db_host "${PGHOST}" --db_port "${PGPORT}" --db_name "${PGDATABASE}" --db_user "${PGUSER}" \
        -with-trace "trace-${name}.txt" "$@") > "${log}/nf-${name}.log" 2>&1
}

# statuses <log name>: "PROCESS=STATUS" for every task in a run, sorted.
statuses() {
  awk -F '\t' 'NR == 1 { for (i = 1; i <= NF; i++) col[$i] = i; next }
               { print $col["name"] "=" $col["status"] }' "${nf_dir}/trace-$1.txt" | sort | tr '\n' ' '
}

show_log() {
  echo "       --- last lines of $1.log"
  tail -n 30 "${log}/$1.log" | sed 's/^/       /'
}

# ---------------------------------------------------------------------------
section "Reference loads with DataUpload.sh"
reset_database
if classic initial; then
  pass "DataUpload.sh loads the initial fixtures"
else
  fail "DataUpload.sh loads the initial fixtures"; show_log classic-initial
fi
expected_initial="$(snapshot)"
reset_database
if classic update; then
  pass "DataUpload.sh loads the update fixtures"
else
  fail "DataUpload.sh loads the update fixtures"; show_log classic-update
fi
expected_update="$(snapshot)"

# ---------------------------------------------------------------------------
section "Full Nextflow run (downloads and elink stubbed)"
reset_database
if nf first initial --snapshot day1; then
  pass "main.nf succeeds"
else
  fail "main.nf succeeds"; show_log nf-first
fi
check "every stage runs" \
  "BUILD_PARSER=COMPLETED DOWNLOAD_BIOPROJECT (day1)=COMPLETED DOWNLOAD_BIOSAMPLE (day1)=COMPLETED LOAD_DATABASE=COMPLETED MAP_BIOPROJECT_BIOSAMPLE=COMPLETED SPLIT_BIOPROJECT=COMPLETED SPLIT_BIOSAMPLE=COMPLETED " \
  "$(statuses first)"
check "the database matches a DataUpload.sh load" "${expected_initial}" "$(snapshot)"
check "the mapping and load log are published" "FilteredMappedIDs.out load.log" \
  "$(find "${nf_dir}/results" -mindepth 1 -maxdepth 1 -printf '%f\n' 2>/dev/null | sort | tr '\n' ' ' | sed 's/ $//')"
check "no database password is left in the work directory" "" \
  "$(grep -rlE '^(PASSWORD|USERNAME)=' "${nf_dir}/work" 2>/dev/null)"

# ---------------------------------------------------------------------------
section "-resume"
if nf resume initial --snapshot day1 -resume; then
  pass "a resumed run succeeds"
else
  fail "a resumed run succeeds"; show_log nf-resume
fi
check "nothing reruns when nothing changed" \
  "BUILD_PARSER=CACHED DOWNLOAD_BIOPROJECT (day1)=CACHED DOWNLOAD_BIOSAMPLE (day1)=CACHED LOAD_DATABASE=CACHED MAP_BIOPROJECT_BIOSAMPLE=CACHED SPLIT_BIOPROJECT=CACHED SPLIT_BIOSAMPLE=CACHED " \
  "$(statuses resume)"
check "the database is unchanged" "${expected_initial}" "$(snapshot)"

# ---------------------------------------------------------------------------
section "Failed load, then -resume"
before="$(snapshot)"
if nf badpass update --snapshot day2 --db_user no_such_user -resume; then
  fail "a load with a wrong user fails"
else
  pass "a load with a wrong user fails"
fi
check "the database keeps the previous data" "${before}" "$(snapshot)"
check "no database password is left after a failure" "" \
  "$(grep -rlE '^(PASSWORD|USERNAME)=' "${nf_dir}/work" 2>/dev/null)"
if nf fixed update --snapshot day2 -resume; then
  pass "the resumed run succeeds"
else
  fail "the resumed run succeeds"; show_log nf-fixed
fi
check "only the load reruns" \
  "BUILD_PARSER=CACHED DOWNLOAD_BIOPROJECT (day2)=CACHED DOWNLOAD_BIOSAMPLE (day2)=CACHED LOAD_DATABASE=COMPLETED MAP_BIOPROJECT_BIOSAMPLE=CACHED SPLIT_BIOPROJECT=CACHED SPLIT_BIOSAMPLE=CACHED " \
  "$(statuses fixed)"
check "the new snapshot's data is loaded, as with DataUpload.sh" "${expected_update}" "$(snapshot)"

# ---------------------------------------------------------------------------
section "Local files (-profile test)"
reset_database
if nf profile initial -profile test; then
  pass "-profile test succeeds"
else
  fail "-profile test succeeds"; show_log nf-profile
fi
check "it skips the downloads and elink" \
  "BUILD_PARSER=COMPLETED LOAD_DATABASE=COMPLETED SPLIT_BIOPROJECT=COMPLETED SPLIT_BIOSAMPLE=COMPLETED " \
  "$(statuses profile)"
check "the database matches a DataUpload.sh load" "${expected_initial}" "$(snapshot)"

reset_database
gzip -c "${fixtures}/initial/biosample_set.xml" > "${work}/biosample_set.xml.gz"
if nf gz initial -profile test --biosample_xml "${work}/biosample_set.xml.gz"; then
  pass "a compressed --biosample_xml loads"
else
  fail "a compressed --biosample_xml loads"; show_log nf-gz
fi
check "the database matches a DataUpload.sh load" "${expected_initial}" "$(snapshot)"

# ---------------------------------------------------------------------------
section "-resume after a script changes"
# A copy of the pipeline, so a script can be changed without touching the
# repository.
copy="${work}/pipeline-copy"
mkdir -p "${copy}/tests"
cp -R "${repo}/main.nf" "${repo}/nextflow.config" "${repo}/scripts" "${repo}/JAVA" "${copy}/"
cp -R "${repo}/tests/fixtures" "${copy}/tests/"
rm -rf "${copy}/JAVA/biosampleparser"
pipeline="${copy}/main.nf"
reset_database
if nf copy1 initial -profile test --outdir results-copy \
   && echo "# changed" >> "${copy}/scripts/DataUpdate.sh" \
   && echo "# changed" >> "${copy}/scripts/config.properties" \
   && nf copy2 initial -profile test --outdir results-copy -resume; then
  pass "both runs succeed"
else
  fail "both runs succeed"; show_log nf-copy1; show_log nf-copy2
fi
check "a change to DataUpdate.sh reruns only the load (config.properties is ignored)" \
  "BUILD_PARSER=CACHED LOAD_DATABASE=COMPLETED SPLIT_BIOPROJECT=CACHED SPLIT_BIOSAMPLE=CACHED " \
  "$(statuses copy2)"
pipeline="${repo}/main.nf"

if nf nodb initial -profile test --db_name ''; then
  fail "a run without --db_name is refused"
else
  pass "a run without --db_name is refused"
fi

echo
echo "${passed} passed, ${failed} failed"
[ "${failed}" -eq 0 ]

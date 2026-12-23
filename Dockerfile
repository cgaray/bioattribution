# The tools every stage of main.nf needs, for "-profile docker" or
# "-profile apptainer" (see "Running with Nextflow" in README.md):
#
#   docker build -t bioattribution .
#
# It holds no code from this repository: Nextflow hands each task the scripts
# and Java sources it runs, so the image does not need rebuilding when they change.
FROM eclipse-temurin:25-jdk

# wget, gzip/pigz and mawk for the downloads and the split, Python with
# requests for the elink mapping (DataMapping.sh runs "python"), and procps
# for Nextflow's task metrics.
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      wget ca-certificates gzip pigz mawk gawk \
      python3 python3-requests python-is-python3 \
      procps \
 && rm -rf /var/lib/apt/lists/*

# shellcheck shell=bash disable=SC2034  # sourced; the variables it sets are used by the caller
# Reads the path settings from config.properties without executing it as shell code,
# so values containing spaces or shell characters are handled safely.
# Database credentials are deliberately not loaded into the shell; Java reads them directly.
config_file="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/config.properties"
if [ ! -f "$config_file" ]; then
  echo "Missing $config_file. Run install.py first." >&2
  exit 1
fi
# Start empty, so a value inherited from the environment cannot stand in for
# a setting missing from config.properties.
biosamplefilepath="" bioprojectfilepath="" idMapDir="" scriptpath="" javapath=""
while IFS= read -r line || [ -n "$line" ]; do
  line="${line%$'\r'}"
  case "$line" in
    ''|'#'*|'!'*) continue ;;
  esac
  key="${line%%=*}"
  value="${line#*=}"
  case "$key" in
    biosamplefilepath|bioprojectfilepath|idMapDir|scriptpath|javapath)
      printf -v "$key" '%s' "$value"
      ;;
  esac
done < "$config_file"
for required in biosamplefilepath bioprojectfilepath idMapDir scriptpath javapath; do
  if [ -z "${!required:-}" ]; then
    echo "$required is not set in $config_file" >&2
    exit 1
  fi
done
classpath="${javapath}:${javapath}/postgresql-42.7.15.jar:${javapath}/xom-1.2.8.jar"
unset line key value required config_file

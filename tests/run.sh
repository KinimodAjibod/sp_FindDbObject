#!/usr/bin/env bash
# Run sp_FindDbObject tests against SQL Server in Docker.
# Usage:
#   tests/run.sh            # SQL Server 2017
#   tests/run.sh 2017
#   tests/run.sh 2022
#   tests/run.sh all        # 2017, then 2022
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PASSWORD="${SQL_PASSWORD:-FindDbObj_Test_2017!}"

if docker info >/dev/null 2>&1; then
  DOCKER=(docker)
elif sudo docker info >/dev/null 2>&1; then
  DOCKER=(sudo docker)
else
  echo "Docker is not available. Start the daemon and rerun tests/run.sh." >&2
  exit 1
fi

docker_cmd() {
  "${DOCKER[@]}" "$@"
}

sqlcmd_path() {
  local container="$1"
  docker_cmd exec "$container" bash -lc 'if [[ -x /opt/mssql-tools18/bin/sqlcmd ]]; then echo /opt/mssql-tools18/bin/sqlcmd; elif [[ -x /opt/mssql-tools/bin/sqlcmd ]]; then echo /opt/mssql-tools/bin/sqlcmd; else exit 1; fi'
}

run_sql_file() {
  local container="$1"
  local file="$2"
  local sqlcmd extra=()
  sqlcmd="$(sqlcmd_path "$container")"
  if [[ "$sqlcmd" == *tools18* ]]; then
    extra+=(-C)
  fi
  docker_cmd exec -i "$container" "$sqlcmd" \
    -S localhost -U sa -P "$PASSWORD" -d master -b -I -f 65001 \
    "${extra[@]}" -i /dev/stdin < "$file"
}

run_sql_query() {
  local container="$1"
  local query="$2"
  local sqlcmd extra=()
  sqlcmd="$(sqlcmd_path "$container")"
  if [[ "$sqlcmd" == *tools18* ]]; then
    extra+=(-C)
  fi
  docker_cmd exec -i "$container" "$sqlcmd" \
    -S localhost -U sa -P "$PASSWORD" -d master -b -I \
    "${extra[@]}" -Q "$query"
}

wait_ready() {
  local container="$1"
  local attempt
  for attempt in $(seq 1 60); do
    if run_sql_query "$container" "SELECT 1" >/dev/null 2>&1; then
      return 0
    fi
    sleep 3
  done
  echo "SQL Server in ${container} did not become ready." >&2
  docker_cmd logs "$container" 2>&1 | tail -40 >&2
  return 1
}

run_version() {
  local version="$1"
  local image="mcr.microsoft.com/mssql/server:${version}-latest"
  local container="fdo-mssql${version}"

  echo "=== SQL Server ${version} (${image}) ==="
  docker_cmd pull "$image"

  if ! docker_cmd ps --format '{{.Names}}' | grep -qx "$container"; then
    docker_cmd rm -f "$container" >/dev/null 2>&1 || true
    docker_cmd run -d --name "$container" \
      -e ACCEPT_EULA=Y \
      -e "SA_PASSWORD=${PASSWORD}" \
      -e "MSSQL_SA_PASSWORD=${PASSWORD}" \
      -e MSSQL_PID=Developer \
      "$image" >/dev/null
  fi

  wait_ready "$container"
  run_sql_query "$container" "EXEC sys.sp_configure 'show advanced options', 1; RECONFIGURE; EXEC sys.sp_configure 'max server memory (MB)', 4096; RECONFIGURE;" >/dev/null

  echo "--- install procedure ---"
  run_sql_file "$container" "$ROOT/sp_FindDbObject.sql"
  echo "--- build fixture databases ---"
  run_sql_file "$container" "$ROOT/tests/01_setup.sql"
  echo "--- assertions ---"
  run_sql_file "$container" "$ROOT/tests/02_assert.sql"
}

VERSIONS=("$@")
if [[ ${#VERSIONS[@]} -eq 0 ]]; then
  VERSIONS=(2017)
fi

for version in "${VERSIONS[@]}"; do
  if [[ "$version" == "all" ]]; then
    run_version 2017
    run_version 2022
  else
    run_version "$version"
  fi
done

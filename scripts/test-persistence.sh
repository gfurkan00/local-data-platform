#!/usr/bin/env bash
# Proves that data outlives the containers: writes a marker in MinIO and in PostgreSQL,
# removes the containers with `make down`, recreates them with `make up` and reads the
# marker back. The container IDs must change, the data must not.
set -euo pipefail

# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
load_outputs

MAKE="${MAKE:-make}"
TOKEN="persistence-$(date +%s)-$$-$RANDOM"
MARKER_KEY="persistence/marker.txt"

run_make() {
  "$MAKE" -C "$ROOT_DIR" --no-print-directory "$1"
}

container_id() {
  docker inspect -f '{{.Id}}' "$1"
}

# Every container of the stack, monitoring included: they all share the project prefix.
# Asks Docker for the list instead of reading a failed `docker inspect` as "gone":
# with the daemon unreachable the answer must be a failure, not a pass.
containers_gone() {
  local left
  left="$(docker ps --all --format '{{.Names}}' --filter "name=^${PROJECT}-" | xargs)" || return 1
  if [ -n "$left" ]; then
    echo "still present: $left"
    return 1
  fi
}

volumes_present() {
  local volume
  if [ -z "$VOLUMES" ]; then
    echo "the containers had no named volumes"
    return 1
  fi
  for volume in $VOLUMES; do
    docker volume inspect "$volume" >/dev/null || return 1
  done
}

minio_holds_marker() {
  [ "$(s3 GET "$MARKER_KEY")" = "$TOKEN" ]
}

postgres_holds_marker() {
  [ "$(pg warehouse warehouse 'select token from persistence_marker')" = "$TOKEN" ]
}

# A missing container has no ID: that must fail, not count as "a different ID".
containers_recreated() {
  local minio_id postgres_id
  minio_id="$(container_id "$MINIO_CONTAINER")" || return 1
  postgres_id="$(container_id "$POSTGRES_CONTAINER")" || return 1
  [ "$minio_id" != "$MINIO_ID_BEFORE" ] && [ "$postgres_id" != "$POSTGRES_ID_BEFORE" ]
}

# A container removed without a grace period is killed: the data survives thanks to the
# write-ahead log, but PostgreSQL has to run crash recovery on the next start.
# The log is read in full before looking at it, and the check passes only on the line
# PostgreSQL prints after a clean stop: an unreadable log is a failure, not a pass.
postgres_stopped_cleanly() {
  local log
  if ! log="$(docker logs "$POSTGRES_CONTAINER" 2>&1)"; then
    printf 'cannot read the logs of %s:\n%s\n' "$POSTGRES_CONTAINER" "$log"
    return 1
  fi
  case "$log" in
    *'not properly shut down'*)
      echo "PostgreSQL ran crash recovery when it started"
      return 1
      ;;
    *'database system was shut down at'*) return 0 ;;
    *)
      echo "no shutdown record in the logs of $POSTGRES_CONTAINER"
      return 1
      ;;
  esac
}

remove_marker() {
  s3 DELETE "$MARKER_KEY" >/dev/null &&
    pg warehouse warehouse 'drop table persistence_marker' >/dev/null
}

check "marker written to bucket $BUCKET" s3 PUT "$MARKER_KEY" "$TOKEN"
# A run interrupted halfway leaves its table in the volume: drop it first, so the test
# can always be run again.
check "marker written to database $WAREHOUSE_DB_NAME" pg warehouse warehouse \
  "drop table if exists persistence_marker; create table persistence_marker (token text); insert into persistence_marker values ('$TOKEN')"

# Without a marker there is nothing to prove: stop before touching the containers.
if [ "$FAILURES" -ne 0 ]; then finish; fi

MINIO_ID_BEFORE="$(container_id "$MINIO_CONTAINER")"
POSTGRES_ID_BEFORE="$(container_id "$POSTGRES_CONTAINER")"
VOLUMES="$(docker inspect -f '{{range .Mounts}}{{.Name}} {{end}}' "$MINIO_CONTAINER" "$POSTGRES_CONTAINER" | xargs)"

check "make down succeeds" run_make down
check "all containers are gone" containers_gone
check "volumes are still there: $VOLUMES" volumes_present
check "make up succeeds" run_make up
check "both containers were recreated with new IDs" containers_recreated
check "MinIO still holds the marker" minio_holds_marker
check "PostgreSQL still holds the marker" postgres_holds_marker
check "PostgreSQL was stopped cleanly, with no crash recovery" postgres_stopped_cleanly
check "marker removed" remove_marker

finish

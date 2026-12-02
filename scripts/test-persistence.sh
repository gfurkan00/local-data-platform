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

containers_gone() {
  ! docker inspect "$MINIO_CONTAINER" >/dev/null 2>&1 &&
    ! docker inspect "$POSTGRES_CONTAINER" >/dev/null 2>&1
}

volumes_present() {
  local volume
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

containers_recreated() {
  [ "$(container_id "$MINIO_CONTAINER")" != "$MINIO_ID_BEFORE" ] &&
    [ "$(container_id "$POSTGRES_CONTAINER")" != "$POSTGRES_ID_BEFORE" ]
}

# A container removed without a grace period is killed: the data survives thanks to the
# write-ahead log, but PostgreSQL has to run crash recovery on the next start.
postgres_stopped_cleanly() {
  ! docker logs "$POSTGRES_CONTAINER" 2>&1 | grep -q 'not properly shut down'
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
check "both containers are gone" containers_gone
check "volumes are still there: $VOLUMES" volumes_present
check "make up succeeds" run_make up
check "both containers were recreated with new IDs" containers_recreated
check "MinIO still holds the marker" minio_holds_marker
check "PostgreSQL still holds the marker" postgres_holds_marker
check "PostgreSQL was stopped cleanly, with no crash recovery" postgres_stopped_cleanly
check "marker removed" remove_marker

finish

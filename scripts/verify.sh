#!/usr/bin/env bash
# Checks the running stack from the outside: published ports, bucket access,
# database logins and isolation between the two databases.
# Every check runs even if an earlier one fails, so the report is always complete.
set -euo pipefail

# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
load_outputs

http_ok() {
  curl --silent --show-error --fail --max-time 5 --output /dev/null "$1"
}

object_round_trip() {
  local key content
  key="verify/$(date +%s)-$$.txt"
  content="written by verify.sh at $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  s3 PUT "$key" "$content" >/dev/null &&
    [ "$(s3 GET "$key")" = "$content" ] &&
    s3 DELETE "$key" >/dev/null
}

anonymous_read_denied() {
  [ "$(s3_anon_status verify/anonymous-probe.txt)" = 403 ]
}

# owns_database <orchestrator|warehouse>: the role logs in and can create objects.
owns_database() {
  [ "$(pg "$1" "$1" 'select current_user')" = "$(db_name "$1")" ] &&
    pg "$1" "$1" 'create table verify_probe (id int); drop table verify_probe' >/dev/null
}

check "MinIO API answers on $MINIO_ENDPOINT" http_ok "http://$MINIO_ENDPOINT/minio/health/live"
check "MinIO console answers on $MINIO_CONSOLE_URL" http_ok "$MINIO_CONSOLE_URL/"
check "$S3_ACCESS_KEY writes, reads back and deletes an object in $BUCKET" object_round_trip
check "anonymous read of $BUCKET is denied" anonymous_read_denied
refute "$S3_ACCESS_KEY cannot create a bucket of its own" "error: 403" \
  s3_raw PUT verify-forbidden-bucket

check "$ORCHESTRATOR_DB_NAME logs in to its own database" owns_database orchestrator
refute "$ORCHESTRATOR_DB_NAME is refused by database $WAREHOUSE_DB_NAME" \
  "permission denied for database" pg orchestrator warehouse 'select 1'
check "$WAREHOUSE_DB_NAME logs in to its own database" owns_database warehouse
refute "$WAREHOUSE_DB_NAME is refused by database $ORCHESTRATOR_DB_NAME" \
  "permission denied for database" pg warehouse orchestrator 'select 1'

finish

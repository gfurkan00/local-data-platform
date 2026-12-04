#!/usr/bin/env bash
# Shared helpers for verify.sh and test-persistence.sh. Source this file, do not run it.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TERRAFORM="${TERRAFORM:-terraform}"

CHECKS=0
FAILURES=0

# tf_out <infra|config|monitoring> <output>: prints one Terraform output of the given layer.
# With no state Terraform prints nothing and exits 0, so an empty value is the sign
# that the stack is not deployed. A failure of Terraform itself is shown as it is.
tf_out() {
  local value
  if ! value="$("$TERRAFORM" -chdir="$ROOT_DIR/$1" output -raw "$2")"; then
    echo "cannot read the Terraform outputs of $1/ (error above): if the stack was never deployed, run 'make up' first" >&2
    exit 1
  fi
  if [ -z "$value" ]; then
    echo "stack not deployed: run 'make up' first" >&2
    exit 1
  fi
  printf '%s' "$value"
}

# load_outputs: reads everything the checks need, once, before any check runs.
# shellcheck disable=SC2034  # the variables are read by the scripts that source this file
load_outputs() {
  PROJECT="$(tf_out infra project)"
  NETWORK="$(tf_out infra network_name)"
  MINIO_ENDPOINT="$(tf_out infra minio_endpoint)"
  MINIO_CONSOLE_URL="$(tf_out infra minio_console_url)"
  POSTGRES_IMAGE="$(tf_out infra postgres_image)"
  MINIO_CONTAINER="$(tf_out infra minio_container_name)"
  POSTGRES_CONTAINER="$(tf_out infra postgres_container_name)"
  BUCKET="$(tf_out config bucket_name)"
  S3_ACCESS_KEY="$(tf_out config minio_app_access_key)"
  S3_SECRET_KEY="$(tf_out config minio_app_secret_key)"
  ORCHESTRATOR_DB_NAME="$(tf_out config orchestrator_db_name)"
  ORCHESTRATOR_DB_PASSWORD="$(tf_out config orchestrator_db_password)"
  WAREHOUSE_DB_NAME="$(tf_out config warehouse_db_name)"
  WAREHOUSE_DB_PASSWORD="$(tf_out config warehouse_db_password)"
  PROMETHEUS_URL="$(tf_out monitoring prometheus_url)"
}

# check <description> <command...>: passes when the command succeeds.
check() {
  local description="$1" output
  shift
  CHECKS=$((CHECKS + 1))
  if output="$("$@" 2>&1)"; then
    printf 'ok    %s\n' "$description"
  else
    FAILURES=$((FAILURES + 1))
    printf 'FAIL  %s\n' "$description"
    if [ -n "$output" ]; then printf '%s\n' "$output" | sed 's/^/        /'; fi
  fi
}

# refute <description> <expected error> <command...>: passes only when the command
# fails AND its output contains the expected error. A bare "it failed" would also pass
# with the stack switched off, which proves nothing about access control.
refute() {
  local description="$1" expected="$2" output
  shift 2
  CHECKS=$((CHECKS + 1))
  if output="$("$@" 2>&1)"; then
    FAILURES=$((FAILURES + 1))
    printf 'FAIL  %s\n        the command succeeded but had to be refused\n' "$description"
  elif printf '%s' "$output" | grep -q -- "$expected"; then
    printf 'ok    %s\n' "$description"
  else
    FAILURES=$((FAILURES + 1))
    printf 'FAIL  %s\n        failed, but not with "%s":\n' "$description" "$expected"
    printf '%s\n' "$output" | sed 's/^/        /'
  fi
}

# finish: prints the totals and exits non-zero if any check failed.
finish() {
  printf '%d checks, %d failed\n' "$CHECKS" "$FAILURES"
  if [ "$FAILURES" -ne 0 ]; then exit 1; fi
}

# s3_raw <GET|PUT|DELETE> <path> [body]: signed request as the application user to any
# path of the S3 API. Fails on HTTP >= 400; GET prints the response. The credentials go
# through --config on stdin so they never appear in the process list.
s3_raw() {
  local method="$1" path="$2"
  local args=(--silent --show-error --fail --max-time 5 --config -
    --aws-sigv4 "aws:amz:us-east-1:s3" --request "$method")
  if [ "$method" = PUT ]; then
    args+=(--header "Content-Type: text/plain" --data-binary "${3-}")
  fi
  curl "${args[@]}" "http://$MINIO_ENDPOINT/$path" <<EOF
user = "$S3_ACCESS_KEY:$S3_SECRET_KEY"
EOF
}

# s3 <GET|PUT|DELETE> <key> [body]: same, on an object of the data bucket.
s3() {
  local method="$1" key="$2"
  shift 2
  s3_raw "$method" "$BUCKET/$key" "$@"
}

# s3_anon_status <key>: prints the HTTP status of an unsigned GET (000 if unreachable).
s3_anon_status() {
  curl --silent --output /dev/null --max-time 5 --write-out '%{http_code}' \
    "http://$MINIO_ENDPOINT/$BUCKET/$1" || true
}

db_name() {
  case "$1" in
    orchestrator) printf '%s' "$ORCHESTRATOR_DB_NAME" ;;
    warehouse) printf '%s' "$WAREHOUSE_DB_NAME" ;;
  esac
}

db_password() {
  case "$1" in
    orchestrator) printf '%s' "$ORCHESTRATOR_DB_PASSWORD" ;;
    warehouse) printf '%s' "$WAREHOUSE_DB_PASSWORD" ;;
  esac
}

# pg <role> <database> <sql>: runs psql as <role> against the database owned by
# <database>; both are "orchestrator" or "warehouse" (a role is named after its database).
# psql runs from the PostgreSQL image on the project network and reaches the server by
# its network alias: this exercises password authentication over TCP. `docker exec`
# would go through the local socket, which the official image trusts without a password.
pg() {
  PGPASSWORD="$(db_password "$1")" docker run --rm --network "$NETWORK" \
    -e PGPASSWORD -e PGCONNECT_TIMEOUT=5 "$POSTGRES_IMAGE" \
    psql -h postgres -U "$(db_name "$1")" -d "$(db_name "$2")" \
    -v ON_ERROR_STOP=1 -X -At -c "$3"
}

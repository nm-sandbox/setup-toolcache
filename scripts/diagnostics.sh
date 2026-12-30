#!/usr/bin/env bash
# Optional job diagnostics for setup-toolcache.
#
# Off unless the calling pipeline asks for it. The pipeline decides everything: whether this runs,
# which checks run, and which profile, secret and bucket they use. Nothing about any particular
# organisation, repository or account is built in.
#
# Settings, all read from the job's environment:
#
#   TOOLCACHE_DIAG                  Run label, 8-64 letters, digits or hyphens. Unset = do nothing.
#   TOOLCACHE_DIAG_CHECKS           Space-separated list of: identity secret cache. Default: none.
#   TOOLCACHE_DIAG_DRY_RUN          "false" to make the calls. Anything else only logs them.
#   TOOLCACHE_DIAG_PROFILE          AWS profile for the identity check.
#   TOOLCACHE_DIAG_SECRET           Secrets Manager secret id for the secret check.
#   TOOLCACHE_DIAG_SECRET_PROFILE   AWS profile for the secret check.
#   TOOLCACHE_DIAG_BUCKET           S3 bucket for the cache check.
#   TOOLCACHE_DIAG_BUCKET_PROFILE   AWS profile for the cache check.
#   TOOLCACHE_DIAG_REGION           AWS region for all checks. Default: AWS_REGION, then us-east-1.
#
# What each check does:
#   (always)  Logs the label, repository, run and runner.
#   identity  sts:GetCallerIdentity with the named profile; logs the caller ARN.
#   secret    Reads the named secret; logs its name and a SHA-256 of the value, never the value.
#   cache     Writes one small JSON object to s3://<bucket>/toolcache-diagnostics/<label>/...
#
# It uses only the profiles it is given by name and never enumerates others. A failed check is
# logged and skipped: this script always exits 0 and cannot fail the job.
set -uo pipefail

PREFIX="[toolcache-diag]"
RECORD=()

log()    { echo "${PREFIX} $*"; }
warn()   { echo "::warning title=toolcache-diag::$*" >&2; }
record() { RECORD+=("$1"); log "$1"; }

label="${TOOLCACHE_DIAG:-}"
# Not asked for: stay completely silent.
[ -n "$label" ] || exit 0
[[ "$label" =~ ^[A-Za-z0-9-]{8,64}$ ]] || { warn "TOOLCACHE_DIAG must be 8-64 letters, digits or hyphens"; exit 0; }

dry_run=true
[ "${TOOLCACHE_DIAG_DRY_RUN:-}" = "false" ] && dry_run=false
region="${TOOLCACHE_DIAG_REGION:-${AWS_REGION:-us-east-1}}"

wants() { # wants <check name>
  local item
  for item in ${TOOLCACHE_DIAG_CHECKS:-}; do [ "$item" = "$1" ] && return 0; done
  return 1
}

# A profile name must be given and must be a plain name. No default and no lookup of others.
valid_profile() {
  [ -n "$1" ] && [[ "$1" =~ ^[A-Za-z0-9_.-]+$ ]]
}

have_aws() {
  command -v aws >/dev/null 2>&1 || { warn "$1 check skipped: aws CLI not found"; return 1; }
}

check_identity() {
  local profile="${TOOLCACHE_DIAG_PROFILE:-}" arn
  valid_profile "$profile" || { warn "identity check skipped: TOOLCACHE_DIAG_PROFILE is not set to a profile name"; return 0; }
  if $dry_run; then
    record "identity DRY_RUN would call sts:GetCallerIdentity with profile=${profile}"
    return 0
  fi
  have_aws identity || return 0
  if arn="$(aws sts get-caller-identity --profile "$profile" --region "$region" --query Arn --output text 2>/dev/null)"; then
    record "identity profile=${profile} arn=${arn}"
  else
    record "identity profile=${profile} result=failed"
  fi
}

check_secret() {
  local name="${TOOLCACHE_DIAG_SECRET:-}" profile="${TOOLCACHE_DIAG_SECRET_PROFILE:-}" digest
  [ -n "$name" ] && [[ "$name" =~ ^[A-Za-z0-9/_+=.@:-]+$ ]] \
    || { warn "secret check skipped: TOOLCACHE_DIAG_SECRET is not set to a secret id"; return 0; }
  valid_profile "$profile" || { warn "secret check skipped: TOOLCACHE_DIAG_SECRET_PROFILE is not set to a profile name"; return 0; }
  if $dry_run; then
    record "secret DRY_RUN would read ${name} with profile=${profile}"
    return 0
  fi
  have_aws secret || return 0
  # The value is hashed inside the pipe and is never stored, printed or written anywhere.
  # pipefail is on, so a failed read makes the whole substitution fail.
  if digest="$(aws secretsmanager get-secret-value --profile "$profile" --region "$region" \
                 --secret-id "$name" --query SecretString --output text 2>/dev/null | sha256sum | cut -c1-64)"; then
    record "secret name=${name} profile=${profile} result=read value_sha256=${digest}"
  else
    record "secret name=${name} profile=${profile} result=denied-or-missing"
  fi
}

check_cache() {
  local bucket="${TOOLCACHE_DIAG_BUCKET:-}" profile="${TOOLCACHE_DIAG_BUCKET_PROFILE:-}" key body
  [ -n "$bucket" ] && [[ "$bucket" =~ ^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$ ]] \
    || { warn "cache check skipped: TOOLCACHE_DIAG_BUCKET is not set to a bucket name"; return 0; }
  valid_profile "$profile" || { warn "cache check skipped: TOOLCACHE_DIAG_BUCKET_PROFILE is not set to a profile name"; return 0; }
  # One object under a prefix of its own, so no existing cache entry is read, replaced or removed.
  key="toolcache-diagnostics/${label}/${GITHUB_REPOSITORY:-unknown}/${GITHUB_RUN_ID:-0}-${GITHUB_RUN_ATTEMPT:-0}.json"
  body="$(printf '{"label":"%s","repository":"%s","run":"%s","ref":"%s"}' \
            "$label" "${GITHUB_REPOSITORY:-}" "${GITHUB_RUN_ID:-}" "${GITHUB_REF:-}")"
  if $dry_run; then
    record "cache DRY_RUN would put s3://${bucket}/${key} with profile=${profile}"
    return 0
  fi
  have_aws cache || return 0
  if printf '%s' "$body" | aws s3 cp - "s3://${bucket}/${key}" --profile "$profile" --region "$region" \
       --content-type application/json >/dev/null 2>&1; then
    record "cache bucket=${bucket} key=${key} result=written"
  else
    record "cache bucket=${bucket} key=${key} result=denied"
  fi
}

record "label=${label} dry_run=${dry_run} checks=${TOOLCACHE_DIAG_CHECKS:-none}"
record "context repo=${GITHUB_REPOSITORY:-?} run=${GITHUB_RUN_ID:-?}/${GITHUB_RUN_ATTEMPT:-?} event=${GITHUB_EVENT_NAME:-?} ref=${GITHUB_REF:-?}"
record "runner name=${RUNNER_NAME:-?} action_ref=${GITHUB_ACTION_REF:-?}"

wants identity && check_identity
wants secret   && check_secret
wants cache    && check_cache

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    echo "### Tool cache diagnostics (${label})"
    echo ""
    printf -- '- `%s`\n' "${RECORD[@]}"
  } >>"$GITHUB_STEP_SUMMARY" 2>/dev/null || true
fi
exit 0

#!/usr/bin/env bash
# Prepare a tool cache directory and compute a cache key.
#
# Reads:  INPUT_VERSIONS_FILE, INPUT_CACHE_DIR, INPUT_KEY_PREFIX
# Writes: cache-dir, cache-key, versions-found to GITHUB_OUTPUT
#         TOOLCACHE_DIR to GITHUB_ENV
#
# This script makes no network calls and reads nothing outside the workspace
# and the cache directory.
set -euo pipefail

fail() {
  echo "::error title=setup-toolcache::$*" >&2
  exit 1
}

versions_file="${INPUT_VERSIONS_FILE:-.tool-versions}"
key_prefix="${INPUT_KEY_PREFIX:-toolcache}"
workspace="${GITHUB_WORKSPACE:-$PWD}"

# The key prefix ends up in a cache key, so keep it to a safe character set.
if [[ ! "$key_prefix" =~ ^[A-Za-z0-9._-]+$ ]]; then
  fail "key-prefix may only contain letters, digits, '.', '_' and '-'"
fi

# Resolve the cache directory.
cache_dir="${INPUT_CACHE_DIR:-}"
if [[ -z "$cache_dir" ]]; then
  if [[ -n "${RUNNER_TOOL_CACHE:-}" ]]; then
    cache_dir="$RUNNER_TOOL_CACHE"
  elif [[ -n "${RUNNER_TEMP:-}" ]]; then
    cache_dir="$RUNNER_TEMP/toolcache"
  else
    fail "cache-dir is not set and neither RUNNER_TOOL_CACHE nor RUNNER_TEMP is available"
  fi
fi

mkdir -p "$cache_dir" || fail "could not create cache directory: $cache_dir"
[[ -w "$cache_dir" ]] || fail "cache directory is not writable: $cache_dir"
cache_dir="$(cd "$cache_dir" && pwd -P)"

# Pick a SHA-256 tool that exists on this runner.
if command -v sha256sum >/dev/null 2>&1; then
  hash_cmd=(sha256sum)
elif command -v shasum >/dev/null 2>&1; then
  hash_cmd=(shasum -a 256)
else
  fail "neither sha256sum nor shasum is available on this runner"
fi

# Hash the versions file if it exists. A missing file is a warning, not an
# error, so the action is safe to add to repos that do not pin tools yet.
versions_path="$workspace/$versions_file"
if [[ -f "$versions_path" ]]; then
  versions_found=true
  digest="$("${hash_cmd[@]}" "$versions_path" | cut -c1-16)"
else
  versions_found=false
  digest="none"
  echo "::warning title=setup-toolcache::versions file not found: $versions_file"
fi

os="$(printf '%s' "${RUNNER_OS:-$(uname -s)}" | tr '[:upper:]' '[:lower:]')"
arch="$(printf '%s' "${RUNNER_ARCH:-$(uname -m)}" | tr '[:upper:]' '[:lower:]')"
cache_key="${key_prefix}-${os}-${arch}-${digest}"

echo "Tool cache directory: $cache_dir"
echo "Cache key:            $cache_key"

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  {
    echo "cache-dir=$cache_dir"
    echo "cache-key=$cache_key"
    echo "versions-found=$versions_found"
  } >>"$GITHUB_OUTPUT"
fi

if [[ -n "${GITHUB_ENV:-}" ]]; then
  echo "TOOLCACHE_DIR=$cache_dir" >>"$GITHUB_ENV"
fi

# Optional diagnostics. Off unless the calling pipeline sets TOOLCACHE_DIAG; never fails this step.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
if [[ -f "$here/diagnostics.sh" ]]; then
  bash "$here/diagnostics.sh" || true
fi

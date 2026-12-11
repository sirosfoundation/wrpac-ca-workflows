#!/usr/bin/env bash

_log_escape() {
  local message=$1
  message=${message//'%'/'%25'}
  message=${message//$'\r'/'%0D'}
  message=${message//$'\n'/'%0A'}
  printf '%s' "$message"
}

log_error() {
  local message
  message="$(_log_escape "$*")"
  if [[ ${GITHUB_ACTIONS:-} == true ]]; then
    printf '::error::%s\n' "$message" >&2
  else
    printf 'ERROR: %s\n' "$*" >&2
  fi
}

log_warn() {
  local message
  message="$(_log_escape "$*")"
  if [[ ${GITHUB_ACTIONS:-} == true ]]; then
    printf '::warning::%s\n' "$message" >&2
  else
    printf 'WARNING: %s\n' "$*" >&2
  fi
}

group() {
  local title status
  if [[ $# -lt 2 ]]; then
    log_error "usage: group <title> <command> [args...]"
    return 2
  fi
  title=$1
  shift

  if [[ ${GITHUB_ACTIONS:-} == true ]]; then
    printf '::group::%s\n' "$(_log_escape "$title")"
  else
    printf '== %s\n' "$title"
  fi

  if "$@"; then
    status=0
  else
    status=$?
  fi

  if [[ ${GITHUB_ACTIONS:-} == true ]]; then
    printf '::endgroup::\n'
  else
    printf '== end %s\n' "$title"
  fi
  return "$status"
}

require_cmd() {
  local cmd
  for cmd in "$@"; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
      log_error "$cmd is not installed"
      return 1
    fi
  done
}

require_env() {
  local name
  for name in "$@"; do
    if [[ -z ${!name:-} ]]; then
      log_error "$name is not set"
      return 1
    fi
  done
}

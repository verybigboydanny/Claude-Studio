#!/bin/bash
# Static check of the backend's hard security rules (Docs/Contracts/08-backend-architecture.md §7).
# Reads source files only. Lines that are comments (start with //) are ignored, so the rules can be
# documented in comments.
#
#  1. Backend code never names files that hold secrets or live profile state.
#  2. Process / shell execution exists only in the one allowed file.
#  3. The backend has no network code.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
status=0

code_lines() { # file -> non-comment lines with line numbers
  grep -n -v -E '^[[:space:]]*//' "$1" || true
}

check_forbidden() { # description, regex, allowed-file-regex (may be empty)
  local description="$1" regex="$2" allowed="${3:-}"
  while IFS= read -r file; do
    if [ -n "$allowed" ] && [[ "$file" =~ $allowed ]]; then continue; fi
    hits=$(code_lines "$file" | grep -E "$regex" || true)
    if [ -n "$hits" ]; then
      echo "VIOLATION ($description) in $file:"
      echo "$hits" | sed 's/^/    /'
      status=1
    fi
  done < <(find Backend -name '*.swift' 2>/dev/null | sort)
}

check_forbidden "secret or live-state file names" 'config\.json|claude_desktop_config|Cookies|Local Storage|IndexedDB|Session Storage|oauth|token' ''
check_forbidden "Keychain access" 'SecItem|Keychain' ''
check_forbidden "process or shell execution" '\bProcess\(\)|NSTask|posix_spawn|system\(|popen\(|NSAppleScript' 'Backend/Discovery/RunningProcessDetector\.swift$'
check_forbidden "network access" 'URLSession|NWConnection|CFStream|URLRequest|NSURLConnection' ''

if [ $status -eq 0 ]; then
  echo "check-backend-security: no violations found."
fi
exit $status

#!/bin/bash
# Claude Studio: dependency-boundary check (Docs/Contracts/04-ui-backend-communication.md section 1).
# Owner: UI Engineer.
#
# STATUS: WRITTEN BUT NOT YET RUN. The UI Engineer cannot execute scripts in its
# environment. Run it once from the workspace root and report problems:
#     bash Scripts/check-boundaries.sh
# It is written for the macOS default bash (3.2) and BSD grep/sed.
#
# Rules checked:
#   1. Core/    imports only Foundation.
#   2. Backend/ never imports SwiftUI, AppKit or UIKit.
#   3. UI/      never references a type declared in Backend/ (only App/ may).
#   5. UI/      never redeclares a type that Core/ declares (duplicate-type compile error).
#   4. UI/ and App/ never mention the secret-bearing profile files
#      (config.json, claude_desktop_config.json): doc 01 section 0.
# Rule "only App/ constructs concrete stores" is enforced by code review.
#
# Exit status: 0 = clean, 1 = violations found.

set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
failed=0

violation() {
  echo "BOUNDARY VIOLATION: $1"
  failed=1
}

# --- Rule 1: Core imports only Foundation ------------------------------------
if [ -d "$ROOT/Core" ]; then
  out=$(grep -rnE '^[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*import[[:space:]]+' \
          --include='*.swift' "$ROOT/Core" \
        | grep -vE 'import[[:space:]]+Foundation[[:space:]]*(//.*)?$') || true
  if [ -n "$out" ]; then
    violation "Core/ must import only Foundation:"
    echo "$out"
  fi
fi

# --- Rule 2: Backend does not import UI frameworks ---------------------------
if [ -d "$ROOT/Backend" ]; then
  out=$(grep -rnE '^[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*import[[:space:]]+(SwiftUI|AppKit|UIKit)\b' \
          --include='*.swift' "$ROOT/Backend") || true
  if [ -n "$out" ]; then
    violation "Backend/ must not import SwiftUI, AppKit or UIKit:"
    echo "$out"
  fi
fi

# --- Rule 3: UI does not reference Backend-only types -------------------------
# Type names declared in a folder (top-level and nested declarations), sorted.
declared_types() {
  grep -rhoE '^[[:space:]]*((public|internal|private|fileprivate|open|final|indirect)[[:space:]]+)*(actor|class|struct|enum|protocol)[[:space:]]+[A-Z][A-Za-z0-9_]*' \
    --include='*.swift' "$1" 2>/dev/null \
  | awk '{print $NF}' | sort -u
}

if [ -d "$ROOT/Backend" ] && [ -d "$ROOT/UI" ]; then
  backend_names=$(declared_types "$ROOT/Backend")
  core_names=""
  [ -d "$ROOT/Core" ] && core_names=$(declared_types "$ROOT/Core")
  # Names declared in Backend/ and NOT also declared in Core/.
  backend_only=$(comm -23 <(printf '%s\n' "$backend_names") <(printf '%s\n' "$core_names"))

  while IFS= read -r name; do
    [ -z "$name" ] && continue
    # Comment-only lines are ignored: naming a backend type in prose is not a dependency.
    hits=$(grep -rnw --include='*.swift' -- "$name" "$ROOT/UI" | grep -vE ':[0-9]+:[[:space:]]*//') || true
    if [ -n "$hits" ]; then
      violation "UI/ references Backend-only type '$name':"
      echo "$hits"
    fi
  done <<< "$backend_only"
fi

# --- Rule 5: UI does not redeclare a type that Core already declares ---------
# One module in the app target: two declarations of the same name is a compile error.
if [ -d "$ROOT/Core" ] && [ -d "$ROOT/UI" ]; then
  dup=$(comm -12 <(declared_types "$ROOT/UI") <(declared_types "$ROOT/Core"))
  if [ -n "$dup" ]; then
    violation "UI/ redeclares types that Core/ already declares:"
    echo "$dup"
  fi
fi

# --- Rule 4: UI and App never mention secret-bearing profile files ------------
for dir in UI App; do
  if [ -d "$ROOT/$dir" ]; then
    out=$(grep -rnE --include='*.swift' 'claude_desktop_config|config\.json' "$ROOT/$dir") || true
    if [ -n "$out" ]; then
      violation "$dir/ must not reference profile secret files (doc 01 section 0):"
      echo "$out"
    fi
  fi
done

if [ "$failed" -eq 0 ]; then
  echo "check-boundaries: no violations found."
fi
exit "$failed"

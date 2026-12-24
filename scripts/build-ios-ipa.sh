#!/usr/bin/env bash
# Build an iOS IPA using the project's declared SDK and output paths.
# Pass --signed or --ad-hoc for a signed IPA, --no-carplay to omit CarPlay,
# and --debug, --profile, or --release to select the build configuration.
set -euo pipefail
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec node "$script_dir/workspace.mjs" build ios-ipa "$@"

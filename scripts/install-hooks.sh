#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ "$(git -C "${REPO_ROOT}" config --get core.hooksPath 2>/dev/null || true)" != ".githooks" ]]; then
    git -C "${REPO_ROOT}" config core.hooksPath .githooks
fi
chmod +x "${REPO_ROOT}/.githooks/pre-commit"
echo "Configured git core.hooksPath=.githooks (pre-commit runs scripts/check.sh)"

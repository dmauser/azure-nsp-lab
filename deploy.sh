#!/usr/bin/env bash
# ============================================================================
# deploy.sh (root) – Azure Network Security Perimeter Lab
# ============================================================================
# This is a convenience wrapper. The full deploy script is in scripts/deploy.sh
# Usage:
#   ./deploy.sh [OPTIONS]   (same options as scripts/deploy.sh)
# ============================================================================
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec "$SCRIPT_DIR/scripts/deploy.sh" "$@"


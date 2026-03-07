#!/usr/bin/env bash
# ============================================================================
# cleanup.sh – Remove all Azure NSP Lab resources
# ============================================================================
# Usage:
#   chmod +x scripts/cleanup.sh
#   ./scripts/cleanup.sh [--resource-group <name>] [--yes]
# ============================================================================
set -euo pipefail

RG_NAME="rg-nsp-lab"
FORCE=false

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
error() { echo -e "${RED}[ERROR]${NC} $*" >&2; exit 1; }
ok()    { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }

while [[ $# -gt 0 ]]; do
  case $1 in
    -g|--resource-group) RG_NAME="$2"; shift 2;;
    -y|--yes) FORCE=true; shift;;
    *) error "Unknown option: $1";;
  esac
done

az account show &>/dev/null || error "Not logged in to Azure. Run: az login"

# Check RG exists
if ! az group show --name "$RG_NAME" &>/dev/null; then
  warn "Resource group '$RG_NAME' does not exist. Nothing to clean up."
  exit 0
fi

warn "This will permanently delete resource group: $RG_NAME and ALL its resources."

if [[ "$FORCE" != "true" ]]; then
  echo -n "Are you sure? Type the resource group name to confirm: "
  read -r CONFIRM
  [[ "$CONFIRM" != "$RG_NAME" ]] && { warn "Aborted."; exit 0; }
fi

echo "Deleting resource group $RG_NAME..."
az group delete --name "$RG_NAME" --yes --no-wait
ok "Resource group deletion initiated (running in background)."
ok "Run 'az group show -n $RG_NAME' to check completion status."

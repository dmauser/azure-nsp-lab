#!/usr/bin/env bash
# ============================================================================
# deploy.sh – Azure NSP Lab Deployment Script
# ============================================================================
# Usage:
#   chmod +x scripts/deploy.sh
#   ./scripts/deploy.sh [OPTIONS]
#
# Options:
#   -g, --resource-group <name>   Resource group name  (default: rg-nsp-lab)
#   -l, --location <region>       Azure region         (default: eastus)
#   -p, --phase <phase>           Deployment phase     (default: builtinFirewall)
#                                   builtinFirewall | nspLearning | nspEnforced
#   -i, --ip <CIDR>               Allowed IP prefix    (default: auto-detect)
#   -o, --object-id <guid>        Admin user objectId  (required)
#   --password <password>         VM admin password    (required)
#   -h, --help                    Show this help
#
# Examples:
#   # Phase 1 – deploy with built-in firewall
#   ./scripts/deploy.sh -g rg-nsp-lab -l eastus -p builtinFirewall -o <ObjectId>
#
#   # Phase 2 – add NSP in learning mode
#   ./scripts/deploy.sh -g rg-nsp-lab -p nspLearning -o <ObjectId>
#
#   # Phase 3 – enforce NSP
#   ./scripts/deploy.sh -g rg-nsp-lab -p nspEnforced -o <ObjectId>
# ============================================================================
set -euo pipefail

# ── Defaults ──────────────────────────────────────────────────────────────────
RG_NAME="rg-nsp-lab"
LOCATION="eastus"
PHASE="builtinFirewall"
ALLOWED_IP=""
ADMIN_OBJECT_ID=""
ADMIN_PASSWORD=""
VM_SIZE="Standard_B2s"
NAME_PREFIX="nsplab"

# ── Colours ───────────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'

log()    { echo -e "${CYAN}[INFO]${NC}  $*"; }
ok()     { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()   { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error()  { echo -e "${RED}[ERROR]${NC} $*" >&2; exit 1; }

usage() {
  sed -n '/^# Usage:/,/^# =====/p' "$0" | grep '^#' | sed 's/^# \{0,\}//'
  exit 0
}

# ── Argument Parsing ──────────────────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
  case $1 in
    -g|--resource-group) RG_NAME="$2"; shift 2;;
    -l|--location)       LOCATION="$2"; shift 2;;
    -p|--phase)          PHASE="$2"; shift 2;;
    -i|--ip)             ALLOWED_IP="$2"; shift 2;;
    -o|--object-id)      ADMIN_OBJECT_ID="$2"; shift 2;;
    --password)          ADMIN_PASSWORD="$2"; shift 2;;
    --vm-size)           VM_SIZE="$2"; shift 2;;
    -h|--help)           usage;;
    *) error "Unknown option: $1";;
  esac
done

# ── Validate Phase ────────────────────────────────────────────────────────────
case $PHASE in
  builtinFirewall|nspLearning|nspEnforced) ;;
  *) error "Invalid phase: $PHASE. Must be builtinFirewall | nspLearning | nspEnforced";;
esac

# ── Validate Required Params ──────────────────────────────────────────────────
[[ -z "$ADMIN_OBJECT_ID" ]] && error "--object-id is required. Run: az ad signed-in-user show --query id -o tsv"

# Prompt for password if not provided
if [[ -z "$ADMIN_PASSWORD" ]]; then
  echo -n "Enter VM admin password: "; read -rs ADMIN_PASSWORD; echo
  echo -n "Confirm VM admin password: "; read -rs ADMIN_PASSWORD_CONFIRM; echo
  [[ "$ADMIN_PASSWORD" != "$ADMIN_PASSWORD_CONFIRM" ]] && error "Passwords do not match."
fi

# Auto-detect public IP if not provided
if [[ -z "$ALLOWED_IP" ]]; then
  log "Auto-detecting your public IP address..."
  DETECTED_IP=$(curl -s https://api.ipify.org 2>/dev/null || echo "")
  if [[ -n "$DETECTED_IP" ]]; then
    ALLOWED_IP="${DETECTED_IP}/32"
    ok "Detected public IP: $ALLOWED_IP"
  else
    warn "Could not auto-detect IP. Using 0.0.0.0/32 (no IP-based allow rule). You can update this later."
    ALLOWED_IP="0.0.0.0/32"
  fi
fi

# ── Check Prerequisites ───────────────────────────────────────────────────────
log "Checking prerequisites..."
command -v az   &>/dev/null || error "Azure CLI not found. Install from: https://aka.ms/InstallAzureCLIDeb"
command -v bicep &>/dev/null || az bicep install

az account show &>/dev/null || error "Not logged in to Azure. Run: az login"

SUBSCRIPTION_ID=$(az account show --query id -o tsv)
SUBSCRIPTION_NAME=$(az account show --query name -o tsv)
ok "Using subscription: $SUBSCRIPTION_NAME ($SUBSCRIPTION_ID)"

# ── Create Resource Group ─────────────────────────────────────────────────────
log "Creating resource group: $RG_NAME in $LOCATION..."
az group create \
  --name "$RG_NAME" \
  --location "$LOCATION" \
  --tags "project=azure-nsp-lab" "environment=lab" "phase=$PHASE" \
  --output none
ok "Resource group ready."

# ── Pick Parameters File ──────────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"

case $PHASE in
  builtinFirewall) PARAMS_FILE="$REPO_ROOT/main.bicepparam";;
  nspLearning)     PARAMS_FILE="$REPO_ROOT/parameters/phase2-nsp-learning.bicepparam";;
  nspEnforced)     PARAMS_FILE="$REPO_ROOT/parameters/phase3-nsp-enforced.bicepparam";;
esac

# ── Banner ────────────────────────────────────────────────────────────────────
echo ""
echo -e "${CYAN}╔══════════════════════════════════════════════════════════════╗${NC}"
echo -e "${CYAN}║          Azure Network Security Perimeter Lab                ║${NC}"
echo -e "${CYAN}╠══════════════════════════════════════════════════════════════╣${NC}"
echo -e "${CYAN}║${NC}  Phase         : ${YELLOW}$PHASE${NC}"
echo -e "${CYAN}║${NC}  Resource Group: $RG_NAME"
echo -e "${CYAN}║${NC}  Location      : $LOCATION"
echo -e "${CYAN}║${NC}  Allowed IP    : $ALLOWED_IP"
echo -e "${CYAN}╚══════════════════════════════════════════════════════════════╝${NC}"
echo ""

# ── Deploy ────────────────────────────────────────────────────────────────────
DEPLOYMENT_NAME="nsp-lab-${PHASE}-$(date +%Y%m%d%H%M%S)"

log "Starting deployment: $DEPLOYMENT_NAME..."

az deployment group create \
  --name "$DEPLOYMENT_NAME" \
  --resource-group "$RG_NAME" \
  --template-file "$REPO_ROOT/main.bicep" \
  --parameters "$PARAMS_FILE" \
  --parameters \
      location="$LOCATION" \
      namePrefix="$NAME_PREFIX" \
      deploymentPhase="$PHASE" \
      allowedIpPrefix="$ALLOWED_IP" \
      adminObjectId="$ADMIN_OBJECT_ID" \
      adminPassword="$ADMIN_PASSWORD" \
      vmSize="$VM_SIZE" \
  --output table

if [[ $? -eq 0 ]]; then
  ok ""
  ok "╔══════════════════════════════════════════════════════════════╗"
  ok "║  Deployment SUCCEEDED                                        ║"
  ok "╚══════════════════════════════════════════════════════════════╝"
  echo ""

  # Print key outputs
  log "Deployment outputs:"
  az deployment group show \
    --name "$DEPLOYMENT_NAME" \
    --resource-group "$RG_NAME" \
    --query "properties.outputs" \
    --output table 2>/dev/null || true

  echo ""
  log "Next steps:"
  case $PHASE in
    builtinFirewall)
      echo "  1. Connect to the test VM via Azure Bastion."
      echo "  2. Run: curl -s --max-time 5 <storageEndpoint>  (should succeed from private endpoint)"
      echo "  3. Try accessing from a non-allowed IP (should be blocked by firewall)."
      echo "  4. When ready to migrate to NSP, re-deploy with phase = nspLearning";;
    nspLearning)
      echo "  1. Enable Diagnostic Settings on the NSP to send logs to Log Analytics."
      echo "  2. Generate traffic from the VM and from your workstation."
      echo "  3. Query NSP logs: NSPMatchedFlows table in Log Analytics."
      echo "  4. Verify all legitimate traffic appears in the logs."
      echo "  5. When confident, re-deploy with phase = nspEnforced";;
    nspEnforced)
      echo "  1. Run connectivity tests – allowed traffic should still work."
      echo "  2. Try accessing from an IP NOT in the allow-list → should be BLOCKED."
      echo "  3. Review NSP Diagnostic Logs for blocked events."
      echo "  4. Demo complete! You have successfully migrated from built-in firewall to NSP.";;
  esac
else
  error "Deployment FAILED. Check the Azure portal or run: az deployment group show --name $DEPLOYMENT_NAME -g $RG_NAME"
fi

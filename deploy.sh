#!/bin/bash

# Parameters
RG_NAME="myResourceGroup"
LOCATION="eastus"
VNET_NAME="az-vnet"
SUBNET_NAME="subnet1"
SUBNET_PREFIX="10.0.0.0/24"
VM_SIZE="Standard_B1s"
VM_NAME_PREFIX="azvm"

read -rp "Enter admin username [azureuser]: " USERNAME
USERNAME="${USERNAME:-azureuser}"
while true; do
    read -rsp "Enter admin password: " PASSWORD; echo
    read -rsp "Confirm admin password: " PASSWORD_CONFIRM; echo
    [[ "${PASSWORD}" == "${PASSWORD_CONFIRM}" && -n "${PASSWORD}" ]] && break
    echo "Passwords do not match. Please try again."
done

echo creating resource group...
az group create \
    --name "${RG_NAME}" \
    --location "${LOCATION}"

echo creating virtual network and subnet...
az network vnet create \
    --name "${VNET_NAME}" \
    --resource-group "${RG_NAME}" \
    --subnet-name "${SUBNET_NAME}"

echo creating subnet...
az network vnet subnet create \
    --name "${SUBNET_NAME}" \
    --resource-group "${RG_NAME}" \
    --vnet-name "${VNET_NAME}" \
    --address-prefix "${SUBNET_PREFIX}"

for i in 1 2 3; do
    VM_NAME="${VM_NAME_PREFIX}${i}"
    az vm create \
        --resource-group "${RG_NAME}" \
        --name "${VM_NAME}" \
        --image UbuntuLTS \
        --vnet-name "${VNET_NAME}" \
        --subnet "${SUBNET_NAME}" \
        --size "${VM_SIZE}" \
        --admin-username "${USERNAME}" \
        --admin-password "${PASSWORD}" \
        --authentication-type password \
        --nsg "" \
        --public-ip-address ""
done

RAND_SUFFIX=$(printf "%05d" "${RANDOM}")
for i in 01 02 03; do
    STORAGE_ACCOUNT_NAME="azlabnsp${RAND_SUFFIX}${i}"
    az storage account create \
        --name "${STORAGE_ACCOUNT_NAME}" \
        --resource-group "${RG_NAME}" \
        --location "${LOCATION}" \
        --sku Standard_LRS
done


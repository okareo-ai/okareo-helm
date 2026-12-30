#!/usr/bin/env bash

set -euo pipefail

# Required inputs
: "${KEYVAULT_NAME:?Set KEYVAULT_NAME}"

# Optional inputs
AKS_NAMESPACE="${AKS_NAMESPACE:-okareo}"
K8S_SECRET_NAME="${K8S_SECRET_NAME:-okareo-app-secrets}"

# Key Vault secret name overrides
KV_DB_USER="${KV_DB_USER:-db-user}"
KV_DB_PASSWORD="${KV_DB_PASSWORD:-db-password}"
KV_DB_NAME="${KV_DB_NAME:-db-name}"
KV_DATABASE_URL="${KV_DATABASE_URL:-database-url}"
KV_TENANT_DB="${KV_TENANT_DB:-tenant-db}"
KV_EVAL_API_KEY="${KV_EVAL_API_KEY:-eval-api-key}"
KV_VLLM_API_KEY="${KV_VLLM_API_KEY:-vllm-api-key}"
KV_OKAREO_JWT_PRIVATE_KEY="${KV_OKAREO_JWT_PRIVATE_KEY:-okareo-jwt-private-key}"
KV_PROVIDER_SECRET_KEYS="${KV_PROVIDER_SECRET_KEYS:-provider-secret-keys}"
KV_PROVIDER_SECRET_ACTIVE_KEY_VERSION="${KV_PROVIDER_SECRET_ACTIVE_KEY_VERSION:-provider-secret-active-key-version}"

fetch_kv_secret() {
  local keyvault_secret_name="$1"
  az keyvault secret show \
    --vault-name "$KEYVAULT_NAME" \
    --name "$keyvault_secret_name" \
    --query value \
    -o tsv
}

# Prints nothing when the vault does not have the secret. Any other error stops the script,
# because applying the Secret without a key that it had before removes that key.
fetch_optional_kv_secret() {
  local keyvault_secret_name="$1"
  local error
  if ! error="$(fetch_kv_secret "$keyvault_secret_name" 2>&1 >/dev/null)"; then
    if [[ "$error" == *SecretNotFound* ]]; then
      return 0
    fi
    echo "$error" >&2
    return 1
  fi
  fetch_kv_secret "$keyvault_secret_name"
}

echo "Reading secrets from Key Vault '$KEYVAULT_NAME'..."

DB_USER="$(fetch_kv_secret "$KV_DB_USER")"
DB_PASSWORD="$(fetch_kv_secret "$KV_DB_PASSWORD")"
DB_NAME="$(fetch_kv_secret "$KV_DB_NAME")"
DATABASE_URL="$(fetch_kv_secret "$KV_DATABASE_URL")"
TENANT_DB="$(fetch_kv_secret "$KV_TENANT_DB")"
EVAL_API_KEY="$(fetch_kv_secret "$KV_EVAL_API_KEY")"
VLLM_API_KEY="$(fetch_kv_secret "$KV_VLLM_API_KEY")"
OKAREO_JWT_PRIVATE_KEY="$(fetch_kv_secret "$KV_OKAREO_JWT_PRIVATE_KEY")"
PROVIDER_SECRET_KEYS="$(fetch_optional_kv_secret "$KV_PROVIDER_SECRET_KEYS")"
PROVIDER_SECRET_ACTIVE_KEY_VERSION="$(fetch_optional_kv_secret "$KV_PROVIDER_SECRET_ACTIVE_KEY_VERSION")"

optional_args=()
if [[ -n "$PROVIDER_SECRET_KEYS" ]]; then
  optional_args+=(--from-literal=PROVIDER_SECRET_KEYS="$PROVIDER_SECRET_KEYS")
fi
if [[ -n "$PROVIDER_SECRET_ACTIVE_KEY_VERSION" ]]; then
  optional_args+=(--from-literal=PROVIDER_SECRET_ACTIVE_KEY_VERSION="$PROVIDER_SECRET_ACTIVE_KEY_VERSION")
fi

echo "Upserting Kubernetes Secret '$K8S_SECRET_NAME' in namespace '$AKS_NAMESPACE'..."

kubectl -n "$AKS_NAMESPACE" create secret generic "$K8S_SECRET_NAME" \
  --from-literal=DB_USER="$DB_USER" \
  --from-literal=DB_PASSWORD="$DB_PASSWORD" \
  --from-literal=DB_NAME="$DB_NAME" \
  --from-literal=DATABASE_URL="$DATABASE_URL" \
  --from-literal=TENANT_DB="$TENANT_DB" \
  --from-literal=EVAL_API_KEY="$EVAL_API_KEY" \
  --from-literal=VLLM_API_KEY="$VLLM_API_KEY" \
  --from-literal=OKAREO_JWT_PRIVATE_KEY="$OKAREO_JWT_PRIVATE_KEY" \
  ${optional_args[@]+"${optional_args[@]}"} \
  --dry-run=client -o yaml | kubectl apply -f -

echo "Done. Secret '$K8S_SECRET_NAME' is ready for Helm existingSecretName."

# AKS Deployment Guide (GitHub Actions + CLI)

This repository has a GitHub workflow that deploys backend and frontend services to your AKS clusters.

Run the orchestrated command below to deploy the full split standalone footprint automatically:
- backend cluster: services + external Redis + external NATS
- frontend cluster: frontend + ingress resources (served by ingress-nginx)

Orchestrated single-run workflow (recommended):

Placeholder guide:
- `<org>/<repo>`: GitHub repository that contains these workflows (typically `okareo-ai/okareo-helm`).
- `<backend-aks-rg>` / `<backend-aks-cluster>`: backend AKS resource group + cluster.
- `<frontend-aks-rg>` / `<frontend-aks-cluster>`: frontend AKS resource group + cluster.
- `<kubernetes-namespace>`: namespace used in both clusters.
- `<redis-release-name>` / `<nats-release-name>`: external dependency release names in backend cluster.
- `<app-domain>` / `<api-domain>`: public frontend and API hostnames routed by frontend ingress.

GitHub Actions-specific prerequisites:
- Workflow/secrets setup in `<org>/<repo>`:
  - Orchestrated workflow exists: `.github/workflows/deploy-aks-split-orchestrated.yml`
  - GitHub Secrets: `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID`
  - GitHub Secrets: `OKAREO_REGISTRY_SERVER`, `OKAREO_REGISTRY_USERNAME`, `OKAREO_REGISTRY_PASSWORD`
  - GitHub Variable: `OKAREO_VALUES_YAML` or `OKAREO_VALUES_YAML_B64`

```bash
gh workflow run deploy-aks-split-orchestrated.yml --repo <org>/<repo> \
  -f backend_aks_resource_group=<backend-aks-rg> \
  -f backend_aks_cluster_name=<backend-aks-cluster> \
  -f frontend_aks_resource_group=<frontend-aks-rg> \
  -f frontend_aks_cluster_name=<frontend-aks-cluster> \
  -f kubernetes_namespace=<kubernetes-namespace> \
  -f backend_release_name=okareo-services \
  -f frontend_release_name=okareo-frontend \
  -f backend_values_overlay_path=deploy/values/cluster-backend-services.example.yaml \
  -f frontend_values_overlay_template_path=deploy/values/cluster-frontend-hostbased-crosscluster.example.yaml \
  -f redis_release_name=<redis-release-name> \
  -f redis_values_path=deploy/values/redis-ha-4node.servicepool.example.yaml \
  -f nats_release_name=<nats-release-name> \
  -f nats_values_path=deploy/values/nats-4node.servicepool.example.yaml \
  -f frontend_app_host=<app-domain> \
  -f frontend_api_host=<api-domain> \
  -f create_namespace=true \
  -f backend_helm_timeout=30m \
  -f frontend_helm_timeout=20m
```

And to watch each run:

Placeholder guide:
- `<org>/<repo>`: Same GitHub repo used for `gh workflow run`.
- `<run-id>`: Run identifier from `gh run list` output for `deploy-aks-split-orchestrated.yml`.

```bash
gh run list --repo <org>/<repo> --workflow "deploy-aks-split-orchestrated.yml" --limit 5
gh run watch <run-id> --repo <org>/<repo>
```

## Commands for deploying to AKS cluster (CLI)

```bash
cd ~/git/okareo-helm
export NS="okareo"
```

### Make the signing key and the airgap token

You make the signing key, the tenant ID and the airgap token. Run the steps in one `bash` or `zsh` shell.

**Warning: if the install already runs, do not make a new tenant ID.** Skip the command in step 1. Set `TENANT_ID` to the ID that is in `config.frontendTenantsJson` in your values file now. A new ID makes a new, empty organization. Your data stays under the old ID, and the app does not show it.

If the install already has a signing key and a token, and you only need a new token, go to [Renew the airgap token](#renew-the-airgap-token).

**Warning: with SSO, delete `"token"` from `config.frontendTenantsJson`.** If the token stays, the app lets in every visitor as an Admin, without SSO. For a new install with SSO, do steps 1 and 2, and skip step 3. If you move a running install to SSO, skip steps 1 to 3 below. Do the steps in [Make a new signing key for a move to SSO](./helm/okareo-standalone/README.md#make-a-new-signing-key-for-a-move-to-sso).

With SSO, use this line in your values file:

```yaml
config:
  frontendTenantsJson: '[{"id":"<TENANT_ID>","name":"<DISPLAY_NAME>"}]'
```

If the app and the API have different hostnames, also set `SSO_COOKIE_DOMAIN` in `services.extraEnv` to their parent domain. Without it, sign-in does not complete.

1. Choose the tenant ID for a new install. It can be any unique text. This command makes one:

   ```bash
   export TENANT_ID="$(uuidgen | tr '[:upper:]' '[:lower:]')"
   ```

2. Make the signing key.
   Do not make a new key for an install that already has one, unless you move the install to SSO. The backend refuses each token that the old key signed.
   For a move to SSO, a new key is required. See [Make a new signing key for a move to SSO](./helm/okareo-standalone/README.md#make-a-new-signing-key-for-a-move-to-sso).
   For any other running install, set `OKAREO_JWT_PRIVATE_KEY` to the key that it uses now.
   If you must change the key and you do not use SSO, make a new token with the new key, and change both together.

   ```bash
   export OKAREO_JWT_PRIVATE_KEY="$(openssl genrsa 2048 | openssl base64 -A)"
   ```

3. Make the airgap token. It is a JWT that your key signs with RS256. The backend accepts only a token from its own key.
   The token must have an expiry time (`exp`). This token expires after 365 days.

   ```bash
   b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }
   NOW="$(date +%s)"
   JWT_HEADER="$(printf '{"alg":"RS256","typ":"JWT"}' | b64url)"
   JWT_CLAIMS="$(printf '{"type":"bootstrap","tenantId":"%s","sub":"airgap-user","iat":%s,"exp":%s}' \
     "$TENANT_ID" "$NOW" "$((NOW + 365 * 86400))" | b64url)"
   JWT_SIGNATURE="$(printf '%s.%s' "$JWT_HEADER" "$JWT_CLAIMS" \
     | openssl dgst -sha256 -sign <(printf '%s' "$OKAREO_JWT_PRIVATE_KEY" | openssl base64 -d -A) \
     | b64url)"
   export OKAREO_AIRGAP_TOKEN="$JWT_HEADER.$JWT_CLAIMS.$JWT_SIGNATURE"
   ```

Put the values in these places:

- `OKAREO_JWT_PRIVATE_KEY`: the same key in the `okareo-app-secrets` Secret. If the chart makes the Secret, use `secrets.okareoJwtPrivateKey`.
- `<TENANT_ID>`: `config.frontendTenantsJson` and `config.servicesTenantsJson` in your values file. Use the same ID in both.
- `<OKAREO_AIRGAP_TOKEN>`: `config.frontendTenantsJson` in your values file. With SSO, there is no token.

Keep the key and the token secret. Do not commit them.

#### Renew the airgap token

With SSO, skip this part. There is no airgap token.

The token from step 3 expires after 365 days. Renew it before that day.
After that day, the app shows the page "Auth configuration is incomplete" until you renew the token.
A browser with an open session can work for up to 24 hours more.

**Warning: do not do steps 1 and 2 again.** A new tenant ID makes a new, empty organization. A new signing key makes the old token invalid.

1. Set the tenant ID and the signing key that the install uses now. If you read the key from the Secret in the cluster, decode it from base64 one time.

   ```bash
   export TENANT_ID="<EXISTING_TENANT_ID>"
   export OKAREO_JWT_PRIVATE_KEY="<EXISTING_SIGNING_KEY>"
   ```

2. Do step 3 above again, in the same shell.
3. In your values file, replace the old token in `config.frontendTenantsJson` with the new token. Do not change the tenant ID.
4. Run `helm upgrade` for the release that runs the frontend, with the same values files as before.
   If you deploy with GitHub Actions, store the changed values file in the GitHub Variable again. Then run the workflow.

You do not need to restart the pods. The token is in a ConfigMap, and `helm upgrade` restarts the pods when that ConfigMap changes.
A change of only the Secret, for example a new signing key, does not restart the pods. After that change, restart the backend Deployment.

### Create the Secret and install Okareo

1) Create the namespace and the app Secret

**Warning: if the install already runs, skip this step.** It replaces the database password and the signing key that the install uses now.

If you move a running install to SSO, add only the new signing key and `SSO_CLIENT_SECRET` to the Secret. Do it before you run `helm upgrade`. See [Make a new signing key for a move to SSO](./helm/okareo-standalone/README.md#make-a-new-signing-key-for-a-move-to-sso).

1. Create the namespace:

   ```bash
   kubectl create namespace "$NS" --dry-run=client -o yaml | kubectl apply -f -
   ```

2. Copy the example Secret. Git ignores the copy. Do not commit it, because it holds passwords and keys.

   ```bash
   cp examples/okareo-app-secrets.example.yaml okareo-app-secrets.yaml
   ```

3. Edit `okareo-app-secrets.yaml` and replace the placeholders:

   | Key | Value |
   | --- | --- |
   | `DB_USER`, `DB_PASSWORD`, `DB_NAME` | The database user, password and name. |
   | `DATABASE_URL`, `TENANT_DB` | The database URL. Use the same URL for both keys. |
   | `EVAL_API_KEY` | The API key for your models. |
   | `VLLM_API_KEY` | Keep `sk-none` if you do not use a vLLM model. |
   | `OKAREO_JWT_PRIVATE_KEY` | The signing key from [the part above](#make-the-signing-key-and-the-airgap-token), on one line. |
   | `PROVIDER_SECRET_KEYS`, `PROVIDER_SECRET_ACTIVE_KEY_VERSION` | Only for a Target with a credential. See [Targets with a credential](./helm/okareo-standalone/README.md#targets-with-a-credential). If you do not use them, delete both lines. |
   | `SSO_CLIENT_SECRET` | The client secret from your identity provider. If you do not use SSO, delete this line. |

   Do not add `INTERNAL_SERVICE_TOKEN`. The chart makes this token and keeps it in its own Secret.

4. Check that no placeholder is left. The command prints nothing when the file is complete:

   ```bash
   grep -nE '<[a-z0-9-]+>' okareo-app-secrets.yaml
   ```

5. Apply the copy:

   ```bash
   kubectl -n "$NS" apply -f okareo-app-secrets.yaml
   ```

2) Prepare runtime values and cross-cluster frontend overlay

```bash
cp examples/okareo-values.example.yaml okareo-values.yaml
```

Update `okareo-values.yaml` with your tenant/runtime values.
In `modelConfig.modelJson`, replace `<AZURE_RESOURCE_NAME>`, `<your-evaluator-deployment-name>`,
`<your-embedding-deployment-name>` and `<your-driver-deployment-name>`.

Then edit `deploy/values/cluster-frontend-hostbased-crosscluster.example.yaml` and replace:

- `<BACKEND_SERVICES_LB_IP>` with backend services LB IP
- `<BACKEND_NATS_LB_IP>` with backend NATS LB IP
- `app.example.com` / `api.example.com` and TLS secret names for your domains

### 2.5) Private network connectivity prerequisite (required for internal-only semitrusted mode)

If backend services/NATS are configured as Azure **internal** LoadBalancers, frontend cluster ingress must be able to reach backend private ILB IPs on ports `8000` and `4222`.

1. Discover AKS-managed VNet identities:

```bash
FRONTEND_RG="<frontend-aks-resource-group>"
FRONTEND_AKS="<frontend-aks-cluster-name>"
BACKEND_RG="<backend-aks-resource-group>"
BACKEND_AKS="<backend-aks-cluster-name>"

FRONTEND_NODE_RG="$(az aks show -g "$FRONTEND_RG" -n "$FRONTEND_AKS" --query nodeResourceGroup -o tsv)"
BACKEND_NODE_RG="$(az aks show -g "$BACKEND_RG" -n "$BACKEND_AKS" --query nodeResourceGroup -o tsv)"

FRONTEND_VNET_ID="$(az network vnet list -g "$FRONTEND_NODE_RG" --query '[0].id' -o tsv)"
BACKEND_VNET_ID="$(az network vnet list -g "$BACKEND_NODE_RG" --query '[0].id' -o tsv)"

FRONTEND_VNET_CIDR="$(az network vnet show --ids "$FRONTEND_VNET_ID" --query 'addressSpace.addressPrefixes[0]' -o tsv)"
BACKEND_VNET_CIDR="$(az network vnet show --ids "$BACKEND_VNET_ID" --query 'addressSpace.addressPrefixes[0]' -o tsv)"

printf "frontend node RG: %s\nbackend node RG: %s\n" "$FRONTEND_NODE_RG" "$BACKEND_NODE_RG"
printf "frontend vnet: %s (%s)\nbackend vnet: %s (%s)\n" "$FRONTEND_VNET_ID" "$FRONTEND_VNET_CIDR" "$BACKEND_VNET_ID" "$BACKEND_VNET_CIDR"
```

2. Ensure address spaces **do not overlap** before peering:

```bash
python3 - <<'PY'
import ipaddress, os, sys
f = ipaddress.ip_network(os.environ['FRONTEND_VNET_CIDR'])
b = ipaddress.ip_network(os.environ['BACKEND_VNET_CIDR'])
print(f"frontend={f} backend={b}")
if f.overlaps(b):
    print("ERROR: VNet CIDRs overlap; VNet peering for private routing will not work.")
    sys.exit(1)
print("OK: non-overlapping CIDRs")
PY
```

3. Create bidirectional VNet peering:

```bash
FRONTEND_VNET_NAME="$(az network vnet show --ids "$FRONTEND_VNET_ID" --query name -o tsv)"
BACKEND_VNET_NAME="$(az network vnet show --ids "$BACKEND_VNET_ID" --query name -o tsv)"

az network vnet peering create \
  --resource-group "$FRONTEND_NODE_RG" \
  --vnet-name "$FRONTEND_VNET_NAME" \
  --name "to-${BACKEND_AKS}" \
  --remote-vnet "$BACKEND_VNET_ID" \
  --allow-vnet-access \
  --allow-forwarded-traffic

az network vnet peering create \
  --resource-group "$BACKEND_NODE_RG" \
  --vnet-name "$BACKEND_VNET_NAME" \
  --name "to-${FRONTEND_AKS}" \
  --remote-vnet "$FRONTEND_VNET_ID" \
  --allow-vnet-access \
  --allow-forwarded-traffic
```

4. Verify peering status is `Connected`:

```bash
az network vnet peering list -g "$FRONTEND_NODE_RG" --vnet-name "$FRONTEND_VNET_NAME" -o table
az network vnet peering list -g "$BACKEND_NODE_RG" --vnet-name "$BACKEND_VNET_NAME" -o table
```

5. If required by NSG policy, allow frontend subnet to backend ILB ports (`8000`,`4222`):

```bash
FRONTEND_SUBNET_ID="$(az network vnet subnet list -g "$FRONTEND_NODE_RG" --vnet-name "$FRONTEND_VNET_NAME" --query '[0].id' -o tsv)"
BACKEND_SUBNET_ID="$(az network vnet subnet list -g "$BACKEND_NODE_RG" --vnet-name "$BACKEND_VNET_NAME" --query '[0].id' -o tsv)"

FRONTEND_SUBNET_PREFIX="$(az network vnet subnet show --ids "$FRONTEND_SUBNET_ID" --query addressPrefix -o tsv)"
BACKEND_SUBNET_NSG_ID="$(az network vnet subnet show --ids "$BACKEND_SUBNET_ID" --query networkSecurityGroup.id -o tsv)"

BACKEND_SUBNET_NSG_NAME="$(basename "$BACKEND_SUBNET_NSG_ID")"

az network nsg rule create \
  --resource-group "$BACKEND_NODE_RG" \
  --nsg-name "$BACKEND_SUBNET_NSG_NAME" \
  --name AllowFrontendToBackendServices8000 \
  --priority 300 \
  --direction Inbound \
  --access Allow \
  --protocol Tcp \
  --source-address-prefixes "$FRONTEND_SUBNET_PREFIX" \
  --destination-port-ranges 8000

az network nsg rule create \
  --resource-group "$BACKEND_NODE_RG" \
  --nsg-name "$BACKEND_SUBNET_NSG_NAME" \
  --name AllowFrontendToBackendNats4222 \
  --priority 301 \
  --direction Inbound \
  --access Allow \
  --protocol Tcp \
  --source-address-prefixes "$FRONTEND_SUBNET_PREFIX" \
  --destination-port-ranges 4222
```

6. Validate private reachability from frontend cluster (after backend ILBs exist):

```bash
BACKEND_SERVICES_PRIVATE_ILB_IP="<BACKEND_SERVICES_PRIVATE_ILB_IP>"
BACKEND_NATS_PRIVATE_ILB_IP="<BACKEND_NATS_PRIVATE_ILB_IP>"

kubectl --context <frontend-kube-context> -n okareo run netcheck-http --image=curlimages/curl:8.8.0 --rm -it --restart=Never -- \
  sh -c "curl -m 10 -sS -o /dev/null -w 'services:%{http_code} %{time_total}\\n' http://${BACKEND_SERVICES_PRIVATE_ILB_IP}:8000/v0/health"

kubectl --context <frontend-kube-context> -n okareo run netcheck-nats --image=nicolaka/netshoot:latest --rm -it --restart=Never -- \
  sh -c "nc -vz -w 5 ${BACKEND_NATS_PRIVATE_ILB_IP} 4222"
```

For internal-only semitrusted mode:

- Use backend **private ILB IPs** for `<BACKEND_SERVICES_LB_IP>` and `<BACKEND_NATS_LB_IP>`.
- Confirm frontend cluster can route to backend private ILB IPs on `8000` and `4222` (VNet peering + NSG rules).

3) Install external dependencies (Redis + NATS) in backend cluster

```bash
helm upgrade --install okareo-redis-ha ./helm/okareo-redis-ha \
  -n "$NS" --create-namespace \
  -f deploy/values/redis-ha-4node.servicepool.example.yaml

helm repo add nats https://nats-io.github.io/k8s/helm/charts/
helm repo update
helm upgrade --install okareo-nats nats/nats \
  -n "$NS" --create-namespace \
  -f deploy/values/nats-4node.servicepool.example.yaml
```

4) Deploy backend services release

```bash
helm upgrade --install okareo-services ./helm/okareo-standalone \
  -n "$NS" --create-namespace \
  -f okareo-values.yaml \
  -f deploy/values/cluster-backend-services.example.yaml \
  --wait --timeout 30m
```

Optional SSO config in `examples/okareo-values.example.yaml`:

- `services.extraEnv`: set `OKAREO_STANDALONE_AUTH_MODE=sso`, `SSO_ISSUER_URL`, `SSO_CLIENT_ID`
- `frontend.extraEnv`: set `OKAREO_STANDALONE_AUTH_MODE=sso`

5) Read backend LoadBalancer IPs for cross-cluster frontend overlay

```bash
# services LoadBalancer IP (for crossClusterApi.endpointIP)
kubectl -n "$NS" get svc \
  -l app.kubernetes.io/instance=okareo-services,app.kubernetes.io/component=services \
  -o wide

# nats LoadBalancer IP (for crossClusterNats.endpointIP)
kubectl -n "$NS" get svc \
  -l app.kubernetes.io/instance=okareo-nats \
  -o wide
```

If `EXTERNAL-IP` is `<pending>`, wait and retry.

For internal-only semitrusted mode on AKS, `EXTERNAL-IP` will be a private IP from your VNet (ILB).

6) Update cross-cluster frontend overlay with these IPs

- Set `crossClusterApi.endpointIP` to the backend services `EXTERNAL-IP`.
- Set `crossClusterNats.endpointIP` to the backend NATS `EXTERNAL-IP`.

7) Switch kubectl context to frontend cluster and deploy cross-cluster frontend release

```bash
kubectl config use-context <frontend-cluster-context>

helm upgrade --install okareo-frontend ./helm/okareo-standalone \
  -n "$NS" --create-namespace \
  -f okareo-values.yaml \
  -f deploy/values/cluster-frontend-hostbased-crosscluster.example.yaml \
  --wait --timeout 20m
```

Optional: ingress-first single release

```bash
helm upgrade --install okareo ./helm/okareo-standalone \
  -n "$NS" --create-namespace \
  -f examples/okareo-values.example.yaml \
  -f examples/nginx-ingress.example.yaml \
  --wait --timeout 20m
```

Notes for ingress overlay:

- `examples/nginx-ingress.example.yaml` sets long-running services ingress upstream timeouts:
  - `nginx.ingress.kubernetes.io/proxy-connect-timeout: "30"`
  - `nginx.ingress.kubernetes.io/proxy-send-timeout: "300"`
  - `nginx.ingress.kubernetes.io/proxy-read-timeout: "7200"`
- On AKS with ingress-nginx, set the controller service annotation
  `service.beta.kubernetes.io/azure-load-balancer-health-probe-request-path: /healthz`
  to avoid Azure LB probing `/` and marking backends unhealthy.
- Custom endpoint TLS verification defaults to enabled.
- For split trust mode, prefer:
  - frontend via `deploy/values/cluster-frontend-hostbased-crosscluster.example.yaml` (ingress + cross-cluster API/NATS upstreams)
  - backend services via `deploy/values/cluster-backend-services.example.yaml` (`services.service.type=LoadBalancer`)
- Dev-only self-signed escape hatch (temporary while migrating to CA-signed certs):
  - set `services.extraEnv`: `OKAREO_CUSTOM_ENDPOINT_SSL_VERIFY=false`
  - optional compat alias: `VERIFY_CUSTOM_ENDPOINT_SSL_CERT=false`

8) Validate

```bash
helm -n "$NS" list
kubectl -n "$NS" get deploy,svc
curl -sS -X POST "https://api.example.com/v0/health"
```

Check that the simulation worker started. Run this against the backend cluster:

```bash
kubectl -n "$NS" logs -l app.kubernetes.io/component=services --tail=-1 \
  | grep "Task listener started" | grep evaluation_jobs
```

The line proves only that the worker started with the simulation queue in its list.
It does not prove that Redis, the runner address or the token work.

Then do the real check:

1. Run a text simulation with one Scenario row.
2. Confirm that the simulation finishes.
3. If it fails, read the failure message on the simulation.
4. If the message does not give the cause, search the backend log:

   ```bash
   kubectl -n "$NS" logs -l app.kubernetes.io/component=services --tail=-1 \
     | grep -E "run_conversation (dispatch attempt|failed)|worker (TestRunException|exception)"
   ```

To override the simulation settings, see [Simulations](./helm/okareo-standalone/README.md#simulations).

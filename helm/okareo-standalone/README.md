# Okareo Standalone Helm Chart

This chart deploys Okareo application components and now supports split-role deployments with component toggles.

For a cloud provider agnostic, step-by-step deployment guide, see:

- `https://okareo.com/docs/standalone/deploy-kubernetes`

## Components and toggles

- `frontend.enabled`
- `services.enabled`
- `redis.enabled`
- `nats.enabled`
- `db.enabled` (optional fallback PostgreSQL)

Default values keep all app components enabled for backward compatibility.

## Recommended architecture

For AKS dual-cluster trust split:

- Frontend cluster: deploy this chart with `frontend.enabled=true` and others disabled.
- Backend cluster: deploy this chart with `services.enabled=true`, `redis.enabled=false`, `nats.enabled=false`.
- Deploy Redis HA and NATS as separate Helm releases:
  - Redis: internal chart `helm/okareo-redis-ha`
  - NATS: official `nats/nats` chart clustered in `servicepool`

Example overlays in this repo:

- `examples/overlay-frontend-only.yaml`
- `examples/overlay-services-only.yaml`
- `examples/redis-ha-4node.servicepool.example.yaml`
- `examples/nats-4node.servicepool.example.yaml`

When using the GitHub Actions workflow for backend deployments, external
Redis HA and NATS installation is enabled by default. Relevant inputs:

- `deploy_external_redis_nats=true`
- `redis_chart_path=helm/okareo-redis-ha`
- `redis_values_path=examples/redis-ha-4node.servicepool.example.yaml`
- `nats_values_path=examples/nats-4node.servicepool.example.yaml`

## External Redis and NATS wiring for services-only mode

When deploying services-only mode with in-chart Redis/NATS disabled:

- Set `redis.external.host` (required if `services.enabled=true` and `redis.enabled=false`)
- Set `redis.external.port` (optional, default `6379`)
- Set `nats.server.url` (required if `services.enabled=true` and `nats.enabled=false`)

For legacy services images that hardcode `nats://nats:4222`, enable the compatibility shim
to create an internal alias service named `nats`:

- `nats.aliasService.enabled=true` (default)
- `nats.aliasService.name=nats`

For small fixed pools (for example 2-node `servicepool`) with strict services anti-affinity,
the chart defaults services rollout strategy to:

- `services.strategy.rollingUpdate.maxSurge=0`
- `services.strategy.rollingUpdate.maxUnavailable=1`

This avoids rollout deadlocks where an extra surge pod cannot be scheduled.

Template guards enforce these requirements.

## Host-based cross-cluster routing (frontend LB)

This chart can route API/NATS traffic through frontend-cluster ingress while backend
workloads stay in a backend cluster.

Use overlay:

- `examples/overlay-frontend-hostbased-crosscluster.yaml`

This enables:

- app host -> in-cluster frontend service
- api host -> cross-cluster API upstream via local Service+Endpoints
- nats TCP mapping (`4222`) via ingress-nginx `tcp-services` config map

Relevant values:

- `crossClusterApi.*`
- `crossClusterNats.*`
- `ingressNginxTcp.*`

## Simulations

Text and web simulations use a queue in Redis. A worker in the backend pod reads each simulation from that queue.
The worker then sends each conversation to the same pod over HTTP.
Phone simulations do not use this queue by default.

The chart sets the backend settings that the worker needs. You do not need to set them.

The chart settings cover text simulations. A web simulation also needs a `perception_model` entry in the
model configuration (a model that reads images) and a browser host. The chart does not set these up.

| Backend env | Chart default | Override |
|---|---|---|
| `EVALUATION_LISTENER_ENABLED` | `true` | `config.evaluationListenerEnabled` |
| `CONVERSATION_RUNNER_URL` | `http://localhost:<services.service.port>` | `services.extraEnv` |
| `INTERNAL_SERVICE_TOKEN` | a random token | `secrets.internalServiceToken` |
| `GCE_METADATA_IP` | `127.0.0.1` | `services.extraEnv` |
| `GCE_METADATA_DETECT_RETRIES` | `1` | `services.extraEnv` |

- The chart keeps the token in its own Secret, `<release-fullname>-internal-service-token`.
  Do not add the token to `secrets.existingSecretName`.
- `helm upgrade` keeps the same token.
- If your tool renders the chart with `helm template`, each render makes a new token.
  Set `secrets.internalServiceToken` to keep one value.
- If `services.extraEnv` sets one of these names, the chart uses your entry and leaves out its own.
  Use this to read the token from your own Secret.
- If the backend uses the proxy, the chart adds `localhost` and `127.0.0.1` to `NO_PROXY` and `no_proxy`.
  If `services.extraEnv` sets one of these two names, the chart leaves out both. Include `localhost` in your list.

### Google Cloud

On a Google Cloud host, the worker can get a Google identity token. The simulation runner refuses that token.
The two `GCE_METADATA_*` settings stop the token lookup. The worker then uses `INTERNAL_SERVICE_TOKEN`.

If the backend must use Google's metadata server, set both names in `services.extraEnv`.
Do not do this on a Google Cloud host that runs text simulations. The runner refuses the worker's calls.

```yaml
services:
  extraEnv:
    - name: GCE_METADATA_IP
      value: "169.254.169.254"
    - name: GCE_METADATA_DETECT_RETRIES
      value: "3"
```

### The Driver model

The Driver needs a model with the `model_id` `default_driver_model`.
Put it in the `driver_models` section of `modelConfig.modelJson`. The default value shows the shape.

### Targets with a credential

If a Target has a credential, the backend needs two more settings. It uses them to encrypt the credential.

- `PROVIDER_SECRET_KEYS`: a JSON object that maps a key version to a key, `{"v1":"<base64 of 32 random bytes>"}`.
- `PROVIDER_SECRET_ACTIVE_KEY_VERSION`: the key version that encrypts new credentials, for example `v1`.

1. Create a Secret with both settings:

   ```bash
   KEY="$(openssl rand -base64 32)"
   kubectl -n okareo create secret generic okareo-target-credential-keys \
     --from-literal=PROVIDER_SECRET_KEYS="{\"v1\":\"${KEY}\"}" \
     --from-literal=PROVIDER_SECRET_ACTIVE_KEY_VERSION=v1
   ```

   You can keep both settings in your app Secret instead, as `examples/okareo-app-secrets.example.yaml` shows.
   Make the key with `openssl rand -base64 32`. In step 3, use the name of your app Secret.

2. Back up the key. Without it, the backend cannot read the saved credentials.
3. Add the Secret to your values file:

   ```yaml
   services:
     extraEnvFrom:
       - secretRef:
           name: okareo-target-credential-keys
   ```

4. Run `helm upgrade` with your values files.

### Check that simulations run

1. Run a text simulation with one Scenario row.
2. Confirm that the simulation finishes.
3. If it fails, read the failure message on the simulation.
4. If the message does not give the cause, search the backend log:

   ```bash
   kubectl -n okareo logs -l app.kubernetes.io/component=services --tail=-1 \
     | grep -E "run_conversation (dispatch attempt|failed)|worker (TestRunException|exception)"
   ```

5. If it stays in progress, check that the worker started:

   ```bash
   kubectl -n okareo logs -l app.kubernetes.io/component=services --tail=-1 \
     | grep "Task listener started" | grep evaluation_jobs
   ```

   The line proves only that the worker started with the simulation queue in its list.
   It does not prove that Redis, the runner address or the token work.

## Upgrade notes

- If a Target has a credential and you upgrade from a backend (services image) older than v0.0.31,
  set the encryption keys before you upgrade. Without them the backend does not start.
  See [Targets with a credential](#targets-with-a-credential).
- A simulation that was started before the upgrade can stay in progress and never finish.
  If it does not finish after the upgrade, start it again.
- The upgrade does not change your values file. If its `modelConfig.modelJson` uses `provider` and `model_name`,
  change it to the new shape. `examples/okareo-values.example.yaml` shows the new shape.
- Names set through `services.extraEnvFrom` do not override the chart's own entries.
  Use `services.extraEnv` to override them.

## SSO configuration (OIDC)

Enable SSO by setting auth mode to `sso` in both services and frontend env.

**Warning: with SSO, delete `"token"` from `config.frontendTenantsJson`.** If the token stays, the app lets in every visitor as an Admin, without SSO.
With SSO, you do not need an airgap token. Use this line in your values file:

```yaml
config:
  frontendTenantsJson: '[{"id":"<TENANT_ID>","name":"<DISPLAY_NAME>"}]'
```

**Required: if the install ran without SSO before, make a new signing key.** See [Make a new signing key for a move to SSO](#make-a-new-signing-key-for-a-move-to-sso).

Services (required for backend SSO flow):

- Use `services.extraEnv` for:
  - `OKAREO_STANDALONE_AUTH_MODE=sso`
  - `SSO_ISSUER_URL=<oidc issuer url>`
  - `SSO_CLIENT_ID=<oidc client id>`
  - `SSO_COOKIE_DOMAIN=<parent domain>`: required when the app and the API have different hostnames. For `app.example.com` and `api.example.com`, use `example.com`. Without it, sign-in does not complete.
  - Optional: `SSO_SCOPES`, `SSO_SESSION_MAX_SEC`, `SSO_ALLOWED_CLAIM`, `SSO_ALLOWED_VALUES`
- Provide `SSO_CLIENT_SECRET` from secret source:
  - `secretKeyRef` mode: set `secrets.ssoClientSecret` (or include `SSO_CLIENT_SECRET` in `secrets.existingSecretName`)
  - `envFile` mode: include `SSO_CLIENT_SECRET` in the mounted env file

Frontend (for browser auth mode):

- Use `frontend.extraEnv` for:
  - `OKAREO_STANDALONE_AUTH_MODE=sso`

Values example:

```yaml
services:
  extraEnv:
    - name: OKAREO_STANDALONE_AUTH_MODE
      value: sso
    - name: SSO_ISSUER_URL
      value: https://<OIDC_ISSUER_URL>
    - name: SSO_CLIENT_ID
      value: <OIDC_CLIENT_ID>
    - name: SSO_COOKIE_DOMAIN
      value: example.com
    - name: SSO_SCOPES
      value: openid email profile

frontend:
  extraEnv:
    - name: OKAREO_STANDALONE_AUTH_MODE
      value: sso
```

### Make a new signing key for a move to SSO

If the install ran without SSO before, these steps are required.
The old airgap token still gives an Admin session without sign-in, also after you delete `"token"` from the values file.
It works until it expires or the signing key changes.

**Warning: a new signing key stops all API tokens and all browser sessions.** Tell your SDK and CI users before you start.

1. Make the new key. Keep your tenant ID.

   ```bash
   export OKAREO_JWT_PRIVATE_KEY="$(openssl genrsa 2048 | openssl base64 -A)"
   ```

2. Put the new key and the client secret in the app Secret before you run `helm upgrade`. Without `SSO_CLIENT_SECRET`, the backend pod does not start.

   **Warning: do not apply the example Secret file again.** It replaces the database password that the install uses now.

   - If you made the Secret, change only these two keys. Use the same shell as in step 1:

     ```bash
     kubectl -n okareo patch secret okareo-app-secrets --type merge \
       -p '{"stringData":{"OKAREO_JWT_PRIVATE_KEY":"'"${OKAREO_JWT_PRIVATE_KEY:?make the new key first}"'","SSO_CLIENT_SECRET":"<SSO_CLIENT_SECRET>"}}'
     ```

     If you make the Secret from a file or a key vault, change the two values there too. If you do not, the next update puts the old key back.
   - If the chart makes the Secret, set `secrets.okareoJwtPrivateKey` and `secrets.ssoClientSecret` in your values file.
   - In `envFile` mode, change the two values in the mounted env file.

3. Run `helm upgrade` with the SSO settings above, for each release that runs the backend or the frontend. The pods restart, because the SSO settings change them.
   If you change the Secret after the upgrade, restart the backend Deployment.
4. Tell each person to clear the browser cookies for the app address. Then sign in with SSO.
5. Make new API tokens in **Settings > API Tokens**. Give them to your SDK and CI users.

For the full steps, see https://docs.okareo.com/standalone/sso#make-a-new-signing-key.

## Enterprise networking and security knobs

The chart supports optional enterprise-focused controls for ingress/header handling,
egress proxying, custom CA trust, and CORS env configuration.

- API ingress paths:
  - `ingress.services.hosts[].paths` publishes `/v0`, `/v1`, `/docs` and `/openapi.json` by default.
  - The default does not publish `/internal`, because only calls inside the cluster need it. The path `/` publishes it.
- Ingress buffer tuning:
  - `ingress.bufferTuning.enabled=true`
  - `ingress.bufferTuning.proxyBufferSize`
  - `ingress.bufferTuning.clientHeaderBufferSize`
  - `ingress.bufferTuning.largeClientHeaderBuffers`
- Frontend edge header buffer env hints:
  - `frontend.edgeHeaderBufferTuning.enabled=true`
  - `frontend.edgeHeaderBufferTuning.clientHeaderBufferSize`
  - `frontend.edgeHeaderBufferTuning.largeClientHeaderBuffers`
- Egress proxy env injection:
  - `proxy.enabled=true`
  - `proxy.httpProxy`, `proxy.httpsProxy`, `proxy.noProxy`
  - `proxy.includeLowercase=true` (also sets `no_proxy` on the frontend; the backend always gets both names)
  - `proxy.components.services`, `proxy.components.frontend`
- Custom CA bundle mount:
  - `customCa.enabled=true`
  - `customCa.secretName` (required)
  - `customCa.secretKey`, `customCa.mountPath`
  - `customCa.setSslCertFileEnv`, `customCa.setNodeExtraCaCertsEnv`
- CORS env values passed to services:
  - `config.security.cors.allowedOrigins`
  - `config.security.cors.allowedOriginsRegex`
  - `config.security.cors.alwaysAllowPathsRegex`

Example:

```yaml
ingress:
  bufferTuning:
    enabled: true

proxy:
  enabled: true
  httpProxy: http://proxy.example:8080
  httpsProxy: http://proxy.example:8080
  noProxy: localhost,.svc,.svc.cluster.local,.cluster.local

customCa:
  enabled: true
  secretName: corp-ca
  secretKey: ca.crt

config:
  security:
    cors:
      allowedOrigins: https://app.example.com
```

## Example: services-only chart deployment

```bash
helm upgrade --install okareo-services helm/okareo-standalone \
  --namespace okareo \
  --create-namespace \
  -f /tmp/okareo-values.yaml \
  -f examples/overlay-services-only.yaml
```

## Example: frontend-only chart deployment

```bash
helm upgrade --install okareo-frontend helm/okareo-standalone \
  --namespace okareo \
  --create-namespace \
  -f /tmp/okareo-values.yaml \
  -f examples/overlay-frontend-only.yaml
```

Your app-runtime values (`/tmp/okareo-values.yaml`) must include:

```yaml
redis:
  external:
    host: okareo-redis-ha-rw
    port: 6379

nats:
  server:
    url: nats://okareo-nats:4222
```

## Node-pool and resource guidance

Recommended defaults are documented in:

- `aks_uniform.plan.md`
- `NODE_POOL_CONFIGURATION.md`

In short:

- `frontendpool`: `2 vCPU / 8 GiB`, autoscaler `min=3`, `max=6`
- `servicepool`: `8 CPU / 32 GB`, autoscaler `min=max=3`
- `services` requests floor: `6000m` CPU and `28000Mi` memory

## Legacy single-cluster usage

If you still need a single-cluster deployment, keep all component toggles enabled and use the chart as before.

# Okareo Helm (Cloud-Agnostic)

This repository is a minimal bundle for deploying Okareo standalone on Kubernetes.

The Kubernetes deployment can be achieved via GitHub Actions or the CLI. Quick starts for both are outlined below.

## Quick Start (Recommended Split Releases)

### Shared prerequisites (applies to both GitHub Actions and CLI)

- Provider cluster prerequisites:
  - Backend cluster has a dedicated node pool/node group for services workloads (with matching labels/taints/tolerations/affinity if used).
  - Frontend cluster has a dedicated node pool/node group for frontend workloads (with matching labels/taints/tolerations/affinity if used).
  - Frontend cluster has an ingress controller installed. `ingress-nginx` is the documented example (guide: https://docs.okareo.com/standalone/deploy-kubernetes#2-ensure-ingress-controller), but other ingress controllers are supported if you adapt ingress class/annotations.
  - TLS is configured for frontend/API ingress. `cert-manager` + `ClusterIssuer` is recommended (guide: https://docs.okareo.com/standalone/tls), but manual/corporate-CA certificate provisioning is also supported.
  - DNS records for `app.<domain>` and `api.<domain>` point to the frontend ingress endpoint (create `A` records for static LB IPs or `CNAME` records for hostname endpoints, then verify resolution before frontend workflow). For temporary non-production testing, you can use IP/path-based routing, but host-based DNS is recommended for production.
- Values files used by these commands (bundled in this repo; review and customize before deploy):
  - `deploy/values/cluster-backend-services.example.yaml`
  - `deploy/values/cluster-frontend-hostbased-crosscluster.example.yaml`
  - `deploy/values/redis-ha-4node.servicepool.example.yaml`
  - `deploy/values/nats-4node.servicepool.example.yaml`
- Runtime values content is prepared for `OKAREO_VALUES_YAML` / `OKAREO_VALUES_YAML_B64`:
  - Start from `examples/okareo-values.example.yaml`.
  - Replace required placeholders (at minimum tenant fields and model configuration placeholders such as `<TENANT_ID>`, `<DISPLAY_NAME>`, `<OKAREO_AIRGAP_TOKEN>`, and the Azure placeholders `<AZURE_RESOURCE_NAME>`, `<your-evaluator-deployment-name>`, `<your-embedding-deployment-name>` and `<your-driver-deployment-name>`).
  - For a new install, you make the tenant ID, the signing key and the airgap token. An install that already runs keeps its tenant ID. It also keeps its signing key, unless you move it to SSO. See [Make the signing key and the airgap token](./deploy_aks.md#make-the-signing-key-and-the-airgap-token).
  - If you move a running install to SSO, a new signing key is required. See [Make a new signing key for a move to SSO](./helm/okareo-standalone/README.md#make-a-new-signing-key-for-a-move-to-sso).
  - Store the finalized file in GitHub Variables as plain YAML (`OKAREO_VALUES_YAML`) or base64 (`OKAREO_VALUES_YAML_B64`).
  - Recommended (base64):
    - `base64 < okareo-values.yaml | tr -d '\n' | gh variable set OKAREO_VALUES_YAML_B64 --repo <org>/<repo>`
  - Alternative (plain YAML):
    - `gh variable set OKAREO_VALUES_YAML --repo <org>/<repo> < okareo-values.yaml`
- Kubernetes app secret requirement:
  - `okareo-app-secrets` must include key `OKAREO_JWT_PRIVATE_KEY` (used by backend services runtime).
- Simulations:
  - The chart sets the backend settings that the simulation worker needs. To override them, see [Simulations](./helm/okareo-standalone/README.md#simulations).
  - The Driver needs the `default_driver_model` entry in `modelConfig.modelJson`.
  - If a Target has a credential, set the [encryption keys](./helm/okareo-standalone/README.md#targets-with-a-credential).
  - After the deploy, run a text simulation with one Scenario row and confirm that it finishes. If it fails, see [the check](./helm/okareo-standalone/README.md#check-that-simulations-run).
- Cross-cluster frontend overlay is configured before frontend run:
  - Set `crossClusterApi.endpointIP` in `deploy/values/cluster-frontend-hostbased-crosscluster.example.yaml` to the backend services LoadBalancer IP.
  - Set `crossClusterNats.endpointIP` in `deploy/values/cluster-frontend-hostbased-crosscluster.example.yaml` to the backend NATS LoadBalancer IP.
  - For internal-only semitrusted mode, these must be **private ILB IPs** (not public IPs).
  - Ensure frontend and backend clusters have private network connectivity (for example VNet peering and NSG rules) so frontend ingress can reach those private IPs on ports `8000` and `4222`.
  - Set ingress hosts/TLS values in that same file for your frontend and API domains.

## Provider deployment guides

- AKS (GitHub Actions + CLI): [`deploy_aks.md`](./deploy_aks.md)
- GCP: Coming soon
- AWS: Coming soon

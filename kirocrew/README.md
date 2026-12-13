# Kiro Crew — homelab

Wraps official OCI chart 0.1.0 (Crew 0.14.0), preserving upstream sandbox, probes, image digest and single-writer deployment. See https://github.com/kirodotdev/KiroCrew/tree/main/deploy/helm/kiro-crew.

## Before ArgoCD sync

- Check ARM64 node allocatable memory and existing workloads. The 2 GiB request / 6 GiB limit is an initial budget, not a validated capacity estimate. Select a node through kiro-crew.nodeSelector if needed.
- Create namespace kirocrew and label it pod-security.kubernetes.io/enforce=restricted. Permit the OCI dependency and destination namespace in ArgoCD.
- Provision a dedicated NAS-backed PV/PVC named `kirocrew-nas-pvc` in namespace `kirocrew`, using the same NAS as the existing `smurkscloud-red-pvc` (Prowler and SonarQube), but scoped to a dedicated `kirocrew` directory/export on that NAS. The chart deliberately does not create a hostpath PVC or guess the NAS endpoint, export, CSI driver, or storage class. Upstream mounts the entire claim at `/home/kirocrew` and does not expose a subPath option; never point it at the shared NAS root. Ensure UID/GID 1000 can write to the dedicated directory, restrict access, and verify filesystem locking, SQLite compatibility (including WAL if used), permissions and restart persistence before enabling schedules. If the NAS filesystem does not support the application's database locking requirements, use NAS-backed block storage with a local filesystem rather than a shared file mount.
- Install the exact upstream Localhost seccomp profile on every eligible node before deployment. Extract the profile from chart 0.1.0 and verify its checksum against the release documentation. Inspect /var/snap/microk8s/current/args/kubelet and actual running kubelet flags to determine the kubelet root; install under its seccomp/profiles/kiro-crew/sandbox.json directory as root, mode 0644. Do not assume /var/lib/kubelet is correct on MicroK8s. Check kernel user namespaces and AppArmor if sandbox execution fails; do not bypass the sandbox or enable the privileged installer.
- Verify CoreDNS labels and CNI NetworkPolicy enforcement. Private IPv4 ranges are denied for HTTPS by default; verify actual cluster and API CIDRs (including IPv6 if enabled). Adjust only for explicitly approved integrations.
- Use scoped GitHub/Jira credentials; never commit credentials or agent state to this public repository.

## Validation

```sh
helm dependency build kirocrew
helm lint kirocrew
helm template kirocrew kirocrew --namespace kirocrew > /tmp/kirocrew-rendered.yaml
```

Review rendered resources and generate the dependency lock before deployment. Configure an ArgoCD Application pointing to path kirocrew in namespace kirocrew, initially manual sync. Repo-server must be able to fetch the OCI dependency; otherwise configure registry access or vendor the verified dependency.

## First start

```sh
kubectl -n kirocrew get deploy,pods,pvc
# Substitute actual deployment name:
kubectl -n kirocrew exec -it deploy/<deployment> -c crew-hub -- kiro-cli login
kubectl -n kirocrew port-forward deploy/<deployment> 5476:5476
# Separate terminal:
kubectl -n kirocrew exec deploy/<deployment> -c crew-hub -- kirocrew token --ttl 2h
```

Open the printed localhost login link privately. No Service, Ingress, Cloudflare tunnel or Wazuh sidecar initially: upstream listener is loopback-only and network policy denies ingress. Run the upstream sandbox test (helm test for Helm-managed installs; explicitly render/run test for ArgoCD) before enabling Bots. Confirm persistence across pod restart.

## Operations

Back up the dedicated NAS PVC securely before upgrades. Disable local schedules before migrating state; reauthenticate on the server and use upstream migration guidance. Check imported security settings because seed values do not overwrite existing config. Begin with a read-only content assurance Bot and manual pilot. Enable schedules only after sandbox, persistence, authentication and resource tests pass. Monitor rollout status and logs. Wazuh, Uptime Kuma and private ingress are follow-up work.

Initial review candidate; live cluster deployment and runtime validation have not been performed.

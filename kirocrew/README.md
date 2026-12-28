# Kiro Crew — homelab

Wraps upstream Kiro Crew chart 0.1.0 (Crew 0.14.0). The upstream chart is **vendored** in `charts/kiro-crew/` with small patches (marked `HOMELAB PATCH`), so ArgoCD does not need OCI registry access. Upstream: https://github.com/kirodotdev/KiroCrew/tree/main/deploy/helm/kiro-crew.

Patches to the vendored chart:

- `bind`: dashboard listen address (upstream fixes it to `127.0.0.1`). Set to `0.0.0.0` so the Service can reach it.
- `corsOrigins`: sets `KIROCREW_CORS_ORIGINS`. The dashboard rejects requests whose Host/origin is not allowed (DNS rebinding protection), so this must match the browser URL.
- `appArmorUnconfined`: runs `crew-hub` with AppArmor `Unconfined`, which the inner sandbox needs on Ubuntu.
- `seccompProfile.installer.nodeDir`: node directory for the seccomp installer, needed because the MicroK8s kubelet root is not `/var/lib/kubelet`.

When upgrading upstream, re-pull the chart into `charts/kiro-crew/` and re-apply these patches, then run `helm dependency update kirocrew`.

## What this chart adds

- `templates/nas-storage.yaml`: `local` PV `kirocrew-nas-pv` and PVC `kirocrew-nas-pvc` (in `default`), pinned to `dsb-pi5-01` and `dsb-pi5-02`, at `/mnt/smurkscloud-red/kirocrew`.
- `templates/service.yaml` and `templates/ingress.yaml`: dashboard at `https://kirocrew.k8s.internal` (class `public`, TLS secret `app-internal-tls`).
- Sandbox on: `Localhost` seccomp profile, installed on the nodes by the chart's installer DaemonSet.

## Before ArgoCD sync

1. **Namespace.** The release deploys into the existing `default` namespace; no `kirocrew` namespace is created. Pod Security baseline and restricted reject the AppArmor `Unconfined` profile the sandbox needs, so `default` must not enforce either. A namespace with no `pod-security.kubernetes.io/enforce` label (the default) allows it. Check:

   ```sh
   kubectl get ns default --show-labels
   ```

   If it has an `enforce` label other than `privileged`, remove or relax it. Do not label `default` more strictly: every workload there is affected. The ArgoCD AppProject must allow the `default` destination, cluster-scoped `PersistentVolume`, and the seccomp installer's extra namespace and DaemonSet.

2. **NAS directory** (on both `dsb-pi5-01` and `dsb-pi5-02`). A `local` PV does not create the directory. Use a dedicated subdirectory; never the shared NAS root, because upstream mounts the whole claim at `/home/kirocrew`.

   ```sh
   sudo mkdir -p /mnt/smurkscloud-red/kirocrew
   sudo chown 1000:1000 /mnt/smurkscloud-red/kirocrew
   ```

   `/mnt/smurkscloud-red` must be the same NAS mount on both nodes, otherwise state diverges when the pod moves. Verify file locking, SQLite compatibility (including WAL), permissions and restart persistence before enabling schedules. If the NAS does not support the database locking, use NAS-backed block storage instead.

3. **Allow user namespaces** (on both nodes). Ubuntu 24.04 sets `kernel.apparmor_restrict_unprivileged_userns=1`, which blocks the sandbox even for an Unconfined container. This loosens user namespaces for every unprivileged process on the node.

   ```sh
   sysctl kernel.apparmor_restrict_unprivileged_userns kernel.unprivileged_userns_clone user.max_user_namespaces
   echo 'kernel.apparmor_restrict_unprivileged_userns=0' | sudo tee /etc/sysctl.d/99-userns.conf
   sudo sysctl --system
   sysctl kernel.apparmor_restrict_unprivileged_userns   # expect 0
   ```

   `kernel.unprivileged_userns_clone` must be 1 and `user.max_user_namespaces` non-zero.

4. **TLS secret and DNS.** `app-internal-tls` must exist in the `default` namespace, and `kirocrew.k8s.internal` must resolve to the ingress.

5. Check ARM64 node allocatable memory. The 5 GiB request / 6 GiB limit is an initial budget, not a validated estimate. Select a node through `kiro-crew.nodeSelector` if needed.

6. Application-level NetworkPolicy is disabled by design for this private homelab. Agents may reach internal services; enforce isolation centrally.

7. Use scoped GitHub/Jira credentials; never commit credentials or agent state to this public repository.

### Seccomp profile

With `seccompProfile.install: true`, the installer DaemonSet writes `sandbox.json` to `/var/snap/microk8s/common/var/lib/kubelet/seccomp/profiles/kiro-crew` on each node. On the first sync the pod can show `CreateContainerError` until the file exists; it retries on its own, or delete the pod. To install by hand instead, set `install: false`, extract `files/kiro-crew-sandbox.json` from the chart, and install it as root, mode 0644, at that path. Do not assume `/var/lib/kubelet` on MicroK8s.

## Validation

```sh
helm dependency update kirocrew
helm lint kirocrew
helm template kirocrew kirocrew --namespace default > /tmp/kirocrew-rendered.yaml
```

Configure an ArgoCD Application pointing at path `kirocrew`, destination namespace `default`, initially manual sync.

## First start

```sh
kubectl -n default get deploy,pods,pvc
kubectl -n default exec -it deploy/kirocrew -c crew-hub -- kiro-cli login
kubectl -n default exec deploy/kirocrew -c crew-hub -- kirocrew doctor
```

`kirocrew doctor` reports which sandbox step fails, if any. Do not set `allowUnsandboxedAgentExec: true` unless you accept agents running with the pod's credentials exposed.

### Generate a dashboard login token

```sh
kubectl -n default exec deploy/kirocrew -c crew-hub -- kirocrew token --ttl 2h
```

The command prints a login link. If it points at `localhost` or `127.0.0.1`, replace that part with `https://kirocrew.k8s.internal`, keeping the token query string, and open it in the browser. Use a longer `--ttl` (for example `24h`) to avoid regenerating often. The token is enforced by the app and cannot be turned off here.

### Port-forward (fallback)

If the ingress or DNS is unavailable, `kubectl -n default port-forward deploy/kirocrew 5476:5476` serves the dashboard at `http://localhost:5476`. `kiro-crew.corsOrigins` already allows that origin. Run it on the machine whose browser you use.

To run it in the background:

```sh
nohup kubectl -n default port-forward deploy/kirocrew 5476:5476 > /tmp/kirocrew-pf.log 2>&1 &
echo $! > /tmp/kirocrew-pf.pid
```

Stop it with `kill $(cat /tmp/kirocrew-pf.pid)`. Check it with `curl -s http://localhost:5476/api/live`.

A plain port-forward drops when the pod restarts (for example after a sync) and does not reconnect. To keep it up across restarts, wrap it in a loop:

```sh
nohup sh -c 'while true; do kubectl -n default port-forward deploy/kirocrew 5476:5476; sleep 2; done' > /tmp/kirocrew-pf.log 2>&1 &
echo $! > /tmp/kirocrew-pf.pid
```

Stop it with `kill $(cat /tmp/kirocrew-pf.pid)`. If a `port-forward` child process is left behind, run `pkill -f "port-forward deploy/kirocrew"`.

## Operations

Back up the dedicated NAS PVC securely before upgrades. Disable local schedules before migrating state; reauthenticate on the server and use upstream migration guidance. Check imported security settings because seed values do not overwrite existing config. Begin with a read-only content assurance Bot and manual pilot. Enable schedules only after sandbox, persistence, authentication and resource tests pass (run the upstream sandbox test with `helm test`, or render and run it explicitly under ArgoCD). Monitor rollout status and logs. Wazuh and Uptime Kuma are follow-up work.

Troubleshooting:

- `cannot load seccomp profile ... no such file`: the installer has not written the profile on that node; check the installer DaemonSet and `seccompProfile.installer.nodeDir`.
- `PVC not found`: check `storage.create` and that the release namespace is `default`.
- Pod rejected at admission (AppArmor): the `default` namespace must not enforce `baseline` or `restricted`.
- Sandbox fails in `kirocrew doctor`: re-check step 3 on the node the pod runs on.
- Dashboard rejects the request (Host/origin): `kiro-crew.corsOrigins` must exactly match the browser origin.

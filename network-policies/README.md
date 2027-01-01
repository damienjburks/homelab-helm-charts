# network-policies

NetworkPolicies for the `default` namespace. Calico enforces them.

| Policy | What it does |
|---|---|
| `default-deny-ingress` | Nothing enters a pod in `default` unless another policy allows it |
| `allow-same-namespace` | Pods in `default` may talk to each other |
| `allow-from-ingress-controller` | The nginx controller in `ingress` may reach any pod in `default` |
| `runner-egress` | CI runner pods (label `actions.github.com/scale-set-name=dsb-k8s`, not the listener) may use DNS and the internet only. The LAN, the pod network, the service network and the API server are blocked |

Not covered: egress of every other pod (open), and the `authentik-postgresql` policy that comes with the Authentik chart (it lets any pod reach port 5432).

## Roll back

`kubectl delete networkpolicy default-deny-ingress allow-same-namespace allow-from-ingress-controller runner-egress -n default`, or delete the Argo CD app `network-policies`.

## Tests run when added (2027-01-01)

- A pod in `observability` cannot reach `uptime-kuma-service` in `default`.
- A plain pod in `default` can.
- A pod labelled as a runner can resolve DNS and reach `github.com:443`. It cannot reach `uptime-kuma-service`, `10.0.0.22:2049` (NFS) or `10.0.0.33:16443` (API).
- Public Authentik and STRIKE, and the internal status and patchwright hosts, still answer. `authentik-server` still reaches Postgres.

## Argo CD app

```bash
kubectl apply -f - <<'YAML'
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: network-policies
  namespace: argocd
spec:
  project: default
  source:
    repoURL: https://github.com/damienjburks/homelab-helm-charts.git
    targetRevision: HEAD
    path: network-policies
  destination:
    server: https://kubernetes.default.svc
    namespace: default
  syncPolicy:
    automated: {}
YAML
```

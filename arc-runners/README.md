# arc-runners

Runner scale set for the `devsecblueprint` org. Pods are ARM64 (Pi nodes).
Deploy `arc-controller` first (namespace `arc-systems`), then this chart
(namespace `arc-runners`).

## Token secret (not stored in git)

Make a classic PAT with `admin:org` scope, then:

```bash
kubectl create namespace arc-runners
kubectl create secret generic arc-github-pat -n arc-runners \
  --from-literal=github_token='<PAT>'
```

Then in workflows: `runs-on: dsb-k8s`.

ArgoCD: use `CreateNamespace=true` and `ServerSideApply=true` (the controller CRDs are large).

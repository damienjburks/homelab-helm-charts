# Patchwright status page — homelab

Read-only status page for Patchwright (scans, remediations, agent activity) at
`https://patchwright.k8s.internal`. Source and image: the Patchwright repository, `status-page/`.

## How it reaches AWS

IAM Roles Anywhere, no IAM user and no access keys:

1. cert-manager issues a client certificate (`CN=patchwright-status-page`, ECDSA P-256, 7 days,
   renewed 3 days before expiry) from the `internal-ca` ClusterIssuer into the Secret
   `<release>-aws-client`.
2. The image's `aws_signing_helper` signs a request with that certificate and receives a
   1-hour session for the read-only role `dsb-patchwright-prod-status-page`. boto3 runs it
   through `credential_process` (ConfigMap `<release>-aws-config`) only when the session is
   about to expire. A renewed certificate is read on the next run, with no restart.
3. Everything is outbound HTTPS to AWS. Nothing reaches into the cluster.

The role, trust anchor and profile are Terraform in the Patchwright repository
(`terraform/core/modules/status_page_access`). The role only reads, and it trusts only a
certificate from this CA with that CN.

## Install

1. **AWS side** (Patchwright repository, `terraform/core`). Put the CA certificate in
   `terraform.tfvars` and apply:

   ```sh
   microk8s kubectl get secret internal-root-ca-secret -n cert-manager \
     -o jsonpath='{.data.tls\.crt}' | base64 -d > internal-ca.pem   # public certificate only
   ```

   ```hcl
   status_page_trust_anchor_certificate = <<-EOT
   -----BEGIN CERTIFICATE-----
   ...
   -----END CERTIFICATE-----
   EOT
   status_page_issuer_common_name = "smurks-internal-root-ca"
   ```

   Then `terraform output status_page_access`.

2. **Values.** `aws.trustAnchorArn`, `aws.profileArn` and `aws.roleArn` come from that
   output, and `image.digest` from the status-page workflow summary (both already set for
   `dsb-patchwright-prod`). ARNs are not secrets. The chart refuses to render without them.

   **Image pull secret.** The GHCR package is private. Create the Secret once, with a GitHub
   token that has only `read:packages` (a fine-grained or classic PAT; never commit it):

   ```sh
   microk8s kubectl create secret docker-registry ghcr-pull -n default \
     --docker-server=ghcr.io --docker-username=<github-user> --docker-password=<token>
   ```

   If the package is made public instead, set `imagePullSecrets: []`.

3. **ArgoCD.** The release must be in `default`, where `app-internal-tls` lives:

   ```yaml
   apiVersion: argoproj.io/v1alpha1
   kind: Application
   metadata:
     name: patchwright-status-page
     namespace: argocd
   spec:
     project: default
     source:
       repoURL: https://github.com/<you>/homelab-helm-charts
       targetRevision: main
       path: patchwright-status-page
     destination:
       server: https://kubernetes.default.svc
       namespace: default
     syncPolicy:
       automated: {prune: true, selfHeal: true}
   ```

4. **DNS.** `patchwright.k8s.internal` must resolve to the ingress, like the other
   `*.k8s.internal` hosts.

## Things to know

- **The trust anchor holds a copy of the CA certificate.** `internal-root-ca` is a 90-day
  certificate that cert-manager renews about every 60 days (current one ends Feb 22 2027).
  After each renewal, refresh `status_page_trust_anchor_certificate` and apply, or sessions
  fail once the stored copy expires. A longer `duration` on the `internal-root-ca` Certificate
  removes most of this chore.
- **The cluster runs without RBAC** (`--authorization-mode=AlwaysAllow`). Any pod with a
  service account token can read any Secret, including this chart's client key and the CA key.
  The AWS role is read-only for that reason, and this pod mounts no token. Enabling RBAC
  (`microk8s enable rbac`) closes the gap for the whole cluster.
- **No sign-in.** Keep it on `k8s.internal`. Before exposing it through cloudflared, put
  Authentik forward-auth in front (nginx `auth-url` / `auth-signin` annotations in
  `ingress.annotations`).
- One replica by design: the page caches AWS reads in memory.

## Check it

```sh
microk8s kubectl get certificate patchwright-status-page-aws-client   # READY True
microk8s kubectl logs deploy/patchwright-status-page
curl -sk https://patchwright.k8s.internal/healthz
```

If the page shows "unavailable" with an AWS error, the usual causes are a trust anchor whose
CA certificate expired or was renewed (step 1), or a CN that does not match
`status_page_certificate_common_name`.

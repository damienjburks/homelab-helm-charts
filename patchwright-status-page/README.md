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

   **Image.** The GHCR package is public, so no pull secret is needed. If it is made private
   again, create a docker-registry Secret with a token that has only `read:packages` and list
   it in `imagePullSecrets`:

   ```sh
   microk8s kubectl create secret docker-registry ghcr-pull -n default \
     --docker-server=ghcr.io --docker-username=<github-user> --docker-password=<token>
   ```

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
  The AWS role is read-only for that reason, apart from `codebuild:StartBuild` on the scanner
  project when the scan trigger is on, and this pod mounts no token. Enabling RBAC
  (`microk8s enable rbac`) closes the gap for the whole cluster.
- **Sign-in** is OpenID Connect with Authentik, enforced by the app (see below). Keep it on
  `k8s.internal` until it is enabled. For `patchwright.burkscloud.xyz`, point the Cloudflare
  tunnel hostname at the ingress-nginx service (same TLS and routing as the internal host); the
  app requires sign-in either way.
- One replica by design: the page caches AWS reads in memory.
- **Scan now** (`scanTrigger`): a button on each target page that starts one scanner build for
  that target, using its existing schedule. Only members of `scanTrigger.groups` see it; each
  group must also be in `auth.allowedGroups`. The role needs the `scan-trigger` policy
  (`status_page_allow_scan_trigger = true` in the Patchwright Terraform). Set
  `scanTrigger.enabled: false` to remove it.
- **Exploitability** stages and verdicts come from `patchwright.exploitabilityTable`. Leave it
  empty and every finding shows `NOT_ASSESSED`.
- **Hourly image refresh.** A CronJob (`nightlyRestart`, on the hour) deletes the pod. The
  Deployment recreates it and, with `image.pullPolicy: Always`, the node pulls the newest image
  for `image.tag` (`latest`). The page is unavailable for the few seconds the pod restarts. The
  job deletes the pod instead of running `rollout restart`, so the Deployment spec does not
  change and ArgoCD `selfHeal` has nothing to revert. It needs a small Role (pods get, list,
  delete in this namespace). Pinning `image.digest` conflicts with this, so the chart refuses
  to render with both. Run it now with
  `kubectl -n default create job --from=cronjob/patchwright-status-page-nightly-restart manual-restart`.

## Check it

```sh
microk8s kubectl get certificate patchwright-status-page-aws-client   # READY True
microk8s kubectl logs deploy/patchwright-status-page
curl -sk https://patchwright.k8s.internal/healthz
```

If the page shows "unavailable" with an AWS error, the usual causes are a trust anchor whose
CA certificate expired or was renewed (step 1), or a CN that does not match
`status_page_certificate_common_name`.

## Sign-in with Authentik

The app signs users in itself with OpenID Connect (authorization code + PKCE). Create these in
Authentik (admin interface), then enable it in the chart.

1. **Group** `patchwright-viewers`. Add everyone who may view the page. This is the only group
   needed: the page is read-only, so there is no admin role.

2. **Provider**: Applications → Providers → Create → *OAuth2/OpenID Provider*
   - Name: `patchwright-status-page`
   - Authorization flow: `default-provider-authorization-implicit-consent`
   - Client type: **Confidential**
   - Redirect URIs, *Strict*, one per host:
     `https://patchwright.k8s.internal/auth/callback` and
     `https://patchwright.burkscloud.xyz/auth/callback`
   - Signing key: **authentik Self-signed Certificate** (RS256). Do not leave it empty, or
     tokens are signed with the client secret instead.
   - Advanced: scopes `openid`, `email`, `profile` (the defaults; `profile` carries the
     `groups` claim). Keep **Include claims in id_token** on.
   - Note the **Client ID** and **Client Secret**.

3. **Application**: Applications → Applications → Create
   - Name: `Patchwright`
   - Slug: **`patchwright-status-page`**. The issuer URL is built from it:
     `https://authentik.burkscloud.xyz/application/o/patchwright-status-page/`
   - Provider: `patchwright-status-page`
   - Launch URL: `https://patchwright.k8s.internal/`

4. **Binding**: on the application, Policy / Group / User Bindings → Bind existing group →
   `patchwright-viewers`. With a binding, Authentik refuses everyone else before the app sees
   them; the app checks the group again on its side.

5. **Secret** in `default` (never in git): the client secret from step 2 and a random session
   key.

   ```sh
   microk8s kubectl create secret generic patchwright-status-page-oidc -n default \
     --from-literal=client-secret='<client secret>' \
     --from-literal=session-secret="$(openssl rand -base64 48)"
   ```

6. **Values**: `auth.enabled: true` and `auth.clientId: <client id>`. Changing the Secret later
   needs a pod restart to take effect.

Check: open `https://patchwright.k8s.internal/` → Authentik login → back on the page with your
name in the sidebar. A user outside `patchwright-viewers` gets "not allowed to view Patchwright".

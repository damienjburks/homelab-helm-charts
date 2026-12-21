# Authentik — homelab

Authentik runs as a plain Helm release (`authentik` in `default`, chart `authentik/authentik`
2026.11.1), not through ArgoCD. Its values hold secrets and are not in git. This folder holds
the parts of its setup that are safe to keep here.

## File storage (`storage.yaml`, `values-storage.yaml`)

Authentik 2026.11 only accepts uploaded files (application icons, flow backgrounds) when `/data`
is a mounted volume. Without one, uploads fail with `500` and
`ImproperlyConfigured: No file management backend configured`.

`/data` is the NAS directory `/mnt/smurkscloud_red/kubernetes/authentik-data`, the same
hostPath-on-NFS pattern as Authentik's Postgres volume, mounted in the server and the worker
(`global.volumes` / `global.volumeMounts`), so both see the same files on any node.

To recreate it:

1. The directory must exist and be owned by uid 1000 (Authentik's user). The NFS export does not
   squash root, so a one-off root pod with the NAS path mounted can `mkdir`/`chown` it.
2. `microk8s kubectl apply -f authentik/storage.yaml`
3. `microk8s helm3 upgrade authentik authentik/authentik --version 2026.11.1 -n default --reuse-values -f authentik/values-storage.yaml`

Keep `-f authentik/values-storage.yaml` on every later upgrade (or rely on `--reuse-values`),
or uploads break again.

## Applications

- **Patchwright status page**: OAuth2/OpenID provider and application
  `patchwright-status-page`, group `patchwright-viewers`. Setup steps are in
  `patchwright-status-page/README.md`.

## Upgrades

Back up the database first. The password is in the file named by `POSTGRES_PASSWORD_FILE`:

```sh
microk8s kubectl exec -n default authentik-postgresql-0 -- sh -c \
  'PGPASSWORD="$(cat "$POSTGRES_PASSWORD_FILE")" pg_dump -h 127.0.0.1 -U "$POSTGRES_USER" \
   -d "$POSTGRES_DATABASE" --no-owner | gzip > /bitnami/postgresql/backups/authentik-before-<version>.sql.gz'
```

Then dry-run, diff against `helm get manifest`, and upgrade with
`--reuse-values -f authentik/values-storage.yaml`.

| Date | From → to | Notes |
|---|---|---|
| 2026-12-21 | 2026.11.0 → 2026.11.1 | Fixes only, no new migrations (809 before and after). Backup: `backups/authentik-before-2026.11.1-20261221T225902Z.sql.gz` in the Postgres volume. |

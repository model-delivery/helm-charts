# Helm charts for Model Delivery

A Helm chart for the [Model Delivery registry](https://github.com/model-delivery/registry),
a self-hosted registry and Hugging Face mirror for AI models and datasets.

The chart is published as an OCI artifact at
`oci://ghcr.io/model-delivery/charts/registry`:

```bash
helm install registry oci://ghcr.io/model-delivery/charts/registry --namespace models --create-namespace
```

Or install from a clone:

```bash
helm install registry ./charts/registry --namespace models --create-namespace
```

The registry prints an admin token to its log the first time it starts:

```bash
kubectl --namespace models logs deployment/registry | grep -A 2 "First start"
```

Where logs are collected, supply the token yourself instead, from a Secret:

```bash
kubectl --namespace models create secret generic registry-admin \
  --from-literal=token="$(openssl rand -hex 24)"
helm install registry oci://ghcr.io/model-delivery/charts/registry --namespace models \
  --set adminToken.existingSecret.name=registry-admin \
  --set registry.requireAdminToken=true
```

The registry's own [README](https://github.com/model-delivery/registry#quick-start)
and [operations guide](https://github.com/model-delivery/registry/blob/main/docs/operations.md)
cover what to do once it runs. Problems with the registry itself belong in
[its issues](https://github.com/model-delivery/registry/issues); problems with
the chart belong here.

## What it installs

- One `Deployment` with one replica and the `Recreate` strategy, a
  `PersistentVolumeClaim` mounted at `/data`, and a `Service`. An `Ingress`
  is optional and off by default.
- **There is no replica count.** The registry keeps a SQLite database and its
  files on one volume and is built to run as a single instance. Two pods on the
  same volume would damage it, and a rolling update would briefly run two. The
  cost is a short outage on every upgrade or restart.
- The pod runs as uid and gid 65532, not as root, with all capabilities
  dropped, no privilege escalation, a read-only root filesystem, the
  `RuntimeDefault` seccomp profile, and `fsGroup: 65532` so the volume is
  writable. The registry writes only under `/data`.
- Liveness, readiness and startup probes use the registry's `GET /healthz`,
  which needs no token.
- By default the volume claim is kept when the release is uninstalled
  (`persistence.retain`), so removing the release does not delete the models.
- Secrets (admin token, upstream token, S3 keys) are never values: you name a
  Secret that already exists and the key in it.

## Values

| Value | Default | What it does |
| --- | --- | --- |
| `image.repository` | `ghcr.io/model-delivery/registry` | Image to run. |
| `image.tag` | `""` | Empty means the chart's `appVersion`. |
| `image.pullPolicy` | `IfNotPresent` | |
| `imagePullSecrets` | `[]` | |
| `nameOverride`, `fullnameOverride` | `""` | |
| `registry.pullThrough` | `false` | Fetch a model from the upstream the first time a client asks for it. |
| `registry.pullThroughAllow` | `[]` | Patterns over `namespace/name` that pull-through may fetch. Empty allows all. |
| `registry.requireAuth` | `false` | Require a token for downloads and the web UI too. |
| `registry.requireAdminToken` | `false` | Refuse to start unless an admin token is supplied, rather than print one. |
| `registry.upstream` | `[]` | Hubs to mirror from, tried in order. Empty means huggingface.co. |
| `registry.syncInterval` | `""` | How often followed repositories are checked, such as `1h`; at least `5m`. Empty means never. |
| `adminToken.existingSecret.name`, `.key` | `""`, `token` | Secret holding the admin token. |
| `upstreamToken.existingSecret.name`, `.key` | `""`, `token` | Secret holding the first upstream's token. |
| `s3.enabled` | `false` | Keep model files in an S3-compatible bucket. The volume still holds the database. |
| `s3.bucket`, `.endpoint`, `.region`, `.prefix` | `""` | The bucket, which must exist, and where it is. |
| `s3.redirect` | `false` | Redirect downloads to signed bucket URLs. |
| `s3.existingSecret.name`, `.accessKeyKey`, `.secretKeyKey` | `""`, `access-key`, `secret-key` | Secret with the S3 keys. Empty name uses the pod's own identity. |
| `extraEnv` | `[]` | Any other `REGISTRY_*` setting, as Kubernetes `env` entries. |
| `persistence.existingClaim` | `""` | Use a claim you already have. |
| `persistence.storageClass` | `""` | Empty is the cluster default; `-` means no class. |
| `persistence.accessModes` | `[ReadWriteOnce]` | |
| `persistence.size` | `10Gi` | |
| `persistence.retain` | `true` | Keep the claim when the release is uninstalled. |
| `persistence.annotations` | `{}` | |
| `service.type`, `service.port`, `service.annotations` | `ClusterIP`, `8080`, `{}` | |
| `ingress.enabled` | `false` | |
| `ingress.className`, `.annotations`, `.hosts`, `.tls` | | As for any chart. Raise the controller's body-size limit; models are large. |
| `resources` | `{}` | Requests and limits; empty by default. |
| `terminationGracePeriodSeconds` | `45` | How long the pod has to stop. The registry needs up to 40 seconds to finish or cancel requests and close its database. |
| `podAnnotations`, `podLabels`, `nodeSelector`, `tolerations`, `affinity` | empty | Passed through. |

`values.schema.json` checks these at install: a misspelled value, a wrong
type, a malformed upstream URL, a bad duration, or `s3.enabled` without a
bucket fails `helm install` instead of being ignored. The schema does not allow
unknown top-level values, so `global:` is not accepted.

Settings with no typed value (backups, size limits, restore on start, a second
upstream's token) go in `extraEnv`; see the registry's operations guide for
the names.

## How it stays current

A scheduled workflow (`schedule.yaml`, hourly, or by hand with an optional
version) asks GitHub for the registry's latest release. When `appVersion` is
behind, it points the chart at that version with `scripts/update.sh`, which
sets `appVersion` and raises the chart's minor version. It then runs the full
checks, including a real install into a kind cluster that pulls the new image,
commits the bump and publishes the chart. It uses the repository's own
`GITHUB_TOKEN` and no other secret. If the image for a release is not yet
published, the install fails and the next hour's run tries again.

A change to the chart itself needs a new `version` in `charts/registry/Chart.yaml`:
a version that is already published is never overwritten.

Pushes to `main` run the checks and publish the chart to
`ghcr.io/model-delivery/charts` when that chart version is not already there.
The scheduled run publishes by itself too, because a push made with
`GITHUB_TOKEN` does not start other workflows.

## Working here

```bash
task check     # lint, render with several value sets and validate against Kubernetes
               # schemas with kubeconform, refuse wrong values, test the bump script
task install   # real install into a throwaway kind cluster (Docker and the network)
task update -- 0.7.0
```

`task check` downloads `kubeconform` and `kind` into `tmp/bin` (checked against
pinned checksums) and needs the network for the Kubernetes schemas, but no
cluster. `task install` makes its own kind cluster with its own kubeconfig in
`tmp/` and deletes it afterwards. It never uses your default kubeconfig.

What the install test checks: the pod rolls out and answers on `/healthz` and
the web UI; the admin token printed on first start still works after the pod is
deleted and recreated, and the new pod prints no second token (the token's
hash lives only in the database on the volume, so this fails if `/data` was
not kept); a token supplied from a Secret is applied, and `registry.requireAuth`
turns away anonymous requests.

Licensed under the Apache License 2.0; see `LICENSE`.

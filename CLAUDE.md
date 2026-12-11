# CLAUDE.md

Context for AI assistants working in this repository.

The Helm chart for the Model Delivery registry
(<https://github.com/model-delivery/registry>), at `charts/registry`. Read
`README.md` first.

- **The registry is one instance.** One replica, `Recreate`, one volume. There
  is no replica value and none is to be added; do not switch to a rolling
  update or a StatefulSet with more than one pod.
- **Settings come from the registry's `internal/cli/serve.go`**, not from
  memory. A new typed value needs the real `REGISTRY_*` name, an entry in
  `values.yaml` with a comment, the schema in `values.schema.json`, the README
  table, and a render check in `scripts/render.sh` if it changes behaviour.
  Anything else goes through `extraEnv`.
- **Secrets are never values.** Take them from an existing Secret by name and
  key. Do not add a template that creates a Secret from plain text.
- **The pod's security context is tested, not assumed.** `scripts/install-test.sh`
  runs it with a read-only root filesystem. If a registry release writes
  outside `/data`, that test fails; fix it there, do not loosen the context
  silently.
- **`scripts/update.sh` sets `appVersion` and bumps the chart's minor
  version.** Run it (`task update -- <version>`); do not edit those two lines
  by hand for a registry release. A change to the chart itself needs a new
  `version` in `Chart.yaml`, because a published version is never overwritten.
- **Nothing is committed by the schedule until it installs.** `schedule.yaml`
  runs `quality.yaml` for the new version (including the kind install), then
  commits the bump and calls `publish.yaml`. `merge.yaml` calls `publish.yaml`
  too. Pushes made with `GITHUB_TOKEN` start no workflows, which is why the
  schedule publishes itself. Use only the repository's own token; do not add
  a secret or a token from another repository.
- **Tools are downloaded, not installed.** `scripts/tools.sh` fetches `kind`
  and `kubeconform` into `tmp/bin` against pinned SHA-256 checksums. When
  moving a pin, take the checksums from the release's own checksum files.
- **Never run `kubectl` or `helm` against the default kubeconfig.** It may
  point at real clusters. `scripts/install-test.sh` uses `tmp/kind.kubeconfig`
  and passes it on every command; keep it that way.
- `task check` must pass before a commit. `task install` is the real check and
  runs in CI; run it too when the templates or the security context change.
- Workflows are named for their trigger (`pull-request.yaml`, `merge.yaml`,
  `schedule.yaml`); the checks live once, in `quality.yaml`. Actions are
  pinned by full commit SHA with a version comment.
- This repository is public. Nothing about private repositories, hosting or
  company setup goes into it.

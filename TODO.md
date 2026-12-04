# TODO

- [ ] Docoument altneratives

## Linux arm64 (aarch64)

Add `linux-aarch64` to the descriptor-only GitHub-release tools: replace hardcoded `amd64`/`x86_64` asset names with
`{platform}` plus `platform_names`, set `platforms='linux-x64 linux-aarch64'` where the publisher ships arm64 builds,
then record with `toolshed discover --into-checkout TOOL`. Candidates: bun, yq, kubectl, helm, kind, clusterctl,
cloud-provider-kind, controller-gen, cosign, crane, golangci-lint, kubebuilder, kustomize, setup-envtest, trivy, go,
mvnd, node16/node22/node24. Already done: claude, async-profiler, gh, kubeconform, shb, vegeta.

Later:
- Tools with discovery hooks: java25, java8, oracle-java25 (per-architecture release queries), codex (target triple).
- Architecture-independent downloads (maven39/310, composer, nvm, h2load source): record the same digest for each
  platform.
- An `ubuntu-24.04-arm` CI job that installs every arm64-recorded tool and runs `toolshed version --verify`;
  discovery on x86_64 verifies arm64 files by checksum but never runs them.

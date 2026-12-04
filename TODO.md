# TODO

- [ ] Docoument altneratives

## Linux arm64 (aarch64)

Every tool records `linux-aarch64` except these two, and the discovery workflow now also runs on `ubuntu-24.04-arm`,
where it smoke-tests that platform's downloads:

- [ ] mvnd: Apache ships `maven-mvnd-{version}-linux-aarch64.tar.gz` (seen for 1.0.6; 1.0.3 and 2.0.0-rc-3 ship
  amd64 only). Use `{platform}` plus `platform_names` in `url`/`root` and set `platforms`.
- [ ] nvm: the archive comes from `git archive`, so it does not depend on the architecture. Record the same digest
  for `linux-aarch64` in `metadata/artifacts/nvm.psv`.

## Kubernetes tools

The README comparison lists these as covered by Homebrew, Nix and aqua but not by Toolshed. All publish GitHub
release binaries or archives, so most fit a descriptor-only `kind=bin` tool; check each publisher's checksums and
signatures during discovery.

- [ ] k9s: terminal UI for clusters
- [ ] kubectx, kubens: switch context and namespace
- [ ] stern: tail logs of several pods
- [ ] krew: kubectl plugin manager
- [ ] argocd: Argo CD CLI
- [ ] flux: Flux CD CLI
- [ ] istioctl: Istio CLI
- [ ] cilium: Cilium CLI
- [ ] kubeseal: Sealed Secrets CLI
- [ ] kyverno: Kyverno policy CLI
- [ ] kube-linter, kubescape: manifest and cluster checks

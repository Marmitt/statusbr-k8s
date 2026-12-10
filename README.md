# StatusBR on Kubernetes

[StatusBR](https://github.com/Marmitt/StatusBR) is a small uptime monitor for Brazilian government websites. This repo runs it on a local Kubernetes cluster (k3s, through k3d), deployed by Argo CD from this repo.

## Why Kubernetes? StatusBR doesn't need it

StatusBR runs live on one AWS server with Docker Compose, and that is the right size for it. This project exists to practise Kubernetes, GitOps and incident response on a real app instead of a toy one. What Kubernetes added compared with Compose, and what it cost, will be written up at the end.

## Status

- [x] **1. Local cluster:** k3s v1.36 through k3d, one server node and one agent node, reachable from localhost only
- [x] **2. The app as manifests:** Postgres (StatefulSet with a persistent volume), web and checker (Deployments), Service, Ingress, probes, requests and limits, network policies
- [x] **3. Argo CD:** watches this repo and keeps the cluster equal to it. A release is a commit; Argo CD notices it within about 6 minutes (it polls GitHub, because nothing in the cluster is reachable from the internet for a webhook) and undoes manual changes in about a second
- [ ] **4.** Ship a broken release on purpose and roll it back
- [ ] **5.** Break things on purpose (DNS, memory, network policy), one postmortem each
- [ ] **6.** Diagram, and what Kubernetes added versus Compose

## Layout

| Path | What it is |
|---|---|
| `cluster/k3d.yaml` | The cluster: version, nodes, ports, registry |
| `apps/statusbr/` | StatusBR as Kubernetes manifests (kustomize) |
| `argocd/` | Argo CD install, the project that limits it, and the app it syncs |
| `scripts/` | Create the cluster, build the images, generate the database passwords |

## Run it

Needs Docker Desktop, [k3d](https://k3d.io) and kubectl. Clone StatusBR next to this repo as `../govwatch`, and check out the commit named in `apps/statusbr/kustomization.yaml` (`newTag`).

```sh
scripts/cluster-up.sh        # local registry + cluster
scripts/build-images.sh      # build StatusBR from Git, push to the local registry
kubectl apply -k argocd/install --server-side --force-conflicts
kubectl apply -f argocd/project-statusbr.yaml -f argocd/app-statusbr.yaml
scripts/create-db-secret.sh  # once Argo CD has created the namespace
open http://localhost:8080
```

## Being a good neighbour

The live StatusBR already checks each government site every 5 minutes. The cluster's checker never adds to that. It checks only two fake sites running inside the cluster, and a network policy blocks it from reaching anything else.

## Security

- Everything listens on 127.0.0.1 only: the Kubernetes API, the web port and the image registry.
- Pod Security "restricted" is enforced on both namespaces, so the cluster refuses pods that run as root or skip the locks below.
- Containers run as non-root with a read-only filesystem, no Linux capabilities, no privilege escalation and the default seccomp filter. App pods get no Kubernetes API token.
- Network policies deny everything by default, then allow only Traefik → web → database ← checker → test sites.
- Database passwords are generated inside the cluster and never stored in Git. Secrets are encrypted in the cluster's datastore.
- The Argo CD project accepts only this repo, one namespace, and a short list of resource kinds: no Secrets and no permissions can come from Git.
- Images are built from `git archive` of a single StatusBR commit and tagged with that commit id, never `latest`.

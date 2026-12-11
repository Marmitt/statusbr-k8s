# StatusBR on Kubernetes

[StatusBR](https://github.com/Marmitt/StatusBR) is a small uptime monitor for Brazilian government websites. This repo runs it on a local Kubernetes cluster (k3s, through k3d), deployed by Argo CD from this repo.

## Why Kubernetes? StatusBR doesn't need it

StatusBR runs live on one AWS server with Docker Compose, and that is the right size for it. This project exists to practise Kubernetes, GitOps and incident response on a real app instead of a toy one. What Kubernetes added compared with Compose, and what it cost, will be written up at the end.

## Status

- [x] **1. Local cluster:** k3s v1.36 through k3d, one server node and one agent node, reachable from localhost only
- [x] **2. The app as manifests:** Postgres (StatefulSet with a persistent volume), web and checker (Deployments), Service, Ingress, probes, requests and limits, network policies
- [x] **3. Argo CD:** watches this repo and keeps the cluster equal to it. A release is a commit; Argo CD notices it within about 6 minutes (it polls GitHub, because nothing in the cluster is reachable from the internet for a webhook) and undoes manual changes in about a second
- [x] **4. Broken releases on purpose, rolled back with `git revert`:** see [Release drills](#release-drills). Automatic rollback (Argo Rollouts canary) is on the later list
- [x] **5. Broken on purpose, one postmortem each:**
  - [Cluster DNS down, every page failed for 8 minutes](docs/postmortems/2026-12-11-dns-down.md)
  - [The database was killed for using too much memory](docs/postmortems/2026-12-11-database-oomkilled.md)
  - [A network policy change cut the website off from its database](docs/postmortems/2026-12-11-network-policy-cut-database.md)
  - Unplanned: [logs and exec failed on one node after a restart](docs/postmortems/2026-12-11-node-addresses-after-restart.md)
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

Tested on 11 Dec: the cluster deleted and rebuilt from this repo, the page loaded again **3 minutes 28 seconds** later (StatusBR's images were already in the local registry; Argo CD's were downloaded again). Everything except the database contents and its passwords comes back from Git.

## Release drills

Three broken releases, shipped on purpose through Git like any other release. A script requested the page every half second during each one, the way a user refreshing it would.

| Drill | The mistake | What users saw | Rollback |
|---|---|---|---|
| 1 | App version typo: an image that does not exist | Nothing: 1057 of 1057 page loads worked. The new pods could not start, and `maxUnavailable: 0` kept the old ones serving. **But the checker stopped for 11 minutes:** it uses `Recreate` so that two checkers never run at once, which also means the old one is gone before the new one starts | `git revert`, healthy 10 s after the push |
| 2 | The web pointed at a database host that does not exist | **Every page failed for 7 minutes** (the time to diagnose and revert), while every pod was Ready and Argo CD showed Synced and Healthy. The health check (`/healthz`) does not touch the database, so the broken pods passed it | `git revert` |
| 2b | The same mistake, after adding a startup probe that loads the real page once | Nothing: 155 of 155 page loads worked. The new pod never became Ready, so it never got traffic | `git revert`, healthy 3 s after the push |

What they showed:

- **Fix Git, not the cluster.** `kubectl rollout undo` lasted one second before Argo CD put the broken version back, because Git still asked for it.
- **Green only means what it checks.** "Synced" means the cluster matches Git, even when Git is wrong. "Healthy" means the probes pass, and a probe only knows what it asks.
- **Where the database check goes matters.** The startup probe checks the database once, when a pod starts. Readiness and liveness stay on `/healthz`: if they touched the database, one slow moment of Postgres would take every web pod out at once.
- Times are with Argo CD told to check Git right away (the Refresh button). Waiting for its poll adds up to about 6 minutes.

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

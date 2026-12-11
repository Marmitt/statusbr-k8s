# StatusBR on Kubernetes

[StatusBR](https://github.com/Marmitt/StatusBR) is a small uptime monitor for Brazilian government websites. This repo runs it on a local Kubernetes cluster (k3s, through k3d), deployed by Argo CD from this repo.

## Why Kubernetes? StatusBR doesn't need it

StatusBR runs live on one AWS server with Docker Compose, and that is the right size for it. This project exists to practise Kubernetes, GitOps and incident response on a real app instead of a toy one. What Kubernetes added, and what it cost, is measured in [Kubernetes versus Compose](#kubernetes-versus-compose).

## How it fits together

```mermaid
flowchart LR
  subgraph mac["Mac: everything on localhost only"]
    browser["Browser<br/>localhost:8080"]
    registry["Image registry<br/>localhost:5001"]
  end
  github["GitHub<br/>this repo"]
  subgraph cluster["k3s cluster through k3d: 1 server node, 1 agent node"]
    traefik["Traefik<br/>ingress"]
    argocd["Argo CD"]
    subgraph ns["namespace statusbr: Pod Security restricted, network deny by default"]
      web["web x2<br/>Deployment"]
      db[("db-0<br/>Postgres StatefulSet<br/>1 Gi volume")]
      checker["checker x1<br/>Deployment, Recreate"]
      sites["test-site-a, test-site-b<br/>fake sites to check"]
    end
  end
  browser --> traefik --> web --> db
  checker --> db
  checker --> sites
  argocd -->|reads apps/statusbr every 3 min| github
  argocd -->|applies it| ns
  registry -.->|StatusBR images| ns
```

Solid arrows inside the namespace are the only connections the network policies allow. Argo CD pulls from GitHub; nothing on the internet can reach the cluster.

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
- [x] **6. This README:** [diagram](#how-it-fits-together), [Kubernetes versus Compose](#kubernetes-versus-compose), [a 5-minute demo](#demo-in-5-minutes)

## Kubernetes versus Compose

The same app, measured both ways: Docker Compose on the live AWS server, Kubernetes here.

**What Kubernetes gave:**

| | Compose (live on AWS) | Kubernetes (this repo) |
|---|---|---|
| A release | GitHub Actions tells the server to run `docker compose up` (push) | A commit; Argo CD applies it (pull) |
| A broken release | Replaces the containers, waits up to 3 minutes for their health checks, and if they fail, **rolls back to the previous commit by itself** and turns the pipeline red. The site is down while that happens | Old pods keep serving until new ones pass their probes: [drill 1](#release-drills) kept 1057 of 1057 page loads working. But Kubernetes does **not** roll back by itself: a bad release just stalls until someone reverts it |
| Rollback | Automatic in the deploy script | `git revert` by hand, live 3 to 10 seconds after the push |
| A change made by hand | Stays until the next deploy | Undone by Argo CD in about a second |
| Network rules | One shared network for all containers | A per-pod allow-list; anything else is refused |
| Rebuild from nothing | Terraform builds a new server, then a deploy | The whole cluster from this repo in 3 min 28 s |

**What it cost:**

| | Compose | Kubernetes |
|---|---|---|
| Config to read and maintain | 116 lines | 737 lines (640 app, 97 Argo CD) |
| RAM for an app that uses about 190 MiB | The app plus Docker | About 2.1 GB: k3s itself, CoreDNS and Traefik, and Argo CD (350 MiB, more than the app) |
| New ways to break | | DNS, node addresses and certificates, network policies ([postmortems](#status)) |
| Dashboards you can trust | Container up = app up, mostly | "Synced" and "Healthy" were green during two outages |

The two release models are mirror images: the live deploy has automatic rollback but a short outage; Kubernetes has no outage but a manual rollback. Getting both needs a canary with automatic analysis (Argo Rollouts), which is on the later list.

**Verdict:** for three containers on one server, Compose is the better tool, and the live StatusBR stays on it. Kubernetes starts to pay for itself with many services, several machines, a team that deploys often, and a need for releases that cannot take the site down.

## Demo in 5 minutes

With the cluster running (see [Run it](#run-it)), each step shows one idea:

```sh
# 1. The app, served through Traefik
open http://localhost:8080

# 2. Self-healing from Git: remove a web pod by hand and watch Argo CD put it back
kubectl -n statusbr scale deployment web --replicas=1
kubectl -n statusbr get pods -l app.kubernetes.io/name=web -w

# 3. The network allow-list: the checker may not reach the internet
kubectl -n statusbr exec deploy/checker -- python -c "import httpx; httpx.get('http://example.com', timeout=3)"
#    -> httpx.ConnectError: [Errno 111] Connection refused

# 4. Pod Security: a pod that wants to run as root is refused before it exists
kubectl -n statusbr run root-test --image=busybox --dry-run=server --overrides='{"spec":{"securityContext":{"runAsUser":0}}}'
#    -> violates PodSecurity "restricted:latest"

# 5. The release history is the Git history: broken releases and their reverts
git log --oneline --grep='broken on purpose' --grep='Revert'

# 6. The Argo CD dashboard (copy the password to the clipboard; it is never printed)
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d | pbcopy
kubectl -n argocd port-forward svc/argocd-server 8443:443   # then https://localhost:8443, user admin
```

## Layout

| Path | What it is |
|---|---|
| `cluster/k3d.yaml` | The cluster: version, nodes, ports, registry |
| `apps/statusbr/` | StatusBR as Kubernetes manifests (kustomize) |
| `argocd/` | Argo CD install, the project that limits it, and the app it syncs |
| `scripts/` | Create the cluster, build the images, generate the database passwords |
| `docs/postmortems/` | One write-up per incident: impact, timeline, cause, action items |

## Run it

Needs Docker Desktop, [k3d](https://k3d.io) and kubectl. Clone StatusBR next to this repo as `../govwatch` (or point `GOVWATCH_DIR` at it), and check out the commit named in `apps/statusbr/kustomization.yaml` (`newTag`).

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

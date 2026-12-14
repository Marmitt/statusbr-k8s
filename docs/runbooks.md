# Runbooks

What to do when an alert fires. Every alert in [`apps/monitoring/files/alerts.yml`](../apps/monitoring/files/alerts.yml) links to its section here.

## Every time, in this order

1. **What do I see?** Check the symptom yourself: the page, `/healthz`, `kubectl get pods`.
2. **What changed?** Argo CD's last sync, `git log -3 --stat`, recent events. Most incidents in this project came from a change.
3. **What do the logs say?** Then read the error itself: *not known* (DNS answered "no such name"), *temporary failure* (DNS did not answer), *refused* (something said no: nothing listening, or a network policy, because k3s rejects blocked connections), *timeout* (nobody answered: a network plugin that drops traffic, or a host that is down).

Restore service first (usually `git revert` and push), investigate after.

Open the dashboards (localhost only):

```bash
kubectl -n monitoring port-forward pod/prometheus-0 9090 9093
# Prometheus: http://localhost:9090/alerts    Alertmanager: http://localhost:9093
```

## StatusPageDown

**Means:** the status page, loaded through Traefik like a visitor would, failed for 1 minute (not HTTP 200, or no StatusBR title).

**First checks:**
1. `curl -s -o /dev/null -w '%{http_code}\n' http://localhost:8080/` and the same for `/healthz`. A 500 on `/` with a 200 on `/healthz` means the website is up but cannot use the database.
2. What changed: `kubectl -n argocd get app statusbr -o jsonpath='{.status.sync.revision}'`, then `git show --stat <revision>`.
3. `kubectl -n statusbr logs deploy/web --tail=50`.

**Seen in:** [release drill 2](../README.md#release-drills) (wrong database host), the [network policy postmortem](postmortems/2026-12-11-network-policy-cut-database.md), the [DNS postmortem](postmortems/2026-12-11-dns-down.md). In all three, every pod was Ready and Argo CD showed Synced and Healthy. This alert is the one that would have caught them.

## ResultsStale

**Means:** no new rows in the `checks` table for about 15 minutes (3 missed checker rounds), or the count could not be read at all. The page may load fine but shows old data.

**First checks:**
1. `kubectl -n statusbr get pods -l app.kubernetes.io/name=checker`: running? restarts? waiting?
2. What changed (as above).
3. `kubectl -n statusbr logs deploy/checker --tail=50` (add `--previous` if it restarted).

If `TargetDown` for `postgres` fires too, the count cannot be read: check `postgres-exporter` and DNS before the checker.

**Seen in:** [release drill 1](../README.md#release-drills) (the checker was gone for 11 minutes and nothing turned red), the [DNS postmortem](postmortems/2026-12-11-dns-down.md).

## ClusterDNSDown

**Means:** CoreDNS did not answer a question about a name that always exists. Nothing in the cluster can find anything by name.

**Expect at the same time:** `StatusPageDown`, `TargetDown` for every target found by name (Alertmanager hides those while this one fires), and `ResultsStale` about 15 minutes later.

**First checks:**
1. `kubectl -n kube-system get deploy coredns` (READY `0/0` means someone scaled it down).
2. `kubectl -n kube-system get pods -l k8s-app=kube-dns`.
3. `kubectl -n kube-system get events --sort-by=.lastTimestamp | tail`.

**Seen in:** the [DNS postmortem](postmortems/2026-12-11-dns-down.md).

## NodeNotReady

**Means:** a node has not reported itself healthy to the control plane for 2 minutes.

**First checks:**
1. `kubectl get nodes -o wide`.
2. `docker ps --filter name=k3d-statusbr` (here a node is a container: is it running?).
3. `kubectl describe node <node>`: the Conditions (memory or disk pressure).

**Seen in:** not yet.

## ContainerOOMKilled

**Means:** a container went over its memory limit and the Linux kernel killed it (exit code 137). Kubernetes restarted it.

**First checks:**
1. `kubectl -n <namespace> describe pod <pod>`: `Last State: Terminated, Reason: OOMKilled`.
2. `kubectl -n <namespace> logs <pod> -c <container> --previous`: what was it doing?
3. A one-off (one big query) or a leak (memory climbing for hours)? A leak needs memory graphs per container, which is on the later list.

**Seen in:** the [database OOM postmortem](postmortems/2026-12-11-database-oomkilled.md).

## PodCannotStart

**Means:** a container is waiting for something that will not fix itself.

- `ErrImagePull` / `ImagePullBackOff`: the image or tag does not exist, or the registry cannot be reached. Compare the tag in `apps/statusbr/kustomization.yaml` with `curl -s http://localhost:5001/v2/statusbr-app/tags/list`.
- `CreateContainerConfigError`: a Secret or ConfigMap key is missing. `kubectl describe pod` names it.

**First checks:** `kubectl -n <namespace> describe pod <pod>` (the Events at the bottom), then what changed.

**Seen in:** [release drill 1](../README.md#release-drills) (a typo in the app version).

## PodRestartingOften

**Means:** 3 or more restarts in 15 minutes: the program keeps crashing, or its liveness probe keeps failing.

**First checks:**
1. `kubectl -n <namespace> logs <pod> -c <container> --previous`: the crash itself.
2. `kubectl -n <namespace> describe pod <pod>`: the exit code, and probe failures in the Events.

**Seen in:** the checker's first start (it started before the database; fixed with the `wait-for-db` init container).

## TargetDown

**Means:** Prometheus has not been able to read a target for 2 minutes, so one of the alerts above may be blind.

**First checks:** http://localhost:9090/targets shows the error. `no such host` means DNS; `connection refused` means the pod is down or a network policy rejects the connection (k3s rejects, see the [network policy postmortem](postmortems/2026-12-11-network-policy-cut-database.md)); `context deadline exceeded` means nothing answered.

Hidden while `ClusterDNSDown` fires (the same outage, seen from another side).

## What these alerts cannot see

- **The whole cluster down.** Prometheus runs inside it, so it goes down too and nobody is told. The usual fix is a "dead man's switch": an alert that always fires, sent to a service outside the cluster that raises the alarm when it stops arriving. On the later list.
- **Nobody is notified.** Alerts stay on this Mac (http://localhost:9093). Sending them to email or a chat needs a Secret and a way out to the internet. On the later list.
- **Slow memory leaks.** No memory graphs per container yet (cAdvisor or Grafana). On the later list.

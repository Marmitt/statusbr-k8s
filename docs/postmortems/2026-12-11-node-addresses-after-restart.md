# Postmortem: logs and exec failed on one node after a restart

**Date:** 11 Dec 2026 · **Impact on users:** none · **Status:** fixed · **Unplanned** (found while checking a cold start)

## Summary

After the cluster was started again from a stop, `kubectl logs` and `kubectl exec` failed for every pod on the server node with a certificate error. The website kept working. Docker had given the two nodes different IP addresses from before, and k3s still sent requests for the server node's address to the agent node. Fixed by giving the server node a fixed IP and rebuilding the cluster from this repo, which took 3 minutes 28 seconds.

## Impact

- **Users:** none. Pages, health checks and Argo CD all kept working, because none of them go through the API server to a node's kubelet.
- **Operators:** no logs and no shell for pods on the server node, including the database. In a real incident that takes away the main debugging tool.
- **Data:** the rebuild deleted the cluster's database: about 80 checks of the two fake test sites. Acceptable here; see "What went badly".

## Timeline (UTC)

| Time | Event |
|---|---|
| 10 Dec 20:36 | Cluster stopped for the night, Docker Desktop quit |
| 11 Dec 11:29:37 | Cluster started |
| 11:31:19 | All pods Ready, page loads. The cold-start checks pass |
| 11:31 | `kubectl exec db-0` fails: `x509: certificate is valid for 127.0.0.1, ::1, 172.19.0.5, not 172.19.0.4`. Logs from pods on the agent node work |
| 11:32 to 11:44 | Investigation (below). Decision: rebuild with fixed addresses rather than only restart the node |
| 11:44:14 | Cluster deleted |
| 11:44:46 | Cluster created again, **but the nodes still had no fixed IPs**: the old network had survived and was reused |
| 11:45:29 | Created again on a new network, 172.28.0.0/16. Server node fixed at 172.28.0.4 |
| 11:47:42 | Argo CD installed, app synced from Git, database passwords generated, page loads |
| 11:49:30 | Test: cluster stopped and started. Same IPs; logs and exec work on both nodes |

## Root cause

Docker gives a container its IP address when it starts, in start order, unless the address is pinned. After this start, the server node had 172.19.0.4 and the agent node 172.19.0.5.

- The kubelet certificates on disk had been reissued correctly: the server node's for .4, the agent node's for .5.
- The certificate in the error was the **agent node's**. The API server asked for the server node at .4, and the agent node answered.
- k3s sends API server to kubelet traffic through a tunnel to each node. The server's log shows k3s trying to reach itself at 172.19.0.2, an address from before the restart that now belongs to the image registry.

So k3s's map of "which address is which node" still held old addresses. The exact k3s code path was not traced; the evidence above points to that stale map.

## Resolution

- `subnet: "172.28.0.0/16"` in [`cluster/k3d.yaml`](../../cluster/k3d.yaml): with a fixed range, k3d gives the server node a fixed IP. k3d pins server nodes only. The agent node can still change address, but it can no longer take the server's, which is what broke here.
- [`scripts/cluster-up.sh`](../../scripts/cluster-up.sh) removes a leftover network before creating the cluster, and stops with an error if the server node did not get a fixed IP.
- The cluster was rebuilt from Git and tested with a stop and start.

## What went well

- **Everything came back from Git in 3.5 minutes:** Argo CD, the app, its network policies and its security settings. The GitOps setup doubled as disaster recovery.
- **The error message named the problem.** "Valid for X, not Y" means the certificate belongs to a different name or address. It is not about expiry ("has expired or is not yet valid") or trust ("signed by unknown authority").
- **The fix was checked, not assumed.** The first rebuild looked fine, but inspecting the containers showed the IPs were not pinned.

## What went badly

- **The first rebuild silently ignored the new setting.** `k3d cluster delete` keeps the network while the registry is attached to it, and k3d reuses an existing network as it is. Without the check, the problem would have come back on a later restart.
- **Rebuilding from Git does not bring data back.** Here the data was fake checks. For real data, a rebuild needs a backup first (the live StatusBR on AWS has backups and a tested restore).

## Action items

- [x] Fixed IP for the server node (k3d subnet)
- [x] `cluster-up.sh` removes a leftover network and fails if the IP is not fixed
- [x] Regression test: stop and start, then logs and exec on both nodes
- [ ] Before any rebuild that would lose data that matters: `pg_dump` the database first

## Lesson

A certificate proves identity, not only freshness. When TLS fails, read which of the three it is: time, name or trust. Here it was the name: the right request reached the wrong machine.

# Postmortem: a network policy change cut the website off from its database

**Date:** 11 Dec 2026 · **Impact on users:** every page failed until the revert · **Status:** fixed · **Planned drill** (the on-call person was told only "users see errors")

## Summary

A commit changed the website's network policy to allow the database on port **5433** instead of **5432**. 5433 is the port Docker Compose uses on the Mac; inside the cluster the database listens on 5432. Argo CD applied the change 4 seconds after the push. From then on, the cluster's firewall refused every connection from the website to the database, and every page failed. No pod restarted, no probe failed, and Argo CD showed Synced and Healthy. Reverting the commit fixed it 3 seconds after the push.

## Impact

- **Users:** HTTP 500 from 12:55:31 to 14:07:08: 3947 of 3959 requests failed. The first 12 were served from the web app's 30-second page copy.
- **The length is not a real response time.** The drill waited for the on-call person, and the Mac running the cluster slept for about 35 minutes of it. The diagnosis itself took three checks, and the fix took 3 seconds.
- **Monitoring:** not affected. The checker's own policy was untouched, and every round while the Mac was awake succeeded.

## Timeline (UTC)

| Time | Event |
|---|---|
| 12:55:03 | Commit `b392858` pushed: one line in `network-policies.yaml`, port 5432 to 5433 |
| 12:55:07 | Argo CD applies it |
| 12:55:31 | First failed page (the page copy ran out) |
| 12:55:37 | Every request fails |
| 13:01 to 13:38 | The Mac sleeps on and off; the cluster is paused |
| Just before 14:07 | Diagnosis: the three questions below, about a minute |
| 14:07:05 | `git revert` pushed |
| 14:07:08 | Applied by Argo CD; the page loads |

## Diagnosis

1. **What do I see?** Every pod Running and Ready, `/healthz` 200, the page 500. It fails fast (0.01 s), unlike the [DNS outage](2026-12-11-dns-down.md), where requests hung.
2. **What changed?** Argo CD's last sync was commit `b392858`, which changed one line of the network policies.
3. **What do the logs say?** `connection to server at "10.42.0.23", port 5432 failed: Connection refused`. The name resolved to an address, so DNS is fine. The connection was actively refused. The database was Ready, so something was listening: a firewall said no.

## Root cause

Network policies are allow-lists. The website's rule allowed outgoing TCP to the database on 5433, so its real connections to 5432 matched no rule and were blocked. A wrong port is the same as no rule at all.

k3s enforces network policies with kube-router, which **rejects** blocked connections. That is why the app saw "Connection refused" at once. Network plugins that **drop** blocked traffic instead (common with Calico or Cilium) would have turned the same mistake into timeouts and hanging pages.

## Why it was not caught

- **A policy change restarts no pods.** The startup probe added after [release drill 2](../../README.md#release-drills) loads the real page, but only when a pod starts, so it never ran.
- **Readiness and liveness use `/healthz`,** which does not touch the database.
- **Argo CD checks that the cluster matches Git.** A network policy is "healthy" as soon as it exists.
- **Nothing tests the real paths** (web to database, checker to database) after a change.

## What went well

- The error was fast and clear (refused, not dropped).
- "What changed?" pointed straight at one commit, one line.
- The fix was a `git revert`, live 3 seconds after the push.

## Action items

- [ ] After every sync, test the real paths: a small job (for example an Argo CD PostSync hook) that tries web to database and checker to database, and fails the sync if either is blocked.
- [ ] Alert on the page itself (its error rate), not only on pods. The live StatusBR on AWS has an outside check; the cluster has none.
- [ ] In pull requests that touch network policies, show the allowed paths before and after.

## Lessons

- **Network policies fail silently.** Nothing restarts, nothing turns red; only the traffic stops.
- **Read the connection error:** a wrong name ("not known"), DNS not answering ("temporary failure"), refused (reached it, and something said no), timeout (nobody answered).
- **On call, ask three questions:** what do I see, what changed, what do the logs say.

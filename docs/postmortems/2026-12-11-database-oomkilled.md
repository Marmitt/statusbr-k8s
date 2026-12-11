# Postmortem: the database was killed for using too much memory

**Date:** 11 Dec 2026 · **Impact on users:** none · **Status:** cause known, prevention open · **Planned drill** (the on-call person was told only "the database restarted")

## Summary

A one-off report query on the live database was given 2 GB of sort memory. Postgres used it, went past the container's 512 MiB memory limit, and the Linux kernel killed the container (OOMKilled, exit code 137). Kubernetes restarted it, and Postgres recovered from its journal. The database was down for 4 seconds; no user noticed and no data was lost. Nothing in the cluster recorded which query caused it.

## Impact

- **Users:** none. 500 of 500 page loads worked. The web app keeps a 30-second copy of the page, which covered the 4-second restart.
- **Database:** down 12:39:57 to 12:40:01. No data lost: Postgres replayed its write-ahead log on start.
- **Monitoring:** no checker round missed.

## Timeline (UTC)

| Time | Event |
|---|---|
| 12:39:48 | A report query runs on the live database with `work_mem = 2GB`: sort 30 million rows in memory (the drill) |
| 12:39:57 | The container goes past 512 MiB. The kernel kills it: OOMKilled, exit code 137 |
| 12:39:58 | Kubernetes starts a new container. Postgres: "not properly shut down; automatic recovery in progress", then "ready to accept connections" |
| 12:40:01 | Readiness probe passes, database back in service |
| After | Alert: restart count 1 to 2. Diagnosis below |

## Diagnosis

1. **Current logs** (`kubectl logs db-0`): "database system was interrupted ... not properly shut down". So the old database died suddenly, not in a normal stop. The new container cannot know why.
2. **Pod history** (`kubectl describe pod db-0`): `Last State: Terminated, Reason: OOMKilled, Exit Code: 137`, memory limit `512Mi`. Exit code 137 = 128 + 9, killed by signal 9.
3. **Previous logs** (`kubectl logs db-0 --previous`): only routine checkpoints. Postgres was killed before it could log anything.
4. **What used the memory:** not findable in this cluster. Normal use is about 24 MiB. The cause is known only because the drill's author ran the query.

## Root cause

`work_mem` tells Postgres how much memory one sort may use before it spills to disk. With the default (4 MB) the same report would have sorted on disk: slower, but safe. At 2 GB, Postgres tried to sort in memory. Postgres does not know about the container's limit, so it allocated past 512 MiB and was killed.

Any database user can raise `work_mem` for their own session. Postgres has no permission that forbids it, so this cannot be locked down with roles alone.

## What the memory limit did

It worked as designed. Without a limit, the query would have taken memory from the whole node (Docker Desktop's 3.8 GB VM, shared with the website, Argo CD and Kubernetes itself), and the kernel would have killed whatever it chose, possibly the control plane. The limit turned "the node runs out of memory" into "one container restarts in 4 seconds".

## What went badly

- **No trace of the query.** The kill was too fast for Postgres to log it, `kubectl exec` is not recorded (no API audit log), and the metrics server keeps no history. A real incident like this would stay unexplained and could repeat.
- **No alert.** Only the restart count changed. A self-healing restart is easy to miss, and the next one might come at a worse moment (if the page copy is out of date, users see errors).

## Action items

- [ ] Alert on any OOMKilled container, and on any restart of the database.
- [ ] Keep a memory history (for example Prometheus), so a climb to the limit is visible afterwards.
- [ ] Run reports and one-off queries on a copy of the database, never the live one, and never with a raised `work_mem`.
- [ ] Turn on the API server audit log, so `kubectl exec` into the database is recorded (also an action item from the [DNS postmortem](2026-12-11-dns-down.md)).

## Lessons

- **OOMKilled + exit code 137** means the container went over its memory limit.
- **Memory and CPU limits act differently.** Over the CPU limit, a container is slowed down (throttled). Over the memory limit, it is killed, because memory cannot be taken back gradually.
- **Requests and limits are different numbers.** The request (256 MiB here) is what the scheduler reserves on a node; the limit (512 MiB) is where the kill happens.
- **A restart that fixes itself still needs a cause.** Self-healing removes the symptom, not the reason.

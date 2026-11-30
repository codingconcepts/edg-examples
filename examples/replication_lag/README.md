# Read-Your-Write Lag

How long after a write lands on one database can you read it back from
another? Write to the primary, poll the replica until the row appears,
record the gap.

## Workload

CockroachDB and Postgres

```sh
docker compose -f infra/compose_crdb.yml up -d
docker exec -it node1 cockroach init --insecure

docker compose -f infra/compose_postgres_replicated.yml up -d
until psql "postgres://root:password@localhost:5433/defaultdb" -c "SELECT 1" &>/dev/null; do sleep 1; done
```

The Postgres file brings up a primary on 5432 and a streaming hot
standby on 5433. The standby clones the primary with `pg_basebackup`
on first boot, then follows it over a replication slot.

### Run against CockroachDB

```sh
export PRIMARY_URL="postgres://root@localhost:26257/defaultdb?sslmode=disable"
export REPLICA_URL="postgres://root@localhost:26257/defaultdb?sslmode=disable"

edg all --config examples/replication_lag/crdb.edg --tui --pause
```

### Run against Postgres

```sh
export PRIMARY_URL="postgres://root:password@localhost:5432/defaultdb?sslmode=disable"
export REPLICA_URL="postgres://root:password@localhost:5433/defaultdb?sslmode=disable"

edg all --config examples/replication_lag/postgres.edg --tui --pause
```

[`postgres.edg`](postgres.edg) differs from `crdb.edg` in three places. Two are dialect:

- the standby is **read-only**, so `up` creates the tables on the primary alone and a `before:` group waits for them to replicate. `crdb.edg` creates them on both sides
- Postgres has no `DELETE ... LIMIT`, so the sweep picks its batch with a subquery

The third is the point of the run: **it varies the write volume underneath the probe.**

### Lag is a cliff, not a slope

A probe on its own measures almost nothing. An idle standby on loopback is caught up before the first poll lands, so what comes back is one poll interval, not replication. Lag is a function of how much WAL the standby has to replay, so the load *is* the experiment.

Three stages hold the probe identical - 4 workers, 20 qps - and change only the writers beside it. `stages(isolate: true)` gives each its own namespace so the three figures stay apart instead of averaging into one row:

```
STATS                   VALUE
idle.probe.lag.record   lag_ms  p99=7ms    p95=7ms   max=16ms   n=600
light.probe.lag.record  lag_ms  p99=18ms   p95=12ms  max=46ms   n=600
heavy.probe.lag.record  lag_ms  p99=133ms  p95=31ms  max=172ms  n=600
```

The display reports `p99` because a mean hides the case you care about, and because `p99` is what the `expect` block gates on - the table and the gates then read the same figure rather than leaving you to infer one from the other.

The shape is the finding. Below the standby's replay ceiling the lag barely moves: `idle` and `light` are 11ms apart at the p99, and even `light`'s p95 is still sitting on the poll interval. Past the ceiling the number doesn't rise to a higher constant, it *climbs*, because a backlog filling faster than it drains grows for as long as the stage lasts. On this machine the ceiling is around 20 MB/s and `heavy` is deliberately parked just past it.

Note how far `p99` and `p95` separate as the load goes up - 7 vs 7, then 18 vs 12, then 133 vs 31. The tail moves long before the body does, which is the practical warning sign: a standby about to fall behind looks fine on average right up until it doesn't.

Three details worth knowing:

- **The filler table carries three secondary indexes on random UUIDs.** What costs a standby is pages touched, not bytes shipped - a single process replays the WAL serially. Without the indexes the same machine replays ~100 MB/s and the demo would have to write gigabytes to make it stumble.
- **`n` is the tell.** All three stages here recorded 600 observations, exactly 20 qps x 30s. When a stage genuinely saturates, `n` collapses - an iteration that waits a second for its row is an iteration the lane isn't starting another in. A falling `n` is the lane blocking, and it's the first sign a stage has gone over the edge rather than up to it.
- **`heavy` is marginal by design, so it varies.** Across runs on the same machine its p99 lands anywhere from ~110ms to, when it tips over, several seconds with `n` in the low hundreds. That's the cliff being a cliff. The gate is written as `heavy… > light…` rather than against a fixed number for exactly this reason: the ordering is the reproducible claim, the magnitude isn't.

### Measure on `record`, not on `poll`

The lag is recorded by a third group query rather than by the poll itself:

```edg
poll(target: replica, type: query, until: affected() > 0, until_timeout: 30s, wait: 5ms) `SELECT id FROM ryw_probe WHERE id = $1` (ref_same('write').id)
record(target: replica, type: query, print: { key: 'lag_ms', value: elapsed('write') }) `SELECT 1`
```

A print on `poll` fires **on every pass of its `until` loop**, not once when the row turns up. That's invisible while the lag is smaller than one poll interval, which is why the original single-stage config looked fine - every write resolved on its first poll, so samples and writes were 1:1. Under load it falls apart: a write that takes 300ms to arrive contributes ~60 samples spread across 0-300ms instead of one sample of 300. The mean reads about half the true lag, and the slowest writes, which generate the most samples, swamp the distribution.

Measured on `record`, one write contributes exactly one observation. `print` rather than `post_print` because `print` evaluates *before* the statement runs, keeping the recording SELECT's own round trip out of the number.

This also corrects the floor. The old config reported a sub-millisecond minimum; that was the first, *failed* poll being sampled. The real floor is ~5.7ms - the `wait: 5ms` poll interval plus a round trip - and no configuration measures a lag shorter than how often it looks.

### Teardown

```sh
docker compose -f infra/compose_crdb.yml down
docker compose -f infra/compose_postgres_replicated.yml down -v
```

## Why a pipeline

Two `target` blocks normally mean a *comparison*: two independent streams of the same workload, run side by side so you can read one database's numbers against the other's. The two never meet, so a comparison can't measure anything *between* them.

A query carrying `target:` asks for the other thing - one stream whose statements each go where they name:

```edg
write(target: primary, type: query) `INSERT INTO ryw_probe (id) VALUES ($1) RETURNING id` (uuid_v4())
poll(target: replica,  type: query, until: affected() > 0) `SELECT id FROM ryw_probe WHERE id = $1` (ref_same('write').id)
```

One `target:` anywhere makes the whole config a pipeline. There is no flag: a config that needs to write to one database and read from another has said so by naming them.

## The three pieces

**`target:`** routes each statement. Each target brings its own driver and dialect, so the two sides needn't be the same kind of database.

**`until` with `until_timeout`** is the poll loop. `until: affected() > 0` repeats the SELECT until it comes back with something; the group then moves on. `until_timeout: 30s` is what makes the measurement honest - without it a row that never replicates holds the lane for the rest of the stage, and nothing distinguishes a slow success from one that never arrived. The give-up is recorded as an **error on `poll`'s own row**, so `ERRORS` counts the misses and the latency figures cover only the polls that found something.

**`elapsed('write')`** is the lag. It measures from where the named group query *finished*, not from where the group started, so the primary's own commit latency stays out of the replica's number.

## Reading the output

```
STATS     VALUE
lag.poll  lag_ms  min=20.90  avg=21.95  max=22.84  n=69
```

`post_print` goes on `poll` rather than on the `lag` call site - a call site naming a group has no statement of its own to report against.

This is safe only while the lag is smaller than one poll interval, so that every write resolves on its first poll. Once it isn't, a print on `poll` samples the waiting rather than the lag - see [Measure on `record`, not on `poll`](#measure-on-record-not-on-poll).

## The tail

A mean lag hides the case you care about. A keyed print keeps its numeric values in a ring of the last `--metrics-samples` (default 10000) observations, so the percentiles are real ones rather than a summary of running totals.

Read them on the display with `agg`:

```edg
post_print: { key: 'lag_ms', value: elapsed('write'), agg: 'p99=' + string(int(p99)) }
```

or gate the run on them, which is what this config does:

```edg
expect {
  replica_keeps_up  probe.lag.poll.lag_ms.p99 < 500
}
```

`probe.lag.poll.lag_ms.p99` is the percentile of what the probe measured. `probe.lag.poll.p99` is how long one poll took - a different thing, and usually a small one. The `probe.` prefix is the stage's lane name; drop it for a config whose stages have no groups.

A `window` on the aggregation doesn't move the percentiles: the window is measured in seconds and the sample ring in samples.

## Two caveats

**The poll interval is the resolution floor.** `wait: 5ms` means reported lag is the true lag plus up to one interval and a round trip. Shorten it for precision, at a cost.

**The probe is load.** Four workers at 20 qps hammering the replica with point lookups is itself traffic on the thing being measured. A probe precise enough to matter is big enough to perturb.

Both are the same shape as the caveats edg already documents for its downtime prober, and for the same reason: anything measuring a database from outside has to touch it.

## Pointing it somewhere real

The config names roles, not addresses, so the same file measures:

- a CockroachDB follower against its leaseholder
- two regions of one cluster
- either side of a CDC pipeline or a dual-write migration
- a Postgres primary and its streaming standby

Swap the two URLs. For different databases on each side, give each target its own `driver` - placeholders are rewritten per target, so `?` on one side and `$1` on the other is fine.

## Related

- [`targets/`](../targets) - the comparison mode this one departs from
- [`run_until/`](../run_until) - `until` as a drain loop, where it ends
  a lane rather than repeating a query

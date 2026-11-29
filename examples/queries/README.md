# Queries

A before/after index test against **one** table, in **one** config, in **one** run.

A `queries` block declares a named group of queries. A stage names it with `before`, and the group runs once at that stage's boundary - after the previous stage's workers have exited, before this stage's start. `stages(isolate: true)` then gives each stage its own stats namespace, so the same query measured either side of the change is two rows rather than one average across it.

```
QUERY         COUNT   ERRORS  p90    p95    p99     QPS
after.lookup  412033  0       0.9ms  1.1ms  1.8ms   3433.6
before.lookup  51194  0       4.2ms  7.7ms  22.4ms   426.6
```

```edg
expect {
  index_helps  after.lookup.p99 < before.lookup.p99 / 2
}
```

## Settling after the change

`CREATE INDEX` returns long before its effect has landed: the backfill carries on in the background, nothing has re-planned, and the new index's pages are cold. A stage that starts measuring on the query's return spends its first seconds measuring the change arriving.

`settle: 30s` discards that window. The `after` stage runs load for 1m30s and reports the last 1m of it - load throughout, because traffic is what warms a cache, and traffic you don't count is what keeps the warming out of the p99. `settle` is additive, so `duration: 1m` still means a minute of measurement.

## Why not two tables?

[`examples/index_comparison`](../index_comparison) answers a related but different question. It creates `event_indexed` and `event_unindexed`, seeds both, and queries both in the same run. That costs twice the schema and twice the data, the two variants compete for the same buffer cache, and what it measures is an index on a *copy* of the table.

A hook changes the real table. The cost is that the two measurements are sequential rather than side by side: `after` always runs second, against a warmer cache. `settle` keeps the change *landing* out of the numbers, but nothing can swap the order - that's what measuring a change means. The residual flatters the second stage, so a halved p99 is a real result and a 5% one isn't.

## Draining in a hook

The backfill step repeats until it runs out of rows:

```edg
backfill(type: exec, until: affected() < 5000) `UPDATE event
  SET bucket = category % 10
  WHERE bucket IS NULL
  LIMIT 5000`
```

`until` means something smaller in a hook than in a `run` block. On a run item it ends the lane; here it just stops the repeat, and the hook moves on to `refresh`. The hook runs outside the stage's clock, so however long the backfill takes, `after` still gets its full minute of measurement.

## CockroachDB

### Setup

```sh
docker compose -f infra/compose_crdb.yml up -d
docker exec -it node1 cockroach init --insecure
```

### Run

```sh
edg all \
--driver pgx \
--config examples/queries/crdb.edg \
--url "postgres://root@localhost:26257?sslmode=disable" \
--results examples/queries/crdb.results.json \
--tui \
--pause
```

The stage durations come from the config, so `-d` isn't needed - and passing it would collapse the run to a single stage, which is the one shape this example can't demonstrate anything with.

# Jepsen

A Jepsen-style run: record every operation in the shape a consistency checker reads, break the cluster while it runs, wait for it to come back, then read what survived.

The workload is a read-write register over a small, hot key space: one row per key, every write a fresh UUID, a read and a write in one transaction.

The summary counts how many operations succeeded. It can't show whether a read saw a write that hadn't happened yet. For that you need the operations themselves.

## What makes it checkable

An `op:` option on each statement, and a key both statements share:

```edg
let key = uniform.int(1, keys)

read(op: r($1, v)) `SELECT v FROM register WHERE k = $1::INT8` (local('key'))

write(op: w($1, $2)) `UPSERT INTO register (k, v) VALUES ($1::INT8, $2)` (
  local('key'),
  uuid_v4()
)
```

`r($1, v)` marks a read of the key in argument 1, returned as column `v`. `w($1, $2)` marks a write of argument 2 to the key in argument 1. `$n` counts the query's arguments, so it reads the same whatever placeholder syntax the driver uses.

Writes have to be unique, which is what `uuid_v4()` is for. A read then traces back to exactly one write. Write `42` twice and the read traces to both, and the checker can't order them.

The key space has to be small. Five keys and sixteen workers contend constantly. A million keys and the same sixteen workers never collide, so nothing ever shows.

The read and the write have to use the same key, which is what the `let` is for. Two independent `uniform.int` calls rarely pick the same key, and a transaction reading one key and writing another leaves the order of both unknown. Reading a key and then writing it is what lets a checker work out which transaction came first.

## Parameters

| Variable | Default | Description |
|---|---|---|
| `KEYS` | `5` | Size of the key space. Smaller means more contention. |

## Setup

```sh
docker compose -f infra/compose_crdb.yml up -d
docker exec -it node1 cockroach init --insecure
```

## Run

```sh
edg all \
--driver pgx \
--config examples/jepsen/crdb.edg \
--url "postgres://root@localhost:26257?sslmode=disable" \
--history history.ndjson \
-w 16 \
-d 1m
```

Every operation appears twice: an `invoke` when the client sent it, then its outcome.

```json
{"wall":"2026-12-15T13:58:24.780442Z","type":"invoke","f":"txn","index":0,"op":1,"process":4,"time":528375,"attempt":1}
{"wall":"2026-12-15T13:58:24.781236Z","type":"ok","f":"txn","value":[{"f":"read","op":"r","key":4,"value":"f0b1…","rows":[{"v":"f0b1…"}],"args":[4]},{"f":"write","op":"w","key":3,"value":"093a…","args":[3,"093a…"]}],"index":2,"op":1,"process":4,"time":1322459,"attempt":1}
```

`ok` committed, `fail` didn't, and `info` may or may not have: a timeout, a connection dropped mid-commit, `40003 statement_completion_unknown`.

## Checking it

```sh
edg check history.ndjson --consistency-model serializable
```

```
serializable: valid
227269 operations checked over 4 window(s), 155882 aborted

notes:
  - 15 operations have no outcome, so whether they applied is unknown and no edge was drawn from them
```

Which is the expected result here, and the aborts are why. CockroachDB refused
155882 of those operations rather than committing something it couldn't
serialise, and what's left has a serial order. An invalid verdict names the
cycle instead:

```
G2: 2 operations form a cycle with several anti-dependencies, so no serial order of them exists
  cycle: op 278 -rw(key 2)-> op 1254 -rw(key 2)-> op 278
  witnesses: [278 1254]
```

The witnesses are `index` fields, so `grep '"index":278' history.ndjson` pulls up the operation. It exits `1` when the history is invalid.

`--consistency-model` picks what to hold the run to: `read-committed`, `snapshot-isolation`, `serializable` or `strict-serializable` (the default). `--window-ops` bounds memory on a long run, and the report notes whenever that narrowed what it could see.

## A weaker isolation level

`postgres.edg` is the same workload in portable SQL (`TEXT` instead of `STRING`, `INSERT … ON CONFLICT` instead of `UPSERT`). Postgres defaults to READ COMMITTED, so nothing needs setting:

```sh
docker compose -f infra/compose_postgres.yml up -d
until psql "postgres://root:password@localhost:5432/defaultdb" -c "SELECT 1" &>/dev/null; do sleep 1; done

edg all \
--driver pgx \
--config examples/jepsen/postgres.edg \
--url "postgres://root:password@localhost:5432/defaultdb?sslmode=disable" \
--history pg-history.ndjson \
-w 16 \
-d 1m
```

The summary looks healthier than CockroachDB's: 170664 commits, zero rollbacks, where the serializable run aborted 155882 operations. The history shows what the extra commits cost:

```sh
edg check pg-history.ndjson --consistency-model read-committed # valid
edg check pg-history.ndjson --consistency-model serializable   # invalid
```

```
G2: 2 operations form a cycle with several anti-dependencies, so no serial order of them exists
  cycle: op 30 -rw(key 1)-> op 40 -rw(key 1)-> op 30
  witnesses: [30 40]
```

Two transactions each read a key, then each overwrote what the other read. READ COMMITTED allows that, so the run is valid against the level it was configured for. Hold the same file to serializable and it fails. Check against the level the database is running.

## Both at once

`targets.edg` points each config at its own database, so one run drives both and prints a delta between them.

```sh
export CRDB_URL="postgres://root@localhost:26257/defaultdb?sslmode=disable"
export PG_URL="postgres://root:password@localhost:5432/defaultdb?sslmode=disable"

edg all --config examples/jepsen/targets.edg --history examples/jepsen/history.ndjson -w 16 -d 1m
```

```
Delta (A - crdb vs B - postgres)
QUERY  p90     p99      QPS
read   -79.6%  -84.1%   +117.9%
write  +34.0%  +118.4%  +193.7%
```

One history per target.

```sh
edg check crdb.history.ndjson --consistency-model serializable # valid
edg check postgres.history.ndjson --consistency-model serializable # invalid
```

They have to be separate files. A checker reads a history as one system, so two databases in one file produce cycles spanning both: anomalies that neither database committed. Nothing connects a CockroachDB transaction to a Postgres one except the key they happened to share.

The split is on the target, not the file format, so `--history-format elle` splits the same way. `--target postgres` runs that one database and writes the path as given, unprefixed.

## Under faults

`crdb_chaos.edg` is the register workload with a [nemesis](../nemesis/) schedule and a recovery gate. The cluster gets partitioned and loses a node while the workload runs, and the final read waits for it to come back.

```edg
queries {
  final_read {
    converged(
      until:         underreplicated == 0,
      until_for:     1m,
      until_timeout: 10m,
      wait:          5s
    ) `SELECT count(*) AS underreplicated
       FROM [SHOW RANGES FROM DATABASE defaultdb]
       WHERE array_length(replicas, 1) < 3`

    read_all `SELECT k, v FROM register ORDER BY k`
  }
}

stages {
  chaos(duration: 5m, workers: 16, after: final_read)
}
```

The lanes drain, the gate polls every node, and `read_all` runs once no range has been under-replicated for a full minute.

`until_for` is what separates this from the nemesis `wait` above it. A wait opens on the first true reading, which is right for scheduling the next fault. A cluster coming out of a partition reports healthy, flaps as its ranges move, then reports healthy again, so a final read taken on that first reading is taken mid-recovery.

```sh
edg all \
--driver pgx \
--config examples/jepsen/crdb_chaos.edg \
--nodes "postgres://root@crdb-0:26257?sslmode=disable,postgres://root@crdb-1:26257?sslmode=disable,postgres://root@crdb-2:26257?sslmode=disable" \
--url "postgres://root@crdb-0:26257?sslmode=disable" \
--history examples/jepsen/chaos.ndjson \
--results examples/jepsen/chaos.json \
--nemesis \
--check \
--consistency-model serializable
```

`--check` reads the history back when the run ends and exits `1` on an anomaly, so the whole thing is one CI job. Drop it and `edg check examples/jepsen/chaos.ndjson --consistency-model serializable` does the same work afterwards.

`--nodes` is what makes the gate worth having. One pool against one URL only ever asks the side of the partition that client landed on, which reports perfectly healthy. With it, the predicate has to hold on every node.

The nemesis block needs Kubernetes with Chaos Mesh, and `--nemesis` to arm it. Without the flag the run warns, injects nothing, and the gate opens as soon as the window passes.

`chaos.json` then holds what the checker found and the faults that provoked it, under `jepsen`:

```json
"jepsen": {
  "check": {
    "model": "serializable",
    "valid": false,
    "operations": 227269,
    "anomalies": [
      {
        "type": "G2",
        "detail": "2 operations form a cycle with several anti-dependencies, so no serial order of them exists",
        "cycle": "op 278 -rw(key 2)-> op 1254 -rw(key 2)-> op 278",
        "witnesses": [278, 1254]
      }
    ]
  },
  "nemesis": [
    { "at": "2026-12-15T14:02:00Z", "action": "inject", "fault": "partition/halves", "target": "crdb/app=cockroachdb" },
    { "at": "2026-12-15T14:03:00Z", "action": "heal", "fault": "partition/halves", "target": "crdb/app=cockroachdb" }
  ]
}
```

The witnesses carry history indices and the timeline carries wall-clock times, so an anomaly lines up against the fault that provoked it.

A cluster that never comes back is a result, not an error. The timeout lands in `--results` under `gates` and the run carries on, so the history is still checked:

```json
"gates": [
  {
    "query": "converged",
    "reason": "did not hold for 1m0s within 10m0s",
    "seconds": 600.2,
    "recovered": false
  }
]
```

Both group queries are recorded in the history. Neither carries an `op:` annotation, so the checker skips them and counts them under "skipped with no op: annotation": they're there to show the cluster served a read after recovery, not to add an edge.

## Append keys

`crdb_append.edg` is the same idea with a list instead of a register:

```edg
read(op: r($1, v)) `SELECT v FROM list WHERE k = $1::INT8` (local('key'))

append(type: exec, op: a($1, $2)) `UPDATE list SET v = array_append(v, $2) WHERE k = $1::INT8` (
  local('key'),
  uuid_v4()
)
```

A register read gives one value and no clue what preceded it, so the version order has to be pieced together from read-modify-writes. A list read gives the whole order in one value. More of the history becomes checkable, at the cost of a column the database can append to.

```sh
edg all \
--driver pgx \
--config examples/jepsen/crdb_append.edg \
--url "postgres://root@localhost:26257?sslmode=disable" \
--history examples/jepsen/append.ndjson \
-w 16 \
-d 1m

edg check examples/jepsen/append.ndjson
```

## Checking it with Elle

`--history-format elle` writes the same run as EDN maps instead, for [Elle](https://github.com/jepsen-io/elle), Jepsen's transactional consistency checker:

```sh
edg all \
--driver pgx \
--config examples/jepsen/crdb.edg \
--url "postgres://root@localhost:26257?sslmode=disable" \
--history history.edn \
--history-format elle \
-w 16 \
-d 2m
```

```clojure
{:index 844, :time 7083167, :process 5, :type :invoke, :f :txn, :name "txn"}
{:index 845, :time 7083999, :process 5, :type :ok, :f :txn, :name "txn", :value [[:r 1 "051f5586"] [:w 1 "8eec0737"]]}
```

Only operations carrying an `op:` statement are written. From a Clojure project with `elle` as a dependency:

```clojure
(require '[clojure.edn :as edn]
         '[elle.rw-register :as rw])

(->> (slurp "history.edn")
     (clojure.string/split-lines)
     (map edn/read-string)
     (rw/check {:consistency-models [:strict-serializable]}))
```

`:valid? false` comes with the anomalies found and the operations that witness each one.

## Without a config

The same workload ships built in, for nine dialects:

```sh
edg workload register all \
--driver pgx \
--url "postgres://root@localhost:26257?sslmode=disable" \
--history history.edn \
--history-format elle \
-w 16 \
-d 2m
```

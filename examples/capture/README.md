# Capture

Generate an edg workload config from real query statistics. This example uses CockroachDB's built-in TPC-C workload to populate `crdb_internal.statement_statistics`, then runs `edg capture` to produce a config that approximates the observed workload.

### Prepare environment

Export EDG_LICENSE

```sh
export EDG_LICENSE="YOUR EDG LICENSE"
```

### CockroachDB

Start a 3-node CockroachDB cluster:

```sh
docker compose -f infra/compose_crdb.yml up -d
docker exec -it node1 cockroach init --insecure
```

Capture takes a baseline snapshot when it starts and diffs against a second snapshot when you stop it, so start it **before** the workload, in its own terminal:

```sh
edg capture \
  --driver pgx \
  --flavour cockroachdb \
  --url "postgres://root@localhost:26257/defaultdb?sslmode=disable" \
  --name examples/capture/output/crdb \
  --min-calls 100 \
  --top 20
```

Then drive the workload from another terminal:

```sh
edg all \
  --driver pgx \
  --url "postgres://root@localhost:26257?sslmode=disable" \
  --config examples/capture/inputs/crdb.edg \
  --duration 10m \
  --workers 1
```

When it finishes, stop the capture with Ctrl+C. It reports what it kept and writes one file, `examples/capture/output/crdb.edg`:

```
INFO captured queries=3 elapsed=2m7s
```

`--min-calls` is counted against that window, so a capture stopped before the
workload has run its course keeps nothing.

The generated config includes:

- **`run`** - each frequently-executed query as a run item
- **`weights`** - proportional to observed call counts
- **`wait`** - per-query think time derived from inter-arrival times
- **`todo()`** - one per query argument, for you to fill in

Pass `--schema` as well and it introspects the database for the DDL, so the file comes back with `up` and `down` sections too. [The MySQL output](output/mysql.edg) was captured that way; [the CockroachDB one](output/crdb.edg) wasn't.

On CockroachDB, `--app-name` narrows the capture to statements run under one `application_name`, which is the difference between capturing your workload and capturing every console query and background job alongside it.

Review and tune

Every argument comes back as `todo()`, because the statistics record the shape of a query and not the values that went into it. `edg doctor` lists them. Each one needs an expression that matches the distribution of your real data:

```edg
select_account(type: query, wait: 2ms) `SELECT balance FROM account WHERE id = $1::UUID` (
  ref('fetch_accounts').id    # instead of todo()
)
```

Teardown

```sh
docker compose -f infra/compose_crdb.yml down -v
```

### MySQL

Start MySQL:

```sh
docker compose -f infra/compose_mysql.yml up -d
```

Create the schema and seed it:

```sh
edg up   --driver mysql --url "root:password@tcp(localhost:3306)/defaultdb" --config examples/capture/inputs/mysql.edg
edg seed --driver mysql --url "root:password@tcp(localhost:3306)/defaultdb" --config examples/capture/inputs/mysql.edg
```

Capture takes a baseline snapshot when it starts and diffs against a second snapshot when you stop it, so start it **before** the workload, in its own terminal:

```sh
edg capture \
  --driver mysql \
  --flavour mysql \
  --url "root:password@tcp(localhost:3306)/defaultdb" \
  --name examples/capture/output/mysql \
  --min-calls 10 \
  --top 20 \
  --schema defaultdb
```

Then drive the workload from another terminal:

```sh
edg run \
  --driver mysql \
  --url "root:password@tcp(localhost:3306)/defaultdb?interpolateParams=true" \
  --config examples/capture/inputs/mysql.edg \
  --duration 2m \
  --workers 8
```

`interpolateParams=true` isn't optional here. Go's `database/sql` sends a parameterised query as a server-side prepare, and MySQL records nothing for those in `events_statements_summary_by_digest`: not the executions, not even the prepare. It only reports server-side prepares in `prepared_statements_instances`, and only while the client holds the handle open, which `database/sql` doesn't. Without the flag the capture comes back empty. With it, the driver uses the text protocol and the digest summary sees everything.

Most other MySQL clients don't need this. JDBC (`useServerPrepStmts=false`), PHP PDO (`ATTR_EMULATE_PREPARES=true`) and the Python drivers all default to the text protocol. Clients that cache server-side prepares, such as JDBC with `cachePrepStmts=true`, keep the handles open and are picked up from `prepared_statements_instances` instead.

Press Ctrl+C in the capture terminal once the workload finishes. This writes `examples/capture/output/mysql.edg`, containing:

- **`run`** - each frequently-executed query as a run item
- **`weights`** - proportional to observed call counts
- **`wait`** - per-query think time derived from inter-arrival times
- **`up`** / **`down`** - DDL for the tables, because `--schema` was given

Review and tune

Every query parameter comes out as `todo()`, because the stats tables record the shape of a query and not the values that went into it. The config still validates and formats while they're there, so you can fix everything else first, but no command that drives a database will run it. `edg doctor` lists every one still left.

Replace them with expressions matching your data, and add an `init` block for anything you want to `ref()`:

```edg
init {
  fetch_products(type: query) `SELECT id FROM product ORDER BY RAND() LIMIT 1000`
}

run {
  select_product(type: query) `SELECT ... WHERE id = $1` (ref('fetch_products').id)
}
```

Queries recovered from `prepared_statements_instances` come through as the client wrote them. Those from the digest summary come through as MySQL normalised them, which truncates value lists to `(...)` and rewrites some type names, so they need more editing before they run.

Teardown

```sh
docker compose -f infra/compose_mysql.yml down -v
```

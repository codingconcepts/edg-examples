<p align="center">
  <img src="assets/logo.png" alt="drawing" width="350"/>
</p>

# edg examples

Complete workload configs for [edg](https://github.com/codingconcepts/edg). Run them directly or use as starting points for your own.

## Quick start

```sh
git clone https://github.com/codingconcepts/edg-examples.git
cd edg-examples

edg all \
  --driver pgx \
  --config examples/minimal/crdb.edg \
  --url "postgres://root@localhost:26257?sslmode=disable" \
  -w 1 -d 10s
```

## Getting Started

| Example | Description |
|---|---|
| [Minimal](examples/minimal/) | Starter workload for building familiarity with edg |
| [Remote Config](examples/remote_config/) | Load a workload config from an HTTP/HTTPS URL |
| [Workload](examples/workload/) | Built-in workloads without a config file |

## AI Workloads

| Example | Description |
|---|---|
| [Complete](examples/complete/) | LLM text generation |
| [Complete Array](examples/complete_array/) | LLM batch generation |
| [Embed](examples/embed/) | Real embeddings via OpenAI-compatible APIs |
| [Vector](examples/vector/) | pgvector embeddings with clustered vectors |

## Data Generation

| Example | Description |
|---|---|
| [Batch](examples/batch/) | `query_batch` and `exec_batch` for batch inserts and updates |
| [Blob](examples/blob/) | Binary data with `blob()` and `bytes()` |
| [CSV](examples/csv/) | CSV files as reference data sources |
| [Distributions](examples/distributions/) | Uniform, zipf, norm.float, exp.float, lognorm.float, and unique `.n` picks |
| [Expressions](examples/expression/) | expr-lang built-in features (array, map, string, bitwise) |
| [Global Sequences](examples/global_sequences/) | Auto-incrementing sequences shared across all workers |
| [Identifiers](examples/identifiers/) | Sortable `ulid()` keys and deterministic `hash()` digests |
| [Locale](examples/locale/) | Locale-aware PII generation with deterministic masking |
| [Markov String](examples/markov_string/) | New names learned from a table, a gofakeit list or an inline list with `markov_string()` |
| [Normal](examples/normal/) | Product reviews with normal distribution ratings |
| [Nullable](examples/nullable/) | `nullable(expr, probability)` for injecting NULLs |
| [Reference Data](examples/reference_data/) | Static reference datasets without database queries |
| [Seasonal](examples/seasonal/) | Weighted timestamp distributions with `season()` and `season_weight()` |
| [Seasonal Cookbook](examples/seasonal_cookbook/) | Fourteen season shapes, from a single term to multi-level interactions |
| [Sequences](examples/sequences/) | Per-worker auto-incrementing sequences |
| [Stencil](examples/stencil/) | Fixed-shape codes, plates and references with `stencil()`, and where `regex()` is still needed |
| [Timestamp Step](examples/timestamp_step/) | Interval-aligned timestamp generation |

## Schema Patterns

| Example | Description |
|---|---|
| [Composite Types](examples/composite_types/) | PostgreSQL composite types with `ROW(...)::type` |
| [Each Cartesian](examples/each_cartesian/) | Cartesian product seeding with `ref_each` |
| [Exclusive Columns](examples/exclusive_columns/) | Mutually exclusive columns (either col_a or col_b) |
| [Includes](examples/includes/) | Splitting and reusing config fragments with `!include` |
| [Invoice Lines](examples/invoice_lines/) | Correlated totals with `distribute_sum()` and `distribute_weighted()` |
| [LTREE](examples/ltree/) | Hierarchical data using PostgreSQL's `ltree` extension |
| [Multi-Row DML](examples/multi_row_dml/) | `__values__` token for cross-driver multi-row INSERT/UPSERT/UPDATE |
| [Named Args](examples/named_args/) | Map-style args with `arg('name')` |
| [Objects](examples/objects/) | Reusable arg templates shared across queries |
| [Org Tree](examples/org_tree/) | Hierarchical org chart using seed capture |
| [Polymorphic](examples/polymorphic/) | Polymorphic associations (STI and MTI) where a type column picks the parent table |
| [Tree](examples/tree/) | Recursive tree structure generation |
| [Tree Returning](examples/tree_returning/) | Tree whose levels chain on ids the database generates, using `type: query` |

## Application Workloads

| Example | Description |
|---|---|
| [Bank](examples/bank/) | Bank account operations for contention and correctness testing |
| [E-Commerce](examples/ecommerce/) | Categories, products, customers, and orders |
| [IoT](examples/iot/) | Devices, sensors, and time-series readings |
| [MovR](examples/movr/) | City-keyed vehicle sharing with users, vehicles, rides, and promo codes |
| [SaaS](examples/saas/) | Multi-tenant with tenants, users, projects, and tasks |
| [Social](examples/social/) | Users, posts, follows, and tags |

## Benchmarks

| Example | Description |
|---|---|
| [Anomalies](examples/anomalies/) | Read/write anomaly patterns for isolation level testing |
| [Index Comparison](examples/index_comparison/) | Indexed vs unindexed lookup comparison with expectations |
| [Jepsen](examples/jepsen/) | Record every operation in the shape a consistency checker reads, with `op:`, `--history-format elle` and an `until_for` recovery gate before the final read |
| [KV](examples/kv/) | Single-table key/value point reads and upserts |
| [Populate](examples/populate/) | Billion-row data population benchmark |
| [TPC-C](examples/tpcc/) | Full TPC-C benchmark with all 5 transaction profiles |
| [TPC-H](examples/tpch/) | TPC-H analytical schema with Q1, Q3, Q6, and Q14 |
| [TTL Bench](examples/ttlbench/) | Ingest against a 30 minute row expiry, native or emulated per database |
| [TTL Logger](examples/ttllogger/) | Log ingest and reads against a 10 minute row expiry |
| [YCSB](examples/ycsb/) | Yahoo! Cloud Serving Benchmark |

## Execution Control

| Example | Description |
|---|---|
| [Conditional If](examples/conditional_if/) | Conditional query execution with `if` |
| [Conditional Match](examples/conditional_match/) | Pattern-based conditional query execution |
| [Environment](examples/environment/) | Fetching and using environment variables |
| [Expectations](examples/expectations/) | Post-run assertions for CI/CD gating |
| [Failing](examples/failing/) | Map lookup with `fail()` to validate and stop workers |
| [Mutations](examples/mutations/) | Injecting data-quality bugs to prove constraints are enforced |
| [Pipeline](examples/pipeline/) | Multi-table sequential reads and writes |
| [Prepared](examples/prepared/) | Prepared statements for reduced parse overhead |
| [Print](examples/print/) | Live aggregated stats with `print` expressions |
| [Retries](examples/retries/) | Per-query and per-transaction retry policies |
| [Run Until](examples/run_until/) | A drain loop that ends its stage when the work runs out, measured under live traffic |
| [Signals: Basic](examples/signals/basic/) | Driving a stage's QPS from a signal curve |
| [Signals: Cluster](examples/signals/cluster/) | The same signal-driven curve shared across cluster agents |
| [Stage Groups](examples/stage_groups/) | Concurrent lanes within a stage, each with its own workers, rate and mix |
| [Stages](examples/stages/) | Staged execution with varying worker counts and durations |
| [Stats](examples/stats/) | Periodic observability queries with bar, line, and per-value charts |
| [Stages Run Weights](examples/stages_run_weights/) | Per-stage `run_weights` overrides |
| [Temporal Patterns](examples/temporal_patterns/) | Data drift over time with `global_iter()` |
| [Transaction](examples/transaction/) | Multi-statement transactions (SQL, MongoDB, Cassandra) |
| [Workers](examples/workers/) | Background worker queries alongside the main run loop |

## Infrastructure

| Example | Description |
|---|---|
| [Cassandra](examples/cassandra/) | Cassandra with keyspaces, tables, and batch inserts |
| [ETL](examples/etl/) | Page-at-a-time replication between two databases, with a transform and a watermark |
| [HTTP APIs](examples/http_api/) | A JSON API as a target, and a run that seeds a database then drives the service in front of it |
| [libSQL / Turso](examples/libsql/) | libSQL over HTTP: SQLite SQL against a remote server |
| [MongoDB](examples/mongodb/) | MongoDB with BSON/JSON command syntax |
| [Nested Targets](examples/nested_targets/) | Groups of workloads driven against several databases from one manifest |
| [Observability](examples/observability/) | Prometheus metrics and Grafana dashboard |
| [Output](examples/output/) | `stage` output formats (SQL, JSON, CSV, Parquet, stdout) |
| [Redis](examples/redis/) | Redis commands, hashes, and cursored SCAN reads |
| [Replication Lag](examples/replication_lag/) | Read-your-write probe: write to one database, poll another until the row appears |
| [Serve](examples/serve/) | Job server with HTTP API |
| [SQLite](examples/sqlite/) | Embedded SQLite, including single-writer concurrency settings |
| [Sync](examples/sync/) | Dual-write consistency testing across databases |
| [Test driver](examples/test/) | In-memory cache - run a config end to end with no database |

## Complete Examples

| Example | Description |
|---|---|
| [Accum](examples/accum/) | Total generated values as they're made with `accum()`, without keeping the rows |
| [Aggregation](examples/aggregation/) | Aggregation functions (sum, avg, min, max, median, percentile, stddev, variance, count, distinct) |
| [Geo Spatial](examples/geo_spatial/) | Location-based discovery with `ST_DWithin`, GiST index, and `geo_distance` |
| [Init](examples/init/) | Generate starter config from an existing schema |

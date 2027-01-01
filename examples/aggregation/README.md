# Aggregation

Demonstrates the aggregation functions by computing summary statistics over an init dataset and recording snapshots into a table.

## Functions

| Function | Signature | Returns | Description |
|---|---|---|---|
| `sum` | `sum(name, field)` | `float64` | Sum of a numeric field across all rows |
| `avg` | `avg(name, field)` | `float64` | Average of a numeric field across all rows |
| `min` | `min(name, field)` | `float64` or the field's type | Smallest value of a field, numeric or ordered by time or text |
| `max` | `max(name, field)` | `float64` or the field's type | Largest value of a field, numeric or ordered by time or text |
| `median` | `median(name, field)` | `float64` | Median (50th percentile) of a numeric field |
| `percentile` | `percentile(name, field, p)` | `float64` | Pth percentile of a numeric field, linear interpolation, `p` in [0, 100] |
| `stddev` | `stddev(name, field)` | `float64` | Population standard deviation of a numeric field |
| `variance` | `variance(name, field)` | `float64` | Population variance of a numeric field |
| `count` | `count(name)` | `int` | Number of rows in the dataset |
| `distinct` | `distinct(name, field)` | `int` | Number of distinct values for a field |

All aggregation functions operate on named datasets populated by `init` queries.

### Array form

Every aggregate except `count` and `distinct` also accepts a single array in place of the `(name, field)` pair, which is handy for static reference data declared with `let`:

| Array form | Dataset form |
|---|---|
| `sum([1, 2, 3])` | `sum('fetch_products', 'price')` |
| `median(list_prices)` | `median('fetch_products', 'price')` |
| `percentile(list_prices, 95)` | `percentile('fetch_products', 'price', 95)` |

For `percentile` the `p` is always the last argument, so the array form takes two arguments and the dataset form takes three. The `list_median` and `list_p95` columns are computed this way from the `list_prices` array, giving each snapshot a fixed baseline to compare the sampled products against.

## CockroachDB

### Setup

```sh
docker compose -f infra/compose_crdb.yml up -d
docker exec -it node1 cockroach init --insecure
```

### Run

```sh
edg up \
--driver pgx \
--config examples/aggregation/crdb.edg \
--url "postgres://root@localhost:26257?sslmode=disable"

edg seed \
--driver pgx \
--config examples/aggregation/crdb.edg \
--url "postgres://root@localhost:26257?sslmode=disable"

edg run \
--driver pgx \
--config examples/aggregation/crdb.edg \
--url "postgres://root@localhost:26257?sslmode=disable" \
-w 4 \
-d 10s

edg deseed \
--driver pgx \
--config examples/aggregation/crdb.edg \
--url "postgres://root@localhost:26257?sslmode=disable"

edg down \
--driver pgx \
--config examples/aggregation/crdb.edg \
--url "postgres://root@localhost:26257?sslmode=disable"
```

## MySQL

### Setup

```sh
docker compose -f infra/compose_mysql.yml up -d
```

### Run

```sh
edg up \
--driver mysql \
--config examples/aggregation/mysql.edg \
--url "root:password@tcp(localhost:3306)/defaultdb?parseTime=true"

edg seed \
--driver mysql \
--config examples/aggregation/mysql.edg \
--url "root:password@tcp(localhost:3306)/defaultdb?parseTime=true"

edg run \
--driver mysql \
--config examples/aggregation/mysql.edg \
--url "root:password@tcp(localhost:3306)/defaultdb?parseTime=true" \
-w 4 \
-d 10s

edg deseed \
--driver mysql \
--config examples/aggregation/mysql.edg \
--url "root:password@tcp(localhost:3306)/defaultdb?parseTime=true"

edg down \
--driver mysql \
--config examples/aggregation/mysql.edg \
--url "root:password@tcp(localhost:3306)/defaultdb?parseTime=true"
```

## Oracle

### Setup

```sh
docker compose -f infra/compose_oracle.yml up -d
```

### Run

```sh
edg up \
--driver oracle \
--config examples/aggregation/oracle.edg \
--url "oracle://system:password@localhost:1521/defaultdb"

edg seed \
--driver oracle \
--config examples/aggregation/oracle.edg \
--url "oracle://system:password@localhost:1521/defaultdb"

edg run \
--driver oracle \
--config examples/aggregation/oracle.edg \
--url "oracle://system:password@localhost:1521/defaultdb" \
-w 4 \
-d 10s

edg deseed \
--driver oracle \
--config examples/aggregation/oracle.edg \
--url "oracle://system:password@localhost:1521/defaultdb"

edg down \
--driver oracle \
--config examples/aggregation/oracle.edg \
--url "oracle://system:password@localhost:1521/defaultdb"
```

## MSSQL

### Setup

```sh
docker compose -f infra/compose_mssql.yml up -d
```

### Run

```sh
edg up \
--driver mssql \
--config examples/aggregation/mssql.edg \
--url "sqlserver://sa:P4ssw0rd@localhost:1433?database=aggregation&encrypt=disable"

edg seed \
--driver mssql \
--config examples/aggregation/mssql.edg \
--url "sqlserver://sa:P4ssw0rd@localhost:1433?database=aggregation&encrypt=disable"

edg run \
--driver mssql \
--config examples/aggregation/mssql.edg \
--url "sqlserver://sa:P4ssw0rd@localhost:1433?database=aggregation&encrypt=disable" \
-w 4 \
-d 10s

edg deseed \
--driver mssql \
--config examples/aggregation/mssql.edg \
--url "sqlserver://sa:P4ssw0rd@localhost:1433?database=aggregation&encrypt=disable"

edg down \
--driver mssql \
--config examples/aggregation/mssql.edg \
--url "sqlserver://sa:P4ssw0rd@localhost:1433?database=aggregation&encrypt=disable"
```

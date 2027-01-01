# Cross-Database ETL

Move rows from one database to another while the workload runs: read a
page from the source, reshape it, write it to the sink, and record how
far it got.

This is a pipeline config, so every statement names the target it runs
against and the whole file is one stream rather than one stream per
database. See [`examples/targets/`](../targets) for the comparison
shape it contrasts with, and [`examples/sync/`](../sync) for dual
writes to two databases at once.

## The loop

Four statements per iteration:

| Query | Target | Job |
|---|---|---|
| `pos` | sink | Read the watermark |
| `extract` | source | One page of rows newer than the watermark |
| `load` | sink | The page, transformed, in one batch |
| `advance` | sink | Watermark to the newest row the page carried |

Three details make it a page loop rather than a row loop:

`count('extract')` sizes the batch from the page just read, so one
iteration drains one page. The count is an expression evaluated when
`load` runs, and `extract` has already registered its rows as a dataset
under its own name by then.

`ref_each(extract)` takes the dataset bare. Quoted, `ref_each` treats
its argument as SQL to run against the current target.

`max('extract', 'updated_at')` reads the new watermark. The column
holds timestamps rather than numbers, and `max` orders times when a
field has no numbers in it.

An empty page costs nothing: `count('extract')` is 0, `load` runs no
statements, and `advance` writes the watermark back unchanged. That's
where the run sits once the source is caught up, so give it a
`--duration` or `--max-queries` you want rather than waiting for it to
stop on its own.

## The transform

`full_name` splits on the way through, and `is_active` turns from an
INT into a BOOL:

```edg
id:         ref_each(extract).id,
first_name: split(string(ref_each(extract).full_name), ' ')[0],
active:     ref_each(extract).is_active == 1,
updated_at: ref_each(extract).updated_at
```

Doing it here rather than in the source `SELECT` keeps the extract
portable across dialects.

## Distinct timestamps

The keyset is `updated_at > pos`, which skips the rest of a tied value
when a page boundary lands inside one. The seed uses `timestamp_step()`
so no two source rows share an `updated_at`. Against real data with
ties, make the watermark a `(updated_at, id)` pair and compare the pair.

## Setup

```sh
docker compose -f infra/compose_crdb.yml up -d
docker exec -it node1 cockroach init --insecure

cockroach sql --insecure -e "CREATE DATABASE IF NOT EXISTS etl_src; CREATE DATABASE IF NOT EXISTS etl_dst"
```

```sh
export SRC_URL="postgres://root@localhost:26257/etl_src?sslmode=disable"
export DST_URL="postgres://root@localhost:26257/etl_dst?sslmode=disable"

edg all --config examples/etl/crdb.edg --duration 30s
```

The two targets are separate databases on one cluster here. Point
either at another engine and the file still works: the driver and the
dialect travel with the connection, so a MySQL `extract` using `?` and
a Postgres `load` using `$1` live in the same config.

## Checking it

The transform changes the column names, so a row-level diff needs both
sides to match: when the sink is a copy rather than a reshape,
`edg sync verify --source-url ... --target-url ... --tables etl_users`
does it. Here, count both ends:

```sh
cockroach sql --insecure -e "SELECT count(*) FROM etl_src.etl_users; SELECT count(*) FROM etl_dst.etl_users"
```

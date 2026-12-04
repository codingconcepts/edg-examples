# accum

Demonstrates `accum()`, a binding that totals values *as edg generates them* rather than reading them back out of a dataset.

Each customer gets between 1 and 10 accounts (Zipf), and each account a random balance. `let total_balance = accum(account.balance)` watches the object field and keeps a running sum, so by the end of seed it holds every balance that was generated - without ever holding the rows. A seed query then records the figures into `seed_stats`, and the run section asserts the balances that actually landed add up to the same number.

## Functions

| Binding | Description |
|---|---|
| `accum(account.balance)` | Running sum of every generated balance (`sum` is the default) |
| `accum(account.balance, 'count')` | How many accounts were generated |
| `accum(account.balance, 'min')` | Smallest balance generated |
| `accum(account.balance, 'max')` | Largest balance generated |
| `accum(account.balance, 'mean')` | Running average |
| `accum(account.balance, 'stddev')` | Population standard deviation |

`sum`, `count`, `min`, `max`, `mean`, `variance` and `stddev` all hold a fixed amount of state no matter how many values pass through, which is the point - 10M accounts cost the same as 10. `median`, `percentile` and `distinct` can't be computed that way, so they stay as dataset aggregates and do keep the rows.

`accum()` is a binding form, so it has to be the whole of a top-level `let`. `let total = 1 + accum(account.balance)` is an error.

## Without an object

This example watches an object field, which follows the values wherever they're generated. A config whose seed query writes its arguments inline has no object to point at, so name the query and the column instead:

```edg
let total_balance = accum(populate_account.balance)

seed {
  populate_account(count: 25000, size: 1000)
    `INSERT INTO account (customer_id, balance) __values__` (
      uniform.ref('populate_customer').id,
      norm.float(50, 15, 0, 100, 2)
    )
}
```

The columns are the query's named args, or the column list in its `INSERT INTO t (...)`. A query with neither can't be accumulated over - edg won't bind a total to an argument's position.

## Seeding and running together

Only seed feeds an accumulator; the run section reads the value frozen at the end of seed. Because `edg seed` and `edg run` are separate processes, nothing carries the total between them - so this example uses `edg all`. Running `edg run` on its own warns and leaves the bindings at zero.

For the same reason the accumulator only ever holds *this* run's values, so the assert needs the tables to start empty. `edg all` runs `deseed` and `down` at the end, which keeps that true; `--pause` holds before the teardown so the figures can be read.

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
--config examples/accum/crdb.edg \
--url "postgres://root@localhost:26257?sslmode=disable" \
--pause \
--tui
```

While it waits, in another terminal - the accumulated figures, and the same numbers measured from the table:

```sh
cockroach sql --insecure -e "
  SELECT accounts, total_balance, min_balance, max_balance, mean_balance, stddev_balance
  FROM seed_stats;

  SELECT COUNT(*) AS accounts,
         ROUND(SUM(balance), 2)  AS total_balance,
         ROUND(MIN(balance), 2)  AS min_balance,
         ROUND(MAX(balance), 2)  AS max_balance,
         ROUND(AVG(balance), 2)  AS mean_balance,
         ROUND(STDDEV_POP(balance), 2) AS stddev_balance
  FROM account"
```

Then press enter to let `deseed` and `down` clear up.

# Internally Consistent Addresses

Generates address columns that actually agree with each other, in several countries, with two independent addresses on the same row.

## What it demonstrates

- `gen_address()` drawn once into a private field, with city, region, postal code and country all read off it
- One `customer` object covering three countries, with the country handed in as a query-level `let`
- Local address layout per country: US, Japanese and German rows render differently
- Two private addresses on one row, so billing and shipping stay independent
- `lat`/`lon` that match the generated city, fed into `geo_distance()`

## Why not `gen()`

`gen('city')`, `gen('state')` and `gen('country')` draw independently, so rows come out as "Tokyo, Texas 90210, Brazil". Fine until a report reaches someone, or until a query grouped by region returns nothing useful. `gen_address()` draws the place once and serves every field from it.

## Run

```bash
# Generate to CSV.
edg stage \
--config examples/addresses/crdb.edg \
--format csv \
--output-dir _examples/addresses/csv/

# With deterministic output.
edg stage \
--config examples/addresses/crdb.edg \
--format csv \
--output-dir _examples/addresses/csv/ \
--rng-seed 42
```

## Notes

Postal codes keep a real city prefix and generate the rest from the country's postal format, so a generated code never points at a real delivery point. That also means the format caps how many distinct codes exist - a US ZIP has 100,000 possible values - so don't put a unique index on a postcode column and expect it to scale. Use `uniq()` or a sequence for that.

City, region and coordinate data comes from [GeoNames](https://www.geonames.org/), licensed CC BY 4.0.

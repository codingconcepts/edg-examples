# Fixed-Shape Codes with Stencil

Reference numbers, plates, sort codes, API keys and tracking IDs, generated from a five-token pattern instead of a regex.

## What it demonstrates

- `stencil()` for columns with a fixed layout: `?` lower, `^` upper, `*` either case, `%` digit, `~` any of those
- Literals needing no escaping, so `-`, `@`, `.`, `(` and spaces are written as themselves
- Where the boundary sits: one column stays on `regex()` because stencil can't express it

## The five tokens

| Token | Generates | Example pattern | Example output |
|---|---|---|---|
| `?` | lowercase `a-z` | `stencil('???????@example.com')` | `kqwmzre@example.com` |
| `^` | uppercase `A-Z` | `stencil('^^%% ^^^')` | `WR20 GKP` |
| `*` | either case | `stencil('****-****-****')` | `DmXC-vlbp-dvbE` |
| `%` | digit `0-9` | `stencil('%%-%%-%%')` | `69-40-38` |
| `~` | letter or digit | `stencil('sk_live_~~~~~~~~~~~~~~~~')` | `sk_live_RZxGAHuH20aoRHYv` |

Everything else is copied out verbatim.

## Why not `regex()`

Both can do these shapes, but a stencil has nothing to escape:

```edg
stencil('???????@example.com')
regex(`[a-z]{7}@example\.com`)
```

Miss the backslash in the regex and `.` matches any character, so a slice of your rows quietly come out as `exampleXcom`. There's no such bug available in a stencil, because no character is special.

It's also about 2.6x quicker, since there's no pattern to parse and no syntax tree to walk.

## Why `hex_colour` is still a regex

```edg
hex_colour: regex('#[0-9a-f]{6}')
```

A hex colour needs `[0-9a-f]`, and stencil has no way to say "a restricted set" - `%` is any digit and `?` is any letter. Same goes for variable lengths, alternation, optional sections, and for using `?`, `^`, `*`, `%` or `~` as a literal. When a shape needs any of that, `regex()` is the right tool and the two sit side by side happily.

## Run

```bash
# Generate to CSV.
edg stage \
--config examples/stencil/crdb.edg \
--format csv \
--output-dir _examples/stencil/csv/

# Against a database.
edg all \
--driver pgx \
--config examples/stencil/crdb.edg \
--url "postgres://root@localhost:26257?sslmode=disable"
```

## Notes

A stencil is a fixed length by construction: the output is always exactly as long as the pattern. That makes it a poor fit for anything that should vary in length, like names or free text - use `gen()` or `markov_string()` there.

The generated codes are shaped like real ones but aren't checksummed, so don't expect a generated IBAN, NI number or card number to pass a validator.

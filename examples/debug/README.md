# Debug

A deliberately buggy workload, for stepping with `edg debug`.

The bug: `refund_order` sometimes writes a negative balance. Nothing in the config says so, no query fails, and the run reports a clean bill of health. Finding it is the exercise.

## Setup

The debugger connects to a real database, so prepare the schema and data first:

```sh
export EDG_URL="postgres://root@localhost:26257/defaultdb?sslmode=disable"

edg up   --driver pgx --config examples/debug/crdb.edg
edg seed --driver pgx --config examples/debug/crdb.edg
```

## Walkthrough

### 1. Look around

Start with no breakpoints at all. The run stops at the first node and waits.

```sh
edg debug --driver pgx --config examples/debug/crdb.edg --iterations 1 --rng-seed 1
```

Press `i` repeatedly. You'll walk `read_customer`, then the `match`, then whichever arm it took, then into the `refund` transaction. The stack line shows where you are - `refund > refund_order` - and the arm a conditional chose reads as `match → when 'pro'` rather than leaving you to infer it.

`--rng-seed 1` matters: without it, every run draws different customers and different amounts, and the thing you just looked at is gone.

### 2. Stop only on the bad rows

Most refunds are fine. A breakpoint on `refund_order` would stop on all of them, leaving you to page through good rows looking for a bad one. A condition stops only where the bug is:

```sh
edg debug --driver pgx --config examples/debug/crdb.edg \
  --no-break-on-entry \
  --break "refund_order if local('refund_amount') > float(ref_same('pick_customer').balance)"
```

At the stop, the variables pane has both halves of the condition:

```
locals:
  refund_amount      124.45
result:
  balance            "68.19"
  id                 "4db8f5b8-7117-4a6e-8ad9-c65dff213188"
```

A refund of 124.45 against a balance of 68.19. The `UPDATE` subtracts without checking, and `balance` has no `CHECK (balance >= 0)` behind it, so the database accepts it.

Two fixes, and the debugger has already told you which you want: add the constraint, or make the refund depend on the balance.

### 3. Watch the expressions themselves

When the question is "what did that expression produce", press `a` to turn on argument-level stepping, or start with `--step-args`. Each query then stops twice more: once when its arguments have been generated, and once per statement on its way to the database, with the SQL as the driver will receive it.

### 4. Ask it things

Press `e` to focus the prompt. Anything that isn't a command is an expression evaluated right there:

```
>> local('refund_amount')
   124.45

>> float(ref_same('pick_customer').balance)
   68.19

>> ref_same('pick_customer').id
   "4db8f5b8-7117-4a6e-8ad9-c65dff213188"
```

`info break` lists the breakpoints, `args` prints every argument set on the current node, and `break`/`delete`/`toggle` manage breakpoints without restarting.

## Other things to try

Stop wherever anything fails, which needs no line numbers and no guesses:

```sh
edg debug --driver pgx --config examples/debug/crdb.edg --break-on-error
```

Step the seeding rather than the run, for when the generated data is what looks wrong:

```sh
edg debug --driver pgx --config examples/debug/crdb.edg --sections up,seed
```

Break on a line rather than a name, which is the only option for an `if` or `match`, since those have no name:

```sh
edg debug --driver pgx --config examples/debug/crdb.edg --break 48
```

## In VS Code

With the edg extension installed, open `crdb.edg` and press `F5`: breakpoints in the gutter, step buttons, and the variables and watch panes. Conditional breakpoints and breakpoints by query name both work.

```json
{
  "type": "edg",
  "request": "launch",
  "name": "Debug refunds",
  "config": "${workspaceFolder}/examples/debug/crdb.edg",
  "iterations": 1,
  "args": ["--rng-seed", "1"]
}
```

## Teardown

```sh
edg deseed --driver pgx --config examples/debug/crdb.edg
edg down   --driver pgx --config examples/debug/crdb.edg
```

## What the debugger won't show you

One worker, no load. Contention, lock waits and retry-under-load behaviour don't reproduce under a debugger - for those, run the workload for real with `--errors` and read the stats.

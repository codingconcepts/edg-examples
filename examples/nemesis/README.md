# Nemesis

A balance-transfer workload run against a CockroachDB cluster while partitioning the nodes, killing one and skewing a clock. The `expect` block holds the invariants no fault is allowed to break.

## What it does

| Stage | What happens |
|---|---|
| `warm` (30s) | Healthy. Baseline. |
| `chaos` (3m) | A 30s network partition, a node killed, then a 10s clock skew once the cluster has re-replicated. |
| `recover` (60s) | Healthy, so the final read runs against a converged cluster. |

```edg
nemesis(namespace: 'crdb', selector: 'app.kubernetes.io/name=cockroachdb') {
  partition(start: 45s, duration: 30s, shape: 'halves')
  kill(start: 1m45s, nodes: 1)

  wait(query: underreplicated, start: 15s, interval: 5s, timeout: 5m) underreplicated == 0

  clock(start: 10s, duration: 30s, offset: '-10s')
}
```

## The files

| File | What it holds |
|---|---|
| [bank.edg](bank.edg) | The workload: schema, seed, transfers, invariants, and the `underreplicated` query the waits poll. No stages, no faults. |
| [crdb.edg](crdb.edg) | Partition, kill, clock. The schedule above. |
| [crdb_upgrade.edg](crdb_upgrade.edg) | A rolling version bump through `kubectl set image`. |
| [crdb_upgrade_helm.edg](crdb_upgrade_helm.edg) | The same bump through `helm upgrade`. |

Each of the three `include 'bank.edg'`. Pass one of them to `--config`.

## The wait gate

How long re-replication takes can't be written down in advance, and a clock skew on a cluster still moving ranges tests nothing. `wait` polls until the condition holds; `start` on the fault below it is measured from there, not from the start of the run.

The wait's own `start: 15s` is measured from the `kill` above it, and is as load-bearing as the condition: for a few seconds after a kill every range still looks replicated, so a wait that polls immediately opens its gate on stale state.

A poll that errors is a retry. If the condition is still false at `timeout`, the run fails and the faults after the wait never land.

## Upgrading mid-run

[crdb_upgrade.edg](crdb_upgrade.edg) runs the same workload and invariants through a rolling restart:

```edg
nemesis(namespace: 'crdb', selector: 'app.kubernetes.io/name=cockroachdb') {
  upgrade(statefulset: 'cockroachdb', image: 'cockroachdb/cockroach:v25.3.0', start: 45s, timeout: 6m)

  wait(query: upgraded('v25.3.0'), start: 15s, interval: 5s, timeout: 5m) stale == 0

  wait(query: underreplicated, start: 15s, interval: 5s, timeout: 5m) underreplicated == 0

  kill(start: 15s, nodes: 1)
}
```

`upgrade` runs `kubectl set image` and waits for the rollout, which needs `get` and `patch` on `statefulsets` in [job.yaml](job.yaml). The two waits gate the kill on the cluster being whole again on the new version.

Kubernetes calls the rollout done once the pods are ready, which a node that restarted on the old binary also satisfies. `upgraded` asks the cluster instead, counting nodes whose `tag` isn't the version passed to it:

```edg
upgraded(type: query) `SELECT count(*) AS stale
  FROM crdb_internal.kv_node_status
  WHERE tag != $1`
```

The version goes in at the wait rather than in the statement, so the same definition gates a second upgrade later in the schedule.

The chaos stage is 8m here rather than 3m, with the 6m `timeout` under it: a run that ends mid-rollout reads `conservation` against a half-upgraded cluster, and a rollout that stalls past 6m fails instead.

`container` narrows the move to one container, for a pod with a sidecar that shouldn't follow the database onto the new image. The default is every container:

```edg
upgrade(statefulset: 'cockroachdb', image: 'cockroachdb/cockroach:v25.3.0', container: 'db', start: 45s, timeout: 6m)
```

`updateStrategy.rollingUpdate.partition: 2` in the chart values moves only `cockroachdb-2`, leaving two versions serving the same transfers — `conservation` then checks that a mixed-version cluster agrees with itself.

An upgrade doesn't roll back. Reset the cluster yourself before the next run.

### Through Helm

[crdb_upgrade_helm.edg](crdb_upgrade_helm.edg) is the same bump through `helm upgrade --reuse-values --wait`:

```edg
nemesis(namespace: 'crdb', selector: 'app.kubernetes.io/name=cockroachdb') {
  upgrade(release: 'cockroachdb', chart: 'cockroachdb/cockroachdb', version: '16.0.0', set: 'image.tag=v25.3.0', start: 45s, timeout: 6m)

  wait(query: underreplicated, start: 15s, interval: 5s, timeout: 5m) underreplicated == 0

  kill(start: 15s, nodes: 1)
}
```

`--reuse-values` keeps what's installed, so only what `set` names changes. Pin `version`, or two runs of the file are different tests.

Run one of the two files against a cluster, not both: `kubectl set image` leaves Helm's record disagreeing with what's deployed, and the next `--reuse-values` upgrade puts the old image back.

Needs `helm` on the container's `PATH` — in the published image after `v6.13.0`, otherwise mount a binary and point `--nemesis-helm` at it.

### One node at a time, and the grace it gets

Neither `upgrade` schedules the restarts itself. Both hand the rollout to something that already does them one node at a time, and the point of the settings below is that a node leaving has long enough to leave cleanly — an upgrade that SIGKILLs a node is a `kill` fault wearing a different name, and the invariants can no longer tell you which one they caught.

Under the v2 operator that's three layers, two of them in [values_cockroachdb.yaml](../cluster/kubernetes/values_cockroachdb.yaml) and one a cluster setting:

| Layer | Setting | Value |
|---|---|---|
| CockroachDB | `server.shutdown.initial_wait` | `15s` |
| CockroachDB | `server.shutdown.connections.timeout` | `25s` |
| Pod | `terminationGracePeriodSeconds` | `60` |
| Cluster | `rollingRestartDelay` | `30s` |

The first two are the drain and are set in [Requirements](#requirements) above, not by the chart. A node told to stop keeps serving for `initial_wait` while the rest of the cluster stops routing to it, then has `connections.timeout` to finish the sessions it still holds. 40s total, inside the 60s grace period, so the kubelet never arrives mid-drain. The operator's own default for that grace is 2700s — a drain that wedges would stall the rollout for 45 minutes instead of failing inside the fault's `timeout`.

`rollingRestartDelay` is the pause before the next node goes, the operator's `minReadySeconds`. One moves at a time regardless: the operator restarts `CrdbNode` objects in sequence, and the chart ships a PodDisruptionBudget with `minAvailable` one below the node count. On the StatefulSet path the same two come from `minReadySeconds` and `updateStrategy.rollingUpdate`, which is why that chart's values need the same treatment.

Three nodes and one down per restart means every range is one replica short for as long as each node takes. `rollingRestartDelay` is what gives those ranges time to re-replicate before the next one leaves, and it's why the `wait` below the upgrade gates the `kill` on `underreplicated == 0` rather than firing on a timer.

### The RBAC

Prefer the StatefulSet path for the RBAC. Helm 3 rewrites the release Secret and three-way merges every resource the chart renders, so the ServiceAccount needs write verbs on `secrets` and on every kind the chart ships — and the next chart version can add one the Role doesn't cover, failing partway through a rolling restart. A chart shipping a Role needs more still, since Kubernetes refuses to create a Role granting permissions the creator doesn't hold. That lands on `cluster-admin`, which [job.yaml](job.yaml) doesn't grant.

## The invariants

```edg
expect {
  conservation `SELECT COALESCE(SUM(balance), 0)::INT8 AS total FROM account` total == accounts * initial_balance
  no_lost_rows `SELECT COUNT(*) AS n FROM account` n == accounts
  no_overdrafts `SELECT COUNT(*) AS n FROM account WHERE balance < 0` n == 0
  error_rate < 40
  info_rate < 40
}
```

`conservation` is the strictest: every transfer debits and credits inside one transaction, so the total can only move if the database applied half of one.

The `::INT8` isn't decoration. `SUM` over an `INT8` column returns a `DECIMAL`, which arrives as a string, and comparing a string to a number is an error rather than a `false` — without the cast the check never runs.

`error_rate < 40` is loose on purpose. Errors are the expected outcome under a partition and a run with none means the faults never landed; the ceiling only checks the workload kept making progress. It measures the faults only while contention isn't producing errors of its own — narrow the default `ACCOUNTS` and serializable retries alone blow through 40.

`info_rate` is the share that are indeterminate: a commit that timed out mid-partition may have applied. They're counted inside the error figures too, so the two ceilings overlap.

## Requirements

A Kubernetes cluster running CockroachDB with [Chaos Mesh](https://chaos-mesh.org). The `infra/k3d_*.sh` scripts build one, in this order — see [infra/README.md](../../infra/README.md):

```sh
infra/k3d_mirror.sh

docker build -t localhost:5000/codingconcepts/edg:dev --build-arg VERSION=dev ../edg
docker push localhost:5000/codingconcepts/edg:dev

infra/k3d_prefetch.sh
infra/k3d_cluster.sh
infra/k3d_chaos.sh
```

Then CockroachDB. The schedules here name the `crdb` namespace, not the `cockroach-ns` that [cluster/kubernetes](../cluster/kubernetes/) uses:

```sh
helm repo add cockroachdb-v2 https://charts.cockroachdb.com/v2 --force-update
helm repo update cockroachdb-v2

# helm pull --untar refuses a directory that already exists, so clear it first.
rm -rf infra/kubernetes/crdb
helm pull cockroachdb-v2/cockroachdb-operator-chart --version 1.1.0 --untar --untardir infra/kubernetes/crdb

kubectl apply --server-side --force-conflicts -f infra/kubernetes/crdb/cockroachdb-operator-chart/manifests/crds

helm upgrade --install crdb-operator infra/kubernetes/crdb/cockroachdb-operator-chart \
  -n crdb --create-namespace --wait --timeout 10m \
  --set cloudRegion=local

helm upgrade --install cockroachdb cockroachdb-v2/cockroachdb-chart --version 26.3.1 \
  -n crdb --wait --timeout 10m \
  -f examples/cluster/kubernetes/values_cockroachdb.yaml \
  --set 'cockroachdb.crdbCluster.regions[0].namespace=crdb' \
  --set 'cockroachdb.crdbCluster.image.name=cockroachdb/cockroach:v26.3.0'

kubectl -n crdb wait --for=create crdbcluster/cockroachdb --timeout=120s
kubectl -n crdb wait --for=condition=Initialized crdbcluster/cockroachdb --timeout=10m
kubectl -n crdb wait --for=jsonpath='{.status.readyNodes}=3' crdbcluster/cockroachdb --timeout=10m

cockroach sql --insecure --host localhost:26257 -e "
  SET CLUSTER SETTING server.shutdown.initial_wait = '15s';
  SET CLUSTER SETTING server.shutdown.connections.timeout = '25s';
"
```

The first `--set` is required. `regions[0].namespace` in the values file is `cockroach-ns`, and it's what builds the join address — leave it and every pod dials `cockroachdb-join.cockroach-ns.svc.cluster.local`, which doesn't resolve. One node self-initializes, the rest log `no such host` forever, and `readyNodes` sticks at 1.

The second installs a patch below the chart's own `v26.3.1` so the upgrade schedule has somewhere to bump to. CockroachDB doesn't downgrade. Drop it if you're not running that schedule.

`k3d cluster delete local` removes the lot.

Pin the Chaos Mesh version. The nemesis renders `chaos-mesh.org/v1alpha1` objects against the CRD schemas that chart installs. `CHAOS_MESH_VERSION` overrides the pin, and has to match what [k3d_prefetch.sh](../../infra/k3d_prefetch.sh) mirrored.

`k3d_chaos.sh` exists rather than a bare `helm install` because of `chaosDaemon.socketPath`: k3s keeps its containerd socket at `/run/k3s/containerd/containerd.sock`, not the chart's default. Without the override the pods look healthy, every `partition` fails with `unable to flush ip sets for pod`, the NetworkChaos object wedges on its finalizer, and the `kubectl delete` that would clean it up hangs. The run reports faults injected and the database never notices one.

Three nodes minimum: a `halves` partition then leaves one side with quorum and one without.

## Running it

`--nemesis` arms the block; without it the run warns and injects nothing. `--nemesis-dry-run` resolves the pods and logs every fault without applying any, which is the way to check the schedule against your pod names:

```sh
edg all \
  --driver pgx \
  --config examples/nemesis/crdb.edg \
  --url "postgres://root@localhost:26257?sslmode=disable" \
  --tui \
  --pause \
  --nemesis \
  --nemesis-dry-run
```

Then for real:

```sh
edg all \
  --driver pgx \
  --config examples/nemesis/crdb.edg \
  --url "postgres://root@localhost:26257?sslmode=disable" \
  --tui \
  --pause \
  --nemesis
```

Or the upgrade schedule, which rolls the image from `v26.3.0` to `v26.3.1` mid-run:

```sh
edg all \
  --driver pgx \
  --config examples/nemesis/crdb_upgrade_helm.edg \
  --url "postgres://root@localhost:26257?sslmode=disable" \
  --max-conn-lifetime 15s \
  --max-conn-lifetime-jitter 5s \
  --tui \
  --pause \
  --nemesis \
  --nemesis-dry-run
```

And for real:

```sh
edg all \
  --driver pgx \
  --config examples/nemesis/crdb_upgrade_helm.edg \
  --url "postgres://root@localhost:26257?sslmode=disable" \
  --max-conn-lifetime 15s \
  --max-conn-lifetime-jitter 5s \
  --tui \
  --pause \
  --nemesis
```

`--nemesis-dry-run` resolves the pods and logs `nemesis upgrade started` and `nemesis upgrade complete` like a real run, but returns before shelling out to `helm`. If the schedule looks like it ran and the pods never moved, that flag is still on the command.

The two lifetime flags are the client half of the drain. They default to 30 minutes, longer than the whole run, so a connection opened against the node being restarted stays on it until the server closes it at the end of `server.shutdown.connections.timeout` — the drain works and the workload still sees every connection break. Recycling them inside the 15s `initial_wait` moves the pool off a draining node under its own steam, which is what the setting is for. The errors the schedule is actually measuring are the ones left after that.

Leaves the cluster on the new image, pass or fail. Reinstall it before the next run.

[crdb_upgrade.edg](crdb_upgrade.edg) won't run against this cluster. It re-images a StatefulSet through `kubectl set image`, and the v2 operator has none — it manages `CrdbNode` objects, so the fault fails at startup with `no statefulset "cockroachdb" in namespace "crdb"`. That file needs a cluster from the older StatefulSet chart.

Run it from inside the cluster, as a Job. From outside you reach the database through a `Service`, which load-balances onto whichever node is still healthy and hides the fault.

## As a Job

[job.yaml](job.yaml) holds a ServiceAccount with the RBAC to list pods and apply Chaos Mesh objects, a PVC for the history, and the Job. Everything lands in `crdb`, beside the pods the faults injure.

Its Role covers the schedules in this directory. For your own, generate one rather than trimming this by hand:

```sh
edg nemesis rbac --config examples/nemesis/crdb.edg > examples/nemesis/rbac.yaml
```

It grants the Chaos Mesh kinds the faults create, the `delete` and `list` the end-of-run sweep needs on the kinds they don't, and `statefulsets` for an `upgrade`. A `release` upgrade is the exception — those permissions follow the chart.

The config comes from a ConfigMap. `include` resolves against the directory of the file it's written in, which is the mount, so the workload goes in beside the schedule:

```sh
kubectl -n crdb create configmap edg-config \
  --from-file=bank.edg=examples/nemesis/bank.edg \
  --from-file=crdb.edg=examples/nemesis/crdb.edg
kubectl apply -f examples/nemesis/job.yaml
kubectl -n crdb logs -f job/edg-nemesis
```

For an upgrade schedule, add it to the ConfigMap and point the Job's `--config` at it:

```sh
kubectl -n crdb create configmap edg-config \
  --from-file=bank.edg=examples/nemesis/bank.edg \
  --from-file=crdb_upgrade.edg=examples/nemesis/crdb_upgrade.edg
```

Add `--max-conn-lifetime 15s` and `--max-conn-lifetime-jitter 5s` to the Job's `edg all` as well, for the reason above. They're off the manifest by default because [crdb.edg](crdb.edg) is the schedule it ships with, and a partition or a kill gives the pool no drain to recycle into.

The Job runs `edg all`, so it creates the schema, seeds, runs under the faults and drops the table on the way out — delete the Job and apply it again to rerun. The `expect` block decides the exit code, and `backoffLimit: 0` keeps a failure failed instead of replaying the chaos over half-torn-down data.

It builds its own `--nodes` list: the v2 operator gives each pod a random suffix, and the set changes the moment `kill` recycles one. It looks the pods up by the label the nemesis targets and addresses them through the headless service.

That lookup needs `kubectl`, as does the nemesis, so `image:` has to be a tag carrying it — after `v6.10.0`. Pin it to a release, or two runs of the same manifest aren't the same test.

The Job's pod is gone by the time you want the history, so mount the PVC on a throwaway pod:

```sh
kubectl -n crdb run edg-history --restart=Never --image=busybox:1.37 \
  --overrides='{"spec":{"containers":[{"name":"edg-history","image":"busybox:1.37","command":["sleep","3600"],"volumeMounts":[{"name":"h","mountPath":"/history"}]}],"volumes":[{"name":"h","persistentVolumeClaim":{"claimName":"edg-history"}}]}}'

kubectl -n crdb cp edg-history:/history/nemesis.ndjson nemesis.ndjson
kubectl -n crdb cp edg-history:/history/nemesis.json nemesis.json
kubectl -n crdb delete pod edg-history
```

If your cluster differs, change the namespace and selector in [crdb.edg](crdb.edg) and the `--nodes` URLs in the manifest together, or a partition lands on nodes no worker is connected to.

## Node pinning

`--nodes` gives each pod its own pool of workers, with no failover between them, so a `halves` partition leaves some workers on the side without quorum and their errors trace to one side of the split. On a single pool against `cockroachdb-0`, a partition isolating `cockroachdb-2` changes nothing and the run reports a healthy cluster.

The URLs are pod addresses from the headless service — the same pods the `selector` injures. A `Service` URL would undo the pinning.

The flag only pins workers. The schema, seed, `expect` block and downtime probe run on `--url`; the command above passes none, so they use the first node in the list.

It's for a config like this one, which declares no targets. A config with targets pins per target:

```edg
target crdb(nodes: env('CRDB_NODES'), driver: 'pgx', config: 'crdb.edg')
target yugabyte(nodes: env('YB_NODES'), driver: 'pgx', config: 'crdb.edg')
```

## Watching it run

Add `--tui` and the Downtime page carries the schedule: a row per fault, a marker on the one running, and the errors and downtime each cost. The faults still to come are listed as pending, so a long run shows how far through the schedule it is without reading the log.

```
  nemesis phases
     PHASE                        STATE     ERRORS   DOWNTIME
     partition/halves crdb/app=db done          41      12.4s
  ▶  kill crdb/app=db             active       103        31s
     wait                         pending        -          -
     clock crdb/app=db            pending        -          -
```

## Reading the result

The `DOWNTIME` column and `Downtime:` summary line are where the faults show up: how long the database was uncontactable, in how many outages, at what availability. The partition should be plain there, with a second shorter outage for the killed node.

An `INFO` column and `Indeterminate:` line appear once anything comes back whose fate is unknown — never on a healthy run, always under a partition. The number is a share of `ERRORS`, not a slice out of it.

A run that passes with 15% errors and 40 seconds of downtime is a good result: the cluster lost availability, which it must under a partition, and lost no money.

## Recording the operations

`conservation` proves the total survived, not what happened on the way: whether a read saw an uncommitted balance, or two transfers read the same balance and both wrote it back.

`--history` writes every operation as it happens, one JSON object per line, in the shape a consistency checker reads. Each appears twice, once on send and once on outcome, so overlapping operations are visible as overlapping:

```sh
edg all \
  --driver pgx \
  --config examples/nemesis/crdb.edg \
  --nodes "postgres://root@cockroachdb-0.cockroachdb:26257?sslmode=disable,postgres://root@cockroachdb-1.cockroachdb:26257?sslmode=disable,postgres://root@cockroachdb-2.cockroachdb:26257?sslmode=disable" \
  --nemesis \
  --history nemesis.ndjson
```

A transaction is one operation, with its reads and writes as the value. Retries appear as separate attempts, each with its own `attempt` number, since an earlier one reached the database too.

With `--nodes`, each record carries the pod that served it in a `node` field, so an anomaly reads against which side of the partition it was on.

Two lines per operation gets big fast on eight workers. Leave the flag off for runs that don't need it.

## The fault timeline

`--results nemesis.json` records when each fault landed and healed, under `jepsen.nemesis`:

```json
{ "at": "2026-12-15T14:02:00Z", "action": "inject", "fault": "partition/halves", "target": "crdb/app=cockroachdb" }
```

The availability figures sit beside it on each target's `downtime`. `--check` adds the checker's verdict on the history to the same block and exits non-zero on an anomaly. See [the jepsen example](../jepsen/).

## Cleaning up

Faults heal themselves and the run deletes what it created. An `upgrade` is the exception: no object to sweep, and the cluster stays on the new version. If a run is killed outright, sweep the leftovers:

```sh
kubectl get networkchaos,podchaos,timechaos -A -l app.kubernetes.io/managed-by=edg
```

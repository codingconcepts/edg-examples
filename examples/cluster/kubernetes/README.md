# Cluster (Kubernetes)

## Images

The cluster pulls through a local registry rather than Docker Hub, so a run
doesn't fail halfway through on a rate limit or a TLS timeout. Once, on this
machine:

```sh
infra/k3d_mirror.sh
```

Then push the images in. Anything already in your Docker cache is pushed
without being pulled again:

```sh
infra/k3d_prefetch.sh
```

It fails loudly if [edg.yaml](edg.yaml) or [job.yaml](../../nemesis/job.yaml)
names an image it doesn't mirror, which is the error you want rather than an
`ImagePullBackOff` ten minutes into a run. `FORCE=1` re-pulls everything when
a tag has moved.

## Kubernetes

```sh
infra/k3d_cluster.sh
```

That wraps `k3d cluster create` with the ports the examples need — 26257 for
SQL, 8080 for the console, 3001 for the coordinator — and points containerd at
the mirror via [registries.yaml](../../../infra/registries.yaml).

## CockroachDB

```sh
helm repo add cockroachdb-v2 https://charts.cockroachdb.com/v2 --force-update
helm repo update cockroachdb-v2

# helm pull --untar refuses a directory that already exists, so clear it first.
rm -rf infra/kubernetes/crdb
helm pull cockroachdb-v2/cockroachdb-operator-chart --version 1.1.0 --untar --untardir infra/kubernetes/crdb

kubectl apply --server-side --force-conflicts -f infra/kubernetes/crdb/cockroachdb-operator-chart/manifests/crds

helm upgrade --install crdb-operator infra/kubernetes/crdb/cockroachdb-operator-chart \
  -n cockroach-ns --create-namespace --wait --timeout 10m \
  --set cloudRegion=local

kubectl -n cockroach-ns rollout status deployment/cockroach-operator --timeout=10m

helm upgrade --install cockroachdb cockroachdb-v2/cockroachdb-chart --version 26.3.1 \
  -n cockroach-ns --wait --timeout 10m \
  -f examples/cluster/kubernetes/values_cockroachdb.yaml

kubectl -n cockroach-ns wait --for=create crdbcluster/cockroachdb --timeout=120s
kubectl -n cockroach-ns wait --for=condition=Initialized crdbcluster/cockroachdb --timeout=10m
kubectl -n cockroach-ns wait --for=jsonpath='{.status.readyNodes}=3' crdbcluster/cockroachdb --timeout=10m
```

Change `cockroachdb.crdbCluster.regions[0].nodes` in
[values_cockroachdb.yaml](values_cockroachdb.yaml) to run more or fewer
database nodes; the final `wait` above polls for whatever you set.

Then the drain settings, which are cluster-wide state rather than chart values:

```sh
cockroach sql --insecure --host localhost:26257 -e "
  SET CLUSTER SETTING server.shutdown.initial_wait = '15s';
  SET CLUSTER SETTING server.shutdown.connections.timeout = '25s';
"
```

A node told to stop keeps serving for `initial_wait` while it drops out of
load balancing, then has `connections.timeout` to finish the sessions it still
holds. The 40s total sits inside the 60s `terminationGracePeriodSeconds` the
values file sets, so a node that drains cleanly is never SIGKILLed partway.

## Create the coordination database

The coordinator migrates its own tables but won't create the database, so this
has to exist before the pods start.

```sh
cockroach sql --insecure --host localhost:26257 -e "CREATE DATABASE IF NOT EXISTS edg_cluster"
```

## Deploy the coordinator and agents

```sh
kubectl apply -f examples/cluster/kubernetes/edg.yaml

kubectl -n edg-ns rollout status deployment/edg-coordinator --timeout=5m
kubectl -n edg-ns rollout status deployment/edg-agent --timeout=5m
```

Check the agents

```sh
edg cluster agents | jq
```

## Run

`--url` is executed by the agents, inside the cluster, so it names the
CockroachDB service rather than `localhost`. `--coordinator-url` defaults to
`http://localhost:3001`, which is the port k3d mapped above.

```sh
edg cluster submit \
  --url "postgres://root@cockroachdb-public.cockroach-ns:26257/defaultdb?sslmode=disable" \
  --config examples/cluster/crdb.edg \
  --duration 2m \
  --workers 5 \
  --stream
```

```sh
edg cluster status
```

## Scale the agents

`--workers` is per agent, so replicas multiply concurrency; seed counts and
stage QPS are cluster-wide and get divided across whatever claimed the job.

```sh
kubectl -n edg-ns scale deployment/edg-agent --replicas=5
kubectl -n edg-ns rollout status deployment/edg-agent --timeout=5m

edg cluster agents
```

Scaling mid-job works too: the coordinator watches the agent count and
redistributes per-agent QPS when it changes, so a job pinned at 500 QPS holds
500 QPS while you double the pods under it.

To model more than one region, copy the `edg-agent` Deployment in
[edg.yaml](edg.yaml) under a new name with a different `--region`, then target
it with `edg cluster submit --regions`.

## Teardown

Reset the coordination tables but keep the cluster:

```sh
edg cluster reset --crdb-url "postgres://root@localhost:26257/edg_cluster?sslmode=disable"
```

Remove everything:

```sh
k3d cluster delete local
```

# infra

Databases for the examples to run against.

The `compose_*.yml` files are one engine each, started directly:

```sh
docker compose -f infra/compose_crdb.yml up -d
docker exec -it node1 cockroach init --insecure
```

The `k3d_*.sh` scripts build the Kubernetes cluster that
[cluster/kubernetes](../examples/cluster/kubernetes/) and
[nemesis](../examples/nemesis/) need, in this order:

| Script | What it does |
|---|---|
| `k3d_mirror.sh` | Creates the local registry. Once per machine; survives `k3d cluster delete`. |
| `k3d_prefetch.sh` | Pushes every image the examples need into it. |
| `k3d_cluster.sh` | Creates the cluster, pulling through the mirror. |
| `k3d_chaos.sh` | Installs Chaos Mesh, for the nemesis faults. |

## Why the mirror

k3d nodes don't share the host's Docker image cache, so a fresh cluster
re-pulls everything from Docker Hub — images you already have. That makes a
run fail on a rate limit, or on the TLS timeouts the daemon starts returning
when Docker Hub is having a bad day, and it fails *partway*: the cluster comes
up, CockroachDB comes up, and then one DaemonSet pod sits in `ImagePullBackOff`
behind a sandbox image that won't fetch.

`k3d_prefetch.sh` pushes what's already local into a registry on this machine,
and [registries.yaml](registries.yaml) points containerd at it for `docker.io`,
`ghcr.io` and `cr.chaos-mesh.dev`. After the first run the cluster builds with
no registry traffic at all.

It only mirrors what it can fetch once, so the first run still needs a network.

Both knobs are env vars:

```sh
IMAGES="docker.io/library/redis:7.4" infra/k3d_prefetch.sh  # add your own
FORCE=1 infra/k3d_prefetch.sh                               # a tag has moved
```

The script reads the `image:` out of
[edg.yaml](../examples/cluster/kubernetes/edg.yaml) and
[job.yaml](../examples/nemesis/job.yaml) and refuses to run if it doesn't
mirror one of them, so bumping a manifest without bumping `EDG_VERSION` is an
error up front rather than an `ImagePullBackOff` later.

## Images you build yourself

[job.yaml](../examples/nemesis/job.yaml) names `codingconcepts/edg:dev`, which
Docker Hub has never heard of: an `upgrade` naming a Helm release shells out
to `helm`, which the published `v6.13.0` image doesn't carry. Build it from
the edg checkout beside this one, after `k3d_mirror.sh` and before
`k3d_prefetch.sh`, which then finds the tag already mirrored and skips it:

```sh
docker build -t localhost:5000/codingconcepts/edg:dev --build-arg VERSION=dev ../edg
docker push localhost:5000/codingconcepts/edg:dev
```

Any image of your own goes the same way. The mirrored name is the manifest's
`image:` with `localhost:5000/` in front, and `docker.io/` dropped if it had
one — that's the path containerd asks the mirror for once
[registries.yaml](registries.yaml) has redirected it.

The Helm charts are still fetched over the network. The CockroachDB operator
chart lands in `infra/kubernetes/crdb/`, which is gitignored.

Compose doesn't use the mirror. Those images go through the Docker daemon,
which already has its own cache.

## Why the resolv.conf

[resolv.conf](resolv.conf) is mounted into the nodes so pods don't inherit the
host's DNS search domain. A home router hands one out — `broadband`, `lan`,
whatever — and kubelet copies it into every pod.

With `options ndots:5`, a four-dot name like
`cockroachdb-join.cockroach-ns.svc.cluster.local` gets each search domain
appended before the name is tried as-is. The cluster-local ones NXDOMAIN
instantly. The router's one is forwarded upstream and blackholed, so it takes
about twelve seconds to time out — longer than CockroachDB's join RPC waits.

The symptom is a cluster that sits at one ready node forever while
`kubectl get pods` shows all three Running, and
`wait --for=jsonpath='{.status.readyNodes}=3'` eventually times out. The logs
show `lookup cockroachdb-join...: i/o timeout` even though `getent hosts` from
inside the same pod resolves the name fine.

## Why k3d_chaos.sh rather than a bare helm install

chaos-daemon rewrites a pod's network by talking to the container runtime, and
k3s keeps its containerd socket at `/run/k3s/containerd/containerd.sock` rather
than the chart's default. Install without that override and the pods look
healthy, but every `partition` fails with `unable to flush ip sets for pod`,
the NetworkChaos object wedges on its finalizer, and the `kubectl delete` that
should clean it up hangs. The run reports faults injected; the database never
notices one.

#!/usr/bin/env bash
#
# Create the local registry the k3d cluster pulls through. Images you already
# have on this machine get pushed into it by k3d_prefetch.sh, so a cluster
# created with k3d_cluster.sh comes up without touching Docker Hub.
#
# Run this once. It survives `k3d cluster delete`.

set -euo pipefail

# k3s wants more inotify than the Rancher Desktop VM ships with, and three
# CockroachDB nodes plus Chaos Mesh is enough to hit the default.
docker run --rm --privileged --pid=host alpine:3 \
  nsenter -t 1 -m -u -n -i sh -c \
  "sysctl -w fs.inotify.max_user_instances=1024 fs.inotify.max_user_watches=1048576"

mkdir -p ~/.local/share/k3d-registries/mirror

if k3d registry list mirror >/dev/null 2>&1; then
  echo "Registry k3d-mirror already exists."
else
  k3d registry create mirror -p 5000 \
    -v ~/.local/share/k3d-registries/mirror:/var/lib/registry
fi

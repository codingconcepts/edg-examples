#!/usr/bin/env bash
#
# Spin up the k3d cluster the Kubernetes examples run against, pulling through
# the local mirror so nothing depends on Docker Hub being reachable.
#
# Ports: 26257 CockroachDB SQL, 8080 its console, 3001 the edg coordinator.
#
# resolv.conf keeps the host's DNS search domain out of the pods, without
# which CockroachDB's nodes can't find each other. See the file for why.

set -euo pipefail

k3d cluster create local \
  --registry-use k3d-mirror:5000 \
  --registry-config "$(dirname "$0")/registries.yaml" \
  --api-port 6550 \
  -p "26257:26257@loadbalancer" \
  -p "8080:8080@loadbalancer" \
  -p "3001:3001@loadbalancer" \
  --agents 2 \
  --runtime-ulimit nofile=1048576:1048576 \
  --volume "$(cd "$(dirname "$0")" && pwd)/resolv.conf:/etc/k3d-resolv.conf@all" \
  --k3s-arg "--resolv-conf=/etc/k3d-resolv.conf@all" \
  --k3s-node-label "topology.kubernetes.io/region=local@server:0" \
  --k3s-node-label "topology.kubernetes.io/region=local@agent:0" \
  --k3s-node-label "topology.kubernetes.io/region=local@agent:1" \
  --k3s-node-label "topology.kubernetes.io/zone=a@server:0" \
  --k3s-node-label "topology.kubernetes.io/zone=b@agent:0" \
  --k3s-node-label "topology.kubernetes.io/zone=c@agent:1" \
  --k3s-arg "--kubelet-arg=eviction-hard=nodefs.available<2%@all" \
  --k3s-arg "--kubelet-arg=eviction-minimum-reclaim=nodefs.available=500Mi@all"

kubectl config use-context k3d-local

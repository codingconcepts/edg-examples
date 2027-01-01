#!/usr/bin/env bash
#
# Install Chaos Mesh, which examples/nemesis drives to partition the cluster,
# kill a node and skew a clock.
#
# The socketPath is load-bearing on k3d. chaos-daemon talks to the container
# runtime directly to rewrite a pod's network, and k3s keeps its containerd
# socket somewhere other than the chart's default. With the default, every
# NetworkChaos fails to apply with "unable to flush ip sets for pod", the
# object wedges on its finalizer, and `kubectl delete` hangs on it.

set -euo pipefail

CHAOS_MESH_VERSION="${CHAOS_MESH_VERSION:-2.8.10}"

helm repo add chaos-mesh https://charts.chaos-mesh.org >/dev/null
helm repo update chaos-mesh >/dev/null

helm upgrade --install chaos-mesh chaos-mesh/chaos-mesh \
  --namespace chaos-mesh \
  --create-namespace \
  --version "${CHAOS_MESH_VERSION}" \
  --set chaosDaemon.runtime=containerd \
  --set chaosDaemon.socketPath=/run/k3s/containerd/containerd.sock \
  --wait

kubectl -n chaos-mesh get pods

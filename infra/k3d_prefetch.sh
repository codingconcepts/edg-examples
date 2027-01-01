#!/usr/bin/env bash
#
# Pull every image the Kubernetes examples need and push it into the local
# k3d registry, so a run works offline and survives a flaky Docker Hub.
#
# Anything already in the local Docker cache is pushed without pulling, which
# is the point: you have these images, the cluster just can't see them.
#
# An example adds its own images through IMAGES, whitespace-separated:
#
#   IMAGES="docker.io/library/redis:7.4" infra/k3d_prefetch.sh
#
# FORCE=1 re-pulls and re-pushes everything, for when a tag has moved.

set -euo pipefail

REGISTRY="${REGISTRY:-localhost:5000}"

# The CockroachDB chart ships the matching database image, so the two move
# together. Change these and the README's helm --version flags together.
CRDB_CHART_VERSION="${CRDB_CHART_VERSION:-26.3.1}"
CRDB_OPERATOR_VERSION="${CRDB_OPERATOR_VERSION:-v1.1.0}"

# examples/nemesis installs at this tag and upgrades to CRDB_CHART_VERSION
# mid-run, so both have to be in the mirror.
CRDB_UPGRADE_FROM="${CRDB_UPGRADE_FROM:-26.3.0}"
CHAOS_MESH_VERSION="${CHAOS_MESH_VERSION:-2.8.10}"

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

EXTRA_IMAGES="${IMAGES:-}"

IMAGES=(
  # CockroachDB, as the operator chart deploys it.
  docker.io/cockroachdb/cockroach:v${CRDB_CHART_VERSION}
  docker.io/cockroachdb/cockroach:v${CRDB_UPGRADE_FROM}
  docker.io/cockroachdb/cockroachdb-operator-v2:${CRDB_OPERATOR_VERSION}
  docker.io/cockroachdb/cockroachdb-init-container:${CRDB_OPERATOR_VERSION}
  docker.io/cockroachdb/cockroachdb-cert-reloader:${CRDB_OPERATOR_VERSION}

  # k3s pulls these itself on first boot.
  docker.io/rancher/klipper-helm:v0.9.10-build20251111
  docker.io/rancher/klipper-lb:v0.4.13
  docker.io/rancher/local-path-provisioner:v0.0.32
  docker.io/rancher/mirrored-coredns-coredns:1.13.1
  docker.io/rancher/mirrored-library-busybox:1.36.1
  docker.io/rancher/mirrored-library-traefik:3.5.1
  docker.io/rancher/mirrored-metrics-server:v0.8.0
  docker.io/rancher/mirrored-pause:3.6

  # Chaos Mesh, for examples/nemesis. 2.8 serves these from cr.chaos-mesh.dev
  # rather than ghcr.io, which is why registries.yaml mirrors that host.
  cr.chaos-mesh.dev/chaos-mesh/chaos-mesh:v${CHAOS_MESH_VERSION}
  cr.chaos-mesh.dev/chaos-mesh/chaos-daemon:v${CHAOS_MESH_VERSION}
  cr.chaos-mesh.dev/chaos-mesh/chaos-dashboard:v${CHAOS_MESH_VERSION}
  cr.chaos-mesh.dev/chaos-mesh/chaos-coredns:v0.2.8

  # The throwaway pod examples/nemesis uses to copy the history off its PVC.
  docker.io/library/busybox:1.37
)

IMAGES+=(${EXTRA_IMAGES})

# Images Docker itself needs on the host. k3d never asks the mirror for these,
# because they're what builds the cluster and the mirror in the first place.
HOST_IMAGES=(
  docker.io/rancher/k3s:v1.33.6-k3s1
  ghcr.io/k3d-io/k3d-proxy:5.8.3
  ghcr.io/k3d-io/k3d-tools:5.8.3
  docker.io/library/registry:2
  docker.io/library/alpine:3
)

# The manifests name the edg image they run, so read it off them rather than
# keeping a copy of the version here for the two to drift apart.
MANIFESTS=(
  "${REPO_ROOT}/examples/cluster/kubernetes/edg.yaml"
  "${REPO_ROOT}/examples/nemesis/job.yaml"
)

for manifest in "${MANIFESTS[@]}"; do
  [ -f "${manifest}" ] || continue

  while read -r manifest_image; do
    [ -n "${manifest_image}" ] || continue

    # A bare name is a Docker Hub name, which is what the mirror list spells out.
    qualified="${manifest_image}"
    case "${qualified}" in
      *.*/*|localhost:*/*) ;;
      */*) qualified="docker.io/${qualified}" ;;
      *)   qualified="docker.io/library/${qualified}" ;;
    esac

    if ! printf '%s\n' "${IMAGES[@]}" | grep -qxF "${qualified}"; then
      echo "+++ ${qualified} (from $(basename "${manifest}"))"
      IMAGES+=("${qualified}")
    fi
  done < <(sed -n 's|^ *image: *"\{0,1\}\([^" ]*\)"\{0,1\} *$|\1|p' "${manifest}")
done

# values_cockroachdb.yaml can override the chart's database image. If it does,
# that's the one the cluster runs, so it has to be the one we mirror.
CRDB_VALUES="${REPO_ROOT}/examples/cluster/kubernetes/values_cockroachdb.yaml"

if [ -f "${CRDB_VALUES}" ]; then
  CRDB_VALUES_IMAGE="$(sed -n 's|^ *name: *\(cockroachdb/cockroach:[^ "]*\) *$|\1|p' "${CRDB_VALUES}")"

  if [ -n "${CRDB_VALUES_IMAGE}" ] &&
     ! printf '%s\n' "${IMAGES[@]}" | grep -qxF "docker.io/${CRDB_VALUES_IMAGE}"; then
    echo "${CRDB_VALUES} pins ${CRDB_VALUES_IMAGE}, which isn't in this script's" >&2
    echo "IMAGES list. Add docker.io/${CRDB_VALUES_IMAGE} to it." >&2
    exit 1
  fi
fi

if ! curl -sf "http://${REGISTRY}/v2/" >/dev/null; then
  echo "No registry at ${REGISTRY}. Create it first:"
  echo "  infra/k3d_mirror.sh"
  exit 1
fi

FORCE="${FORCE:-0}"

have_local() {
  [ "${FORCE}" != "1" ] && docker image inspect "$1" >/dev/null 2>&1
}

have_mirrored() {
  local repo="${1%:*}" tag="${1##*:}"
  [ "${FORCE}" != "1" ] && curl -sfI \
    -H 'Accept: application/vnd.oci.image.index.v1+json' \
    -H 'Accept: application/vnd.oci.image.manifest.v1+json' \
    -H 'Accept: application/vnd.docker.distribution.manifest.list.v2+json' \
    -H 'Accept: application/vnd.docker.distribution.manifest.v2+json' \
    "http://${repo}/manifests/${tag}" >/dev/null 2>&1
}

for image in "${HOST_IMAGES[@]}"; do
  if have_local "${image}"; then
    echo "--- ${image} (already local)"
    continue
  fi
  echo "==> ${image}"
  docker pull --quiet "${image}"
done

for image in "${IMAGES[@]}"; do
  # Strip the registry host, keep the repository path, so the mirrored
  # reference resolves to the same path containerd asks for.
  local_image="${REGISTRY}/${image#*/}"

  # The manifest URL wants the repository path without the registry host.
  mirror_path="${REGISTRY}/v2/${image#*/}"

  if have_mirrored "${mirror_path}"; then
    echo "--- ${local_image} (already mirrored)"
    continue
  fi

  if have_local "${image}"; then
    echo "==> ${image} -> ${local_image} (local, push only)"
  else
    echo "==> ${image} -> ${local_image}"
    docker pull --quiet "${image}"
  fi

  docker tag "${image}" "${local_image}"
  docker push --quiet "${local_image}"
done

echo
echo "Registry now holds:"
curl -s "http://${REGISTRY}/v2/_catalog" | tr ',' '\n'

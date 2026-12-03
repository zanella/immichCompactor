#!/bin/bash
set -euo pipefail

HOST_UID_GID="$(id -u):$(id -g)"
BUILDER_CONTAINER=immich-compactor-builder

# Ctrl-C: stop the builder container so the script actually exits
cleanup() {
  docker stop "$BUILDER_CONTAINER" >/dev/null 2>&1 || true
}
trap cleanup INT TERM

# 1. Build the app (quarkus jar + bundled webui) inside a throwaway builder
#    container, so the host only needs docker — no Java/Node/Gradle.
#    --init makes the container forward signals to the build, so Ctrl-C works.
#    The gradle cache lives in a named volume to keep rebuilds fast.
#    The container runs as root for dnf, then chowns the outputs back to the
#    host user so `./gradlew clean` etc. keep working on the host.
docker run --rm --init --name "$BUILDER_CONTAINER" \
  -v "$PWD:/src" \
  -v immich-compactor-build-cache:/root/.gradle \
  -w /src \
  fedora:44 \
  sh -c '
    export JAVA_HOME=/usr/lib/jvm/java-25-openjdk &&
    export PATH="$JAVA_HOME/bin:$PATH" &&
    dnf install -y --setopt=install_weak_deps=False java-25-openjdk-devel nodejs npm &&
    (cd src/main/webui && npm ci) &&
    ./gradlew -Dorg.gradle.java.home="$JAVA_HOME" clean quarkusBuild -x test &&
    chown -R '"$HOST_UID_GID"' /src/build /src/src/main/webui/node_modules
  '

trap - INT TERM

# 2. Build the runtime image; the Dockerfile COPYs build/quarkus-app from step 1
docker build -t immich-compactor .

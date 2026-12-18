#!/bin/sh
set -eu

# On a unified-cgroup host the container sees /sys/fs/cgroup as cgroup2 mounted
# read-only, and dockerd cannot create its child cgroups there.
mount -o remount,rw /sys/fs/cgroup 2>/dev/null || true

mkdir -p /run /var/lib/docker

dockerd >/var/log/dockerd.log 2>&1 &

i=0
until docker info >/dev/null 2>&1; do
    i=$((i + 1))
    if [ "$i" -ge 60 ]; then
        echo "dockerd did not become ready in 60s" >&2
        cat /var/log/dockerd.log >&2
        exit 1
    fi
    sleep 1
done

echo "dockerd ready: server $(docker info --format '{{.ServerVersion}}'), storage $(docker info --format '{{.Driver}}')"

exec "$@"

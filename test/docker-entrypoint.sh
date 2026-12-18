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
        # Exiting here would stop the sandbox a minute after it was created, which
        # reads as "the container came up and then went down" and throws away the
        # only place the failure is visible. Stay up so it can be inspected.
        echo "dockerd did not become ready in 60s; sandbox stays up for debugging" >&2
        cat /var/log/dockerd.log >&2
        break
    fi
    sleep 1
done

# Both lookups are defaulted because a failing substitution in an assignment
# aborts the script under `set -e`, and the sandbox must not die on a status line.
if docker info >/dev/null 2>&1; then
    echo "dockerd ready: server $(docker info --format '{{.ServerVersion}}' 2>/dev/null || echo unknown), storage $(docker info --format '{{.Driver}}' 2>/dev/null || echo unknown)"
else
    echo "dockerd is not responding - do not run install.sh until \`docker info\` works inside" >&2
fi

exec "$@"

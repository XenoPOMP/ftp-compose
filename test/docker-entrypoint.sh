#!/bin/sh
set -eu

# On a unified-cgroup host the container sees /sys/fs/cgroup as cgroup2 mounted
# read-only, and dockerd cannot create its child cgroups there.
mount -o remount,rw /sys/fs/cgroup 2>/dev/null || true

mkdir -p /run /var/lib/docker

# STRICT_SECCOMP=1 makes the nested daemon enforce test/src/strict-seccomp.json as
# its *default* profile, which denies mkdir() so nginx cannot create its /tmp paths
# and exits with "Operation not permitted". That reproduces the situation the
# `seccomp:unconfined` entry in compose.yaml exists to escape; left unset, this
# sandbox is as permissive as the dev host and can never notice a missing fallback.
dockerd_opts=""
case "${STRICT_SECCOMP:-}" in
    1|true|yes) dockerd_opts="--seccomp-profile=/etc/docker/strict-seccomp.json" ;;
esac
if [ -n "$dockerd_opts" ]; then
    echo "nested dockerd uses a strict default seccomp profile ($dockerd_opts)"
fi

# Unquoted deliberately: dockerd_opts is either empty or one flag, and a quoted
# empty value would be passed to dockerd as an argument.
dockerd $dockerd_opts >/var/log/dockerd.log 2>&1 &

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

# Run the command as a child instead of exec-ing it. PID 1 has to stay in this
# script: install.sh exits non-zero when a deploy fails, and if it were PID 1 that
# would stop the sandbox and take the daemon, the app and the logs with it.
"$@" &
cmd=$!

# A SIGKILLed dockerd leaves half-removed records in the persisted
# /var/lib/docker, which shows up on the next run as
# "network project_default is ambiguous (2 matches found on name)".
on_signal() {
    kill "$cmd" 2>/dev/null || true
    pid=$(cat /var/run/docker.pid 2>/dev/null || true)
    if [ -n "$pid" ]; then
        kill -TERM "$pid" 2>/dev/null || true
        j=0
        while kill -0 "$pid" 2>/dev/null && [ "$j" -lt 20 ]; do
            sleep 1
            j=$((j + 1))
        done
    fi
    exit 0
}
trap on_signal TERM INT

status=0
# dash does not run a trap while it is blocked in `wait`, so the child is polled
# from a foreground sleep instead — otherwise a `docker stop` during the deploy
# kills this shell outright and dockerd is SIGKILLed mid-write.
while kill -0 "$cmd" 2>/dev/null; do
    sleep 1
done
wait "$cmd" || status=$?
echo "command exited with status $status; sandbox stays up for inspection" >&2

# Same reason for the keep-alive: a foreground sleep keeps the trap reachable.
while :; do
    sleep 5
done

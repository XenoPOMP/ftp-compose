#!/bin/sh
set -eu

# On a unified-cgroup host the container sees /sys/fs/cgroup as cgroup2 mounted
# read-only, and dockerd cannot create its child cgroups there.
mount -o remount,rw /sys/fs/cgroup 2>/dev/null || true
# GitHub's runners hand the container a cgroup mount that stays read-only even for a
# privileged remount. A fresh cgroup2 superblock over the same path is scoped to this
# container's cgroup namespace and comes up writable.
if ! findmnt -no OPTIONS /sys/fs/cgroup 2>/dev/null | grep -q '\brw\b'; then
    echo "/sys/fs/cgroup is still read-only after remount; trying a private cgroup2 mount" >&2
    mount -t cgroup2 -o rw cgroup2 /sys/fs/cgroup 2>/dev/null || true
fi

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

# How long one dockerd attempt gets before it is considered failed.
DOCKERD_WAIT="${DOCKERD_WAIT:-120}"
dockerd_job=""

dockerd_pid() {
    [ -f /var/run/docker.pid ] && cat /var/run/docker.pid || true
}

stop_dockerd() {
    pid="${dockerd_job:-$(dockerd_pid)}"
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
        kill -TERM "$pid" 2>/dev/null || true
        j=0
        while kill -0 "$pid" 2>/dev/null && [ "$j" -lt 15 ]; do
            sleep 1
            j=$((j + 1))
        done
    fi
    rm -f /var/run/docker.pid /var/run/docker.sock 2>/dev/null || true
    dockerd_job=""
}

wait_dockerd() {
    i=0
    while [ "$i" -lt "$DOCKERD_WAIT" ]; do
        if docker info >/dev/null 2>&1; then
            return 0
        fi
        # A dockerd that died (usually on cgroups or the storage driver) never becomes
        # ready, so fail the attempt now instead of waiting out the limit.
        if [ -n "$dockerd_job" ] && ! kill -0 "$dockerd_job" 2>/dev/null; then
            echo "dockerd exited after ${i}s" >&2
            return 1
        fi
        if [ "$i" -gt 0 ] && [ $((i % 30)) -eq 0 ]; then
            echo "still waiting for dockerd (${i}s): $(tail -n 1 /var/log/dockerd.log 2>/dev/null || echo 'no log line yet')" >&2
        fi
        i=$((i + 1))
        sleep 1
    done
    echo "dockerd did not answer within ${DOCKERD_WAIT}s" >&2
    return 1
}

start_dockerd() {
    rm -f /var/log/dockerd.log
    # $dockerd_opts is unquoted deliberately: it is empty or one flag, and a quoted
    # empty value would reach dockerd as an argument.
    dockerd $dockerd_opts "$@" >/var/log/dockerd.log 2>&1 &
    dockerd_job=$!
    wait_dockerd
}

if ! start_dockerd; then
    cat /var/log/dockerd.log >&2
    # The usual reason a nested daemon cannot start on a managed CI host is that
    # overlay2 is refused on the volume's backing filesystem. vfs always works, and the
    # image under test is ~10 MB, so the cost is acceptable for a working sandbox.
    echo "retrying the nested daemon with --storage-driver=vfs" >&2
    stop_dockerd
    if ! start_dockerd --storage-driver=vfs; then
        cat /var/log/dockerd.log >&2
        echo "nested dockerd could not be started in any mode; sandbox stays up for debugging" >&2
    fi
fi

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
    stop_dockerd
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

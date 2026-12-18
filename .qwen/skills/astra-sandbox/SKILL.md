---
name: astra-sandbox
description: Run the ftp-compose deliverable inside the test/ Docker-in-Docker Astra container — start the sandbox, copy the release tree in, bring the stack up on the nested daemon, and verify it serves.
---

# Running the stack in the Astra DinD sandbox

`test/` gives a privileged Astra-based container with its **own** Docker daemon, so the deliverable
runs on an Astra-like userland instead of the dev host.

## 1. Start the sandbox

```bash
cd /home/admsys/repo/ftp-compose && ./test.sh
```

`test.sh` loads `test/images/astra.tar` (a Git LFS object — the file must be fetched, not a pointer)
and runs `docker compose -f test/docker-compose.yml up -d --build`. The container is `test-test-1`.

## 2. Wait for the nested daemon

The entrypoint polls `docker info` for up to 60s and prints one line when ready:

```bash
docker logs test-test-1 2>&1 | tail -3
# expect: dockerd ready: server 20.10.5+dfsg1, storage overlay2
```

`storage=vfs` means the `docker-storage` volume is missing or not on a suitable filesystem — nested
containers will still run, but slowly and with large disk use. If the daemon never comes up, the
entrypoint has already dumped `/var/log/dockerd.log` to the container logs.

## 3. Copy the release tree in — do not mount it

The nested daemon resolves relative bind sources (`./files`) **inside the container's** filesystem, so
a host bind mount at a different path makes it create a stray directory. Copy instead:

```bash
docker exec test-test-1 sh -c 'rm -rf /t && mkdir -p /t'
docker cp build/. test-test-1:/t/
docker exec test-test-1 sh -c 'mkdir -p /t/files'   # the archive intentionally omits files/
```

## 4. Load and run

```bash
docker exec test-test-1 sh -c 'cd /t && docker load -i images/*.tar && docker-compose up -d'
```

## 5. Verify

```bash
docker exec test-test-1 sh -c 'sleep 8; docker-compose -f /t/docker-compose.yml ps; \
  wget -qO- http://127.0.0.1/healthz; wget -qO- http://127.0.0.1/ | head -5'
```

Expect `Up (healthy)` and `ok` from `/healthz`. Published ports land in the **container's** namespace,
so curl from inside it, not from the host.

## 6. Tear down

```bash
docker exec test-test-1 sh -c 'docker-compose -f /t/docker-compose.yml down; rm -rf /t'
docker compose -f test/docker-compose.yml down      # removes the sandbox itself
```

`down` keeps the `test_docker-storage` volume (cached nested images); add `-v` to clear it.

## What this sandbox does and does not prove

- apt inside it resolves to **deb.debian.org bullseye** (`test/src/astra.list`), so the client is
  docker-compose **1.25.0**, not the target's **1.21**. Use the `verify-release` skill for the format
  question.
- It shares the dev host kernel (6.12), so it cannot reproduce Astra kernel/runc behaviour — anything
  about `seccomp:unconfined` remains unverified here.
- `privileged: true` plus a rw `/sys/fs/cgroup` remount is what makes the nested daemon possible; never
  move daemon startup back into a Dockerfile `RUN` — a build step has read-only cgroups and no
  `CAP_SYS_ADMIN`, and any process started there dies when the layer commits.

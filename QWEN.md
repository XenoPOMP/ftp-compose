# ftp-compose — `xeno-ftp-server`

An anonymous, read-only file server: **Alpine 3.22 + nginx**, shipped as an **offline Docker
deliverable** for a locked-down target machine. The repo has two halves that must stay in sync:

1. the stack itself — `Dockerfile`, `nginx.conf`, `compose.yaml`;
2. the packaging pipeline — `release.sh`, `templates/install.sh`, which turn the stack into a
   self-contained tarball for a host with **no registry access and no source tree**.

## Layout

| Path | Role |
|---|---|
| `Dockerfile` | Alpine 3.22 + nginx, unprivileged user `1001:1001`, listens on **8080**. |
| `nginx.conf` | Anonymous autoindex server, read-only rootfs compatible (all writable paths under `/tmp`). |
| `compose.yaml` | The **source** compose file (has `build: .`), format pinned to `2.3`. |
| `release.sh` | Builds the image, `docker save`s it, assembles `build/`, packs `release/<tag>.tar.gz`. |
| `templates/install.sh` | On-target installer; `release.sh` substitutes two placeholders into it. |
| `test.sh` | Runs `release.sh`, then brings up the Astra test container defined in `test/`. |
| `test/` | Docker-in-Docker sandbox used to run the deliverable on an Astra-like base. |
| `test/src/astra.list` | apt sources: bullseye for the engine + **archive.debian.org buster** for compose 1.21. |
| `test/src/strict-seccomp.json` | Profile `STRICT_SECCOMP=1` loads as the nested daemon's default, denying `mkdir`/`mkdirat`. |
| `test/docker-entrypoint.sh` | Starts/stops the nested `dockerd` at container start and supervises `CMD` (PID 1 must not exit). |
| `.github/workflows/astra-sandbox.yml` | CI gate: `STRICT_SECCOMP=1 ./test.sh` + assertions on the shipped compose file. |
| `files/` | The served content (bind-mounted to `/srv/files:ro`). Untracked except `.gitkeep`. |
| `build/`, `release/` | Generated output. Gitignored; never edit by hand. |

Image name and version come from **`package.json`** (`name` + `version`), which is the single source
of truth for the tag — currently `xeno-ftp-server:1.0.0`.

## Commands

```bash
./release.sh        # build -> build/{docker-compose.yml,install.sh,images/*.tar} -> release/<name>:<version>.tar.gz
./test.sh           # ./release.sh; docker load test/images/*.tar; compose -f test/docker-compose.yml up -d --build
STRICT_SECCOMP=1 ./test.sh   # the CI default: nested daemon denies mkdir(), so the seccomp fallback is required
docker compose up -d   # dev run against the repo's own compose.yaml
```

`release.sh` needs `jq` and `docker buildx`. It is expected to also run on macOS, so keep it free of
GNU-only flags (`sed -i`, `find -wholename` alternatives, `coreutils` extensions).

## Hard constraints

These have each already cost a debugging cycle. Constraint 1 and 2 are now caught here too — `test/`
runs the real docker-compose **1.21** client and the CI job greps `build/docker-compose.yml` — but the
rest still fail only **on the target**, not here.

1. **`compose.yaml` stays at `version: "2.3"`.** The target runs `docker-compose 1.21`, which refuses
   any format above **2.4**, while formats **2.2 and below reject `healthcheck.start_period`**. The
   accepted window for this file is therefore 2.3–2.4. The 2.x line is used rather than 3.x because it
   keeps the container-hardening keys the standalone engine honours.
2. **The shipped compose file must not reference the build context.** `patch-compose` in `release.sh`
   deletes the `build: .` line and rewrites `image:` to `$TAG`. Any new key that needs the source tree
   (`build.args`, `additional_contexts`, …) silently breaks the deliverable.
3. **The container never runs as root and never writes outside `/tmp`.** `user: "1001:1001"`,
   `read_only: true`, `tmpfs: [/tmp]`, `cap_drop: [ALL]`. nginx binds **8080** because an unprivileged
   process cannot bind 80; Compose publishes `80:8080`. If you add anything nginx writes (cache, run
   dir, temp path), point it under `/tmp` or the container dies at startup.
4. **Any file a container reads is copied with an explicit mode — `COPY --chmod=0644 nginx.conf`.**
   Without it the image inherits whatever the file happens to be on the build host, and a non-root
   container then cannot read its own config. Same rule in `test/Dockerfile` for
   `strict-seccomp.json` (`0600` there is unreadable when the nested daemon loads it).
5. **`ARG APK_MIRROR=dl-4.alpinelinux.org`.** Alpine's default `dl-cdn.alpinelinux.org` (Fastly) is
   unreachable from this network; a build using it hangs on the `APKINDEX.tar.gz` fetch. Docker Hub
   pulls work fine, so a hang there is a mirror problem, not a container-network problem.
6. **Git LFS tracks `*.tar` only** (`.gitattributes`). `filter.lfs.required=true` is set *globally* on
   this machine, so a clone on a box without git-lfs fails checkout outright.

## Shape of the release deliverable

`release/<name>:<version>.tar.gz` contains exactly:

```
./install.sh
./docker-compose.yml
./images/<name>:<version>.tar
```

- `install.sh` placeholders `PASTE IMAGE HERE` / `PASTE VERSION HERE` are replaced by `release.sh`.
- `build/files/.gitkeep` is created but **deliberately excluded from the archive** by the
  `-not -wholename "*/files/*"` filter, so the operator supplies `files/`. Consequence: on the target,
  `install.sh`'s `chmod -R a+rX files` and the `./files:/srv/files:ro` bind both expect a directory
  that the tarball does not create.
- The archive filename contains a **colon** (`xeno-ftp-server:1.0.0.tar.gz`). Legal on Linux, but it
  breaks Windows filesystems and confuses `scp`/`rsync` remote-path parsing. Rename it before shipping
  to anything but Linux.

## The `test/` Astra sandbox

`test.sh` runs `release.sh`, copies the archive to `test/src/prod.tar.gz`, `docker load`s the base image
(`bashkirtsevich/astra-linux:latest`, saved as `test/images/astra.tar`), and starts a privileged Astra
container that runs its **own** Docker daemon, so the deliverable is exercised on an Astra-like base
instead of the dev host.

- **The deliverable is baked into the image, not mounted.** `test/Dockerfile` unpacks the archive into
  `/opt/xenopomp/project` and sets `CMD ["./install.sh"]`, so the *packed* installer runs against the
  *packed* compose file the moment the nested daemon is up — no `docker cp` step. Because the nested
  daemon lives inside the container, `./files` resolves in the container's own filesystem, and it is
  `install.sh`'s `mkdir -p files` that creates the (empty) share.
- **The compose client is pinned to the target's version.** `test/src/astra.list` carries bullseye (for
  `docker.io`) *and* **archive.debian.org buster** — the only reachable suite that still offers
  `docker-compose 1.21.0-3`, since bullseye ships the more permissive 1.25.0. `test/Dockerfile` pins that
  exact package and fails the build unless `docker-compose --version` reports the 1.21 line. Measured in
  the built image: **docker-compose 1.21.0**, **Docker 20.10.5+dfsg1-1+deb11u2**. So a green run *does*
  prove that 1.21 accepts the file and that the stack reaches `healthy` under it. The nested *engine* is
  20.10, not the target's 25, and the kernel is the host's, not Astra's.
- **A daemon cannot be started from a Dockerfile `RUN`.** In a build step `/sys/fs/cgroup` is
  `cgroup2` mounted **read-only** and the step is unprivileged, so `/etc/init.d/docker start` fails
  with `mkdir: cannot create directory 'cpuset': Read-only file system`. `test/docker-entrypoint.sh`
  remounts it rw at container start — and on GitHub runners, where a privileged remount is still
  refused, mounts a **private `cgroup2`** over the path instead. It then gives `dockerd` up to three
  attempts (`DOCKERD_WAIT`, default 120s each): plain, `--iptables=false --ip6tables=false` (runner
  kernels are nf_tables-only while the image carries legacy iptables 1.6.0, so dockerd aborts in
  "Error initializing network controller"), and finally `--storage-driver=vfs`. Each failed attempt
  dumps `/var/log/dockerd.log`.
- **PID 1 must outlive the deployment.** The entrypoint runs `CMD` as a *child*, never `exec`s it, and
  then keeps itself alive with a foreground-sleep loop: `install.sh` exits non-zero on a failed deploy,
  and if it were PID 1 that would tear down the sandbox along with the daemon, the app and the logs.
  The poll-with-`sleep 1` shape (rather than `wait`) is required because dash does not run a `trap`
  while blocked in `wait`, so a `docker stop` mid-deploy would `SIGKILL` the nested daemon and leave
  half-removed libnetwork records in the persisted volume.
- `test/docker-compose.yml` needs both `privileged: true` **and** the `docker-storage` volume on
  `/var/lib/docker`. Without that volume the nested daemon falls back to the `vfs` storage driver
  (overlay-on-overlay is refused); with it, it comes up on `overlay2` and nested `docker run` plus
  registry pulls work. `test.sh` tears the stack down with `down -v` both before and after a run,
  because stale records otherwise surface as
  `network project_default is ambiguous (2 matches found on name)`.
- `test.sh` exports `COMPOSE_PROJECT_NAME=<name>-test-prod`, so the sandbox is **not** reachable under
  the directory-derived project name. Any later step or shell that runs
  `docker compose -f test/docker-compose.yml ...` must export it again or `compose logs` prints nothing.
- Outer readiness waits are tunable: `SANDBOX_WAIT` (default 420) for the daemon, `DOCKERD_WAIT` (120)
  per dockerd attempt inside the entrypoint.

## Open items / gotchas

- **`security_opt: seccomp:unconfined` is a workaround whose cause is still unverified.** It was added
  for an on-site `operation not permitted`. Nothing here can say *which* syscall Astra blocks — the
  sandbox shares the dev host's / runner's kernel, not Astra's. What did change: with
  `STRICT_SECCOMP=1` the nested daemon enforces `test/src/strict-seccomp.json` (denies `mkdir`/`mkdirat`)
  as its **default** profile, so nginx cannot create its `/tmp` paths and the stack fails unless the
  fallback is present — the line is now regression-guarded, which is the only claim this environment can
  support. Keep it as a lever to remove on site, not a permanent setting.
- Host port **80** is hardcoded in `compose.yaml`; drop the mapping or front it with a reverse proxy if
  something else owns 80 on the target.
- `release.sh` rewrites `build/install.sh` with `cat build/install.sh | sed … | tee build/install.sh`,
  which truncates its own input. It works only because the file is small; prefer a temp file + `mv` if
  you touch that block.
- `restart: no` in `test/docker-compose.yml` is an unquoted YAML 1.1 boolean. Compose v2 accepts it
  today; quote it (`"no"`) if a parser ever complains.
- `install.sh` must keep **verifying** rather than assuming: `docker-compose up -d` returns as soon as
  the container is created, so a startup failure (port 80 taken, `./files` unreadable, a seccomp/runc
  denial) appears seconds later. The shipped script polls `docker inspect` for `healthy` and dumps
  `docker logs --tail 20` before exiting non-zero. Do not silence a docker step in it again — the
  earlier version printed `✓ App is running` for a dead container.
- **Two narrative docs now:** `README.md` is the outward-facing walkthrough (what it is, build → ship →
  deploy → test, prerequisites, troubleshooting); this file is the working context — constraints, the
  sandbox's internals, and the gotchas. Aligned 2026-12-18; change them together.

## Conventions

- Shell scripts share one colored-logging preamble (`step` / `ok` / `warn` / `info` / `fail` /
  `color`) — reuse it verbatim in new scripts rather than inventing output.
- Comments explain *why* a constraint exists (the target, the mirror, the port), since most of the
  non-obvious rules here come from the deployment box, not the code.
- Scratch and probe files go under `.qwen/tmp/`, never `/tmp`.
- Don't commit or rewrite git history unless explicitly asked.

## Skills

- `verify-release` — validate a built deliverable against the Astra 1.8 / docker-compose 1.21 target.
- `astra-sandbox` — run the deliverable inside the `test/` Docker-in-Docker container.

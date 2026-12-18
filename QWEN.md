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
| `test.sh` | Brings up the Astra test container defined in `test/`. |
| `test/` | Docker-in-Docker sandbox used to run the deliverable on an Astra-like base. |
| `files/` | The served content (bind-mounted to `/srv/files:ro`). Untracked except `.gitkeep`. |
| `build/`, `release/` | Generated output. Gitignored; never edit by hand. |

Image name and version come from **`package.json`** (`name` + `version`), which is the single source
of truth for the tag — currently `xeno-ftp-server:1.0.0`.

## Commands

```bash
./release.sh        # build -> build/{docker-compose.yml,install.sh,images/*.tar} -> release/<name>:<version>.tar.gz
./test.sh           # docker load test/images/astra.tar; compose -f test/docker-compose.yml up -d --build
docker compose up -d   # dev run against the repo's own compose.yaml
```

`release.sh` needs `jq` and `docker buildx`. It is expected to also run on macOS, so keep it free of
GNU-only flags (`sed -i`, `find -wholename` alternatives, `coreutils` extensions).

## Hard constraints

These have each already cost a debugging cycle; breaking one fails only **on the target**, not here.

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
4. **`COPY --chmod=0644 nginx.conf`.** Without an explicit mode the image inherits whatever the file
   happens to be on the build host, and a non-root container then cannot read its own config.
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

`test.sh` starts a privileged Astra container that runs its **own** Docker daemon, so the deliverable
can be exercised on an Astra-like base instead of the dev host.

- Base image `bashkirtsevich/astra-linux:latest`, but `test/src/astra.list` points apt at
  **deb.debian.org bullseye**. What you actually get is Docker **20.10.5** and docker-compose
  **1.25.0** — *not* the target's 1.21. A green run here proves the OS sandbox, not that 1.21 accepts
  the file.
- **A daemon cannot be started from a Dockerfile `RUN`.** In a build step `/sys/fs/cgroup` is
  `cgroup2` mounted **read-only** and the step is unprivileged, so `/etc/init.d/docker start` fails
  with `mkdir: cannot create directory 'cpuset': Read-only file system`. `test/docker-entrypoint.sh`
  remounts it rw and launches `dockerd` at container start instead, waiting up to 60s for
  `docker info`.
- `test/docker-compose.yml` needs both `privileged: true` **and** the `docker-storage` volume on
  `/var/lib/docker`. Without that volume the nested daemon falls back to the `vfs` storage driver
  (overlay-on-overlay is refused); with it, it comes up on `overlay2` and nested `docker run` plus
  registry pulls work.
- Because the nested daemon lives inside the container, bind sources like `./files` resolve **inside
  the container's** filesystem — copy the release tree in with `docker cp` rather than mounting it.

## Open items / gotchas

- **`security_opt: seccomp:unconfined` is an unverified workaround** for an on-site `operation not
  permitted`. Removing it in the Astra sandbox changes nothing (the sandbox shares the dev host's
  6.12 kernel, not Astra's), so this environment **cannot** settle it. Treat it as a lever to remove on
  site, not a permanent setting.
- Host port **80** is hardcoded in `compose.yaml`; drop the mapping or front it with a reverse proxy if
  something else owns 80 on the target.
- `release.sh` rewrites `build/install.sh` with `cat build/install.sh | sed … | tee build/install.sh`,
  which truncates its own input. It works only because the file is small; prefer a temp file + `mv` if
  you touch that block.
- `restart: no` in `test/docker-compose.yml` is an unquoted YAML 1.1 boolean. Compose v2 accepts it
  today; quote it (`"no"`) if a parser ever complains.
- There is no `README.md`; this file is the project's only narrative doc.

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

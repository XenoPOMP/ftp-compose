# ftp-compose — `xeno-ftp-server`

An **anonymous, read-only file server** built on Alpine 3.22 + nginx, packaged as an **offline
Docker deliverable** for a locked-down target machine.

The target has no registry access and no source tree: everything it needs ships in one tarball —
a `docker save` image archive, a `docker-compose.yml` with no build context, and an installer that
loads, starts and *verifies* the service.

| | |
|---|---|
| Image | `xeno-ftp-server:<version>` (name + version from [`package.json`](package.json)) |
| Base | `alpine:3.22` + nginx, nothing else |
| Runs as | `1001:1001`, `read_only: true`, `cap_drop: [ALL]`, `no-new-privileges` |
| Listens on | container **8080**, published as host **80** |
| Content | `./files` bind-mounted read-only to `/srv/files` |
| Target | Astra Linux 1.8, Docker Engine 25, **docker-compose 1.21** |

## Contents

| Path | Role |
|---|---|
| [`Dockerfile`](Dockerfile) | Alpine 3.22 + nginx, unprivileged user `1001:1001`, port 8080. |
| [`nginx.conf`](nginx.conf) | Anonymous autoindex server; every writable path lives under `/tmp`. |
| [`compose.yaml`](compose.yaml) | The **source** stack file (contains `build: .`), format pinned to `2.3`. |
| [`release.sh`](release.sh) | Builds the image, `docker save`s it, assembles `build/`, packs `release/<tag>.tar.gz`. |
| [`templates/install.sh`](templates/install.sh) | On-target installer; `release.sh` substitutes two placeholders into it. |
| [`test.sh`](test.sh) | Runs `release.sh`, then exercises the deliverable in the Astra sandbox. |
| [`test/`](test) | Docker-in-Docker sandbox on an Astra-like base with docker-compose pinned to 1.21. |
| [`files/`](files) | The served content (bind-mounted to `/srv/files:ro`). Untracked except `.gitkeep`. |
| [`build/`](build), [`release/`](release) | Generated output. Gitignored — never edit by hand. |
| [`.github/workflows/astra-sandbox.yml`](.github/workflows/astra-sandbox.yml) | CI gate that runs `./test.sh` end to end and uploads the archive. |

## How the service behaves

`nginx.conf` is deliberately small, and each line exists to close a specific hole:

- **Anonymous** — there is no `auth_*` directive anywhere; anyone can list and fetch.
- **Read-only** — every method outside `GET`/`HEAD` returns `405`, and `client_max_body_size 1k`
  rejects request bodies before they are buffered. Nothing can be uploaded.
- **No escape from the share** — `disable_symlinks on` stops a symlink inside `files/` from reading
  the host, and `location ~ /\.` denies dotfiles (they may still appear in a listing).
- **Read-only rootfs compatible** — `pid`, `client_body_temp_path`, `proxy/fastcgi/uwsgi/scgi_temp_path`
  all point under `/tmp`, which Compose mounts as a `tmpfs`.
- **Quiet on the outside** — access log to `/dev/stdout`, error log to `/dev/stderr` (`-e /dev/stderr`
  in `CMD`, because nginx's compiled-in default log path is not writable), `server_tokens off`.
- **Health** — `GET /healthz` returns `200 ok` with `access_log off`; the Compose healthcheck polls it
  on `127.0.0.1:8080`.

## Prerequisites

**Build host:** Docker with `buildx`, `docker compose`, `jq`, and `git-lfs` (`.gitattributes` tracks
`*.tar`, and `filter.lfs.required=true` is set globally on the maintained machines — a box without
git-lfs fails checkout outright).

`release.sh` is kept free of GNU-only flags so it also runs on macOS.

**Target:** Docker Engine 25 and `docker-compose` 1.21 (standalone, not the plugin), plus a directory
named `files/` next to `docker-compose.yml` containing what should be served.

## Build a release

```bash
./release.sh
```

Produces:

```
release/xeno-ftp-server:1.0.0.tar.gz
├── ./install.sh                                  # placeholders replaced with name + version
├── ./docker-compose.yml                          # "build: ." removed, image: pinned to $TAG
└── ./images/xeno-ftp-server:1.0.0.tar            # docker save output
```

`build/` holds the same tree unpacked, if you want to inspect it before shipping.

> The archive filename contains a **colon** (`xeno-ftp-server:1.0.0.tar.gz`). Legal on Linux, but it
> breaks Windows filesystems and confuses `scp`/`rsync` remote-path parsing. CI stages it as
> `dist/xeno-ftp-server-1.0.0.tar.gz` for that reason — rename it before shipping anywhere but Linux.

## Deploy on the target

Unpack the archive into its own directory, put the content into `files/`, then:

```bash
tar -xzf xeno-ftp-server-1.0.0.tar.gz
mkdir -p files && cp <payload> files/
./install.sh
```

`install.sh` stops any previous stack, loads `./images/*.tar`, runs `docker-compose up -d`, and then
**polls the container** for up to 90 seconds until it reports `healthy`, exiting non-zero and dumping
`docker logs` if it dies or turns unhealthy instead. `docker-compose up -d` returns as soon as the
container is *created* — a startup failure (port 80 taken, `./files` unreadable, a seccomp/runc denial)
shows up seconds later, so the exit status alone would be a false green.

Note that the tarball deliberately **excludes** `files/` (`release.sh` filters it out so the operator
supplies the payload), while the compose file bind-mounts `./files:/srv/files:ro`. `install.sh`
creates the directory, but an empty share serves an empty listing.

## Run it during development

```bash
docker compose up -d      # builds from the repo's own compose.yaml
```

Then browse to `http://localhost/`. To change what is served, drop files into `./files` — the bind
mount picks them up without a rebuild.

## Test the deliverable

### Astra sandbox

```bash
./test.sh                     # strict seccomp off
STRICT_SECCOMP=1 ./test.sh    # the CI default
```

`test.sh` runs `release.sh`, copies the archive into `test/src/prod.tar.gz`, `docker load`s the Astra
base image from `test/images/astra.tar`, and brings up `test/docker-compose.yml`. The sandbox is a
**privileged container running its own Docker daemon**, in which the image `CMD` is `./install.sh` —
so the packed installer runs against the packed compose file, exactly as it will on the target.

- `test/Dockerfile` pins `docker-compose=1.21.0-3` from `archive.debian.org` buster
  (see `test/src/astra.list`) and fails the build if apt stops offering that exact version, so a
  format rejection surfaces here rather than on site. `apt`'s default suite (bullseye) ships 1.25.0,
  which is more permissive than the target's client.
- `STRICT_SECCOMP=1` makes the nested daemon enforce `test/src/strict-seccomp.json` as its *default*
  profile. That profile denies `mkdir`/`mkdirat`, which is what forces `seccomp:unconfined` in
  `compose.yaml` to become a hard requirement: remove the fallback and this job goes red.
- `test/docker-compose.yml` needs both `privileged: true` **and** the `docker-storage` volume on
  `/var/lib/docker`. Without the volume the nested daemon falls back to `vfs` (overlay-on-overlay is
  refused). `test.sh` clears that volume with `down -v` first, because a `SIGKILL`ed dockerd leaves
  stale libnetwork records behind and the next deploy dies with
  `network project_default is ambiguous (2 matches found on name)`.
- A daemon **cannot** be started from a Dockerfile `RUN`: in a build layer `/sys/fs/cgroup` is
  `cgroup2` mounted read-only, so `docker start` fails with
  `mkdir: cannot create directory 'cpuset': Read-only file system`.
  `test/docker-entrypoint.sh` remounts it (or mounts a private `cgroup2`) and launches `dockerd` at
  container start, with fallbacks to `--iptables=false` and `--storage-driver=vfs`.

**What a green run does *not* prove:** the sandbox shares the dev host's / runner's kernel, not Astra's,
so it cannot tell you *which* syscall Astra blocks — it only proves the deliverable installs, serves,
and reports failure correctly on the pinned compose client.

### CI

[`.github/workflows/astra-sandbox.yml`](.github/workflows/astra-sandbox.yml) runs on push/PR to `main`
and `feat/test` (and manually, with a `strict_seccomp` choice). It checks out with `lfs: true`, guards
against a 134-byte LFS pointer masquerading as `astra.tar`, runs `./test.sh`, then asserts that the
shipped compose file is build-context-free, pinned to `$TAG`, and still at format `2.3`. On failure it
dumps sandbox logs and nested-daemon diagnostics (cgroup delegation, backing filesystem, routes, kernel,
`dockerd.log`). The archive is always uploaded as the `deliverable` artifact.

## Constraints you must not break

Each of these has already cost a debugging cycle, and each fails **on the target, not here**.

1. **`compose.yaml` stays at `version: "2.3"`.** docker-compose 1.21 refuses any format above **2.4**,
   while formats **2.2 and below reject `healthcheck.start_period`**. The accepted window is 2.3–2.4.
   The 2.x line is used rather than 3.x because it keeps the container-hardening keys the standalone
   engine honours.
2. **The shipped compose file must not reference the build context.** `patch-compose` in `release.sh`
   deletes the `build: .` line and rewrites `image:` to `$TAG`. Any new key that needs the source tree
   (`build.args`, `additional_contexts`, …) silently breaks the deliverable.
3. **The container never runs as root and never writes outside `/tmp`.** If you add anything nginx
   writes (cache, run dir, temp path), point it under `/tmp` or the container dies at startup.
   nginx binds **8080** because an unprivileged process cannot bind 80; Compose publishes `80:8080`.
4. **Keep `COPY --chmod=0644` on config files.** Without an explicit mode the image inherits whatever
   the file happens to be on the build host, and a non-root container then cannot read its own config.
5. **Keep `ARG APK_MIRROR=dl-4.alpinelinux.org`.** Alpine's default `dl-cdn.alpinelinux.org` (Fastly)
   is unreachable from this network; a build using it hangs on the `APKINDEX.tar.gz` fetch. Docker Hub
   pulls work fine, so a hang there is a mirror problem, not a container-network problem.
6. **Any file the container reads must be world-readable in the image** (`COPY --chmod=0644`).

## Known issues / levers

- **`security_opt: seccomp:unconfined`** is an unverified workaround for an on-site
  `operation not permitted`. It is a lever to *remove* on the target once the service is confirmed to
  start without it, not a permanent setting.
- **Host port 80** is hardcoded in `compose.yaml`. Drop the mapping or front the service with a reverse
  proxy if something else owns 80 on the target.
- **`release.sh` rewrites `build/install.sh` in place** with
  `cat build/install.sh | sed … | tee build/install.sh`, which truncates its own input. It works only
  because the file is small — prefer a temp file + `mv` if you touch that block.
- **`restart: no`** in `test/docker-compose.yml` is an unquoted YAML 1.1 boolean. Compose v2 accepts it
  today; quote it (`"no"`) if a parser ever complains.
- Nothing is ever uploaded, so there is no write path to protect — but there is also **no
  authentication**: anything placed in `files/` is public to everyone who can reach port 80.

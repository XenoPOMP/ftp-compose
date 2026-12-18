---
name: verify-release
description: Validate the ftp-compose release deliverable against the real target constraints (Astra Linux 1.8, docker-compose 1.21) — compose format window, build-context-free shipped file, archive contents, image/tag wiring. Run after any change to compose.yaml, release.sh, templates/install.sh or package.json.
---

# Verifying the release deliverable

The dev host only has Compose **v2**, which silently accepts keys and formats that the target's
`docker-compose 1.21` rejects. Never report a compose change as deployable from a v2 run alone —
validate against the real 1.21 binary, which is available as an image on this machine.

## 1. Rebuild the deliverable

```bash
cd /home/admsys/repo/ftp-compose && ./release.sh
```

## 2. Validate the shipped file against real docker-compose 1.21

```bash
docker run --rm -v "$PWD":/w:ro -w /w docker/compose:1.21.0 \
  -f build/docker-compose.yml config
```

Exit 0 means the target client parses it. A rejection names the exact offending key. If the local
image is missing, `docker pull docker/compose:1.21.0` (Docker Hub is reachable from here).

## 3. Confirm the format window

The accepted range for this file is **2.3–2.4**; 2.5/2.9/3.9 are refused as unsupported and 2.1/2.2
reject `healthcheck.start_period`. Sweep rather than assume:

```bash
for v in 2.1 2.2 2.3 2.4 2.5 3.9; do
  sed "s/^version: .*/version: \"$v\"/" build/docker-compose.yml > .qwen/tmp/c-$v.yml
  docker run --rm -v "$PWD/.qwen/tmp":/w:ro -w /w docker/compose:1.21.0 -f c-$v.yml config >/dev/null 2>&1 \
    && echo "$v OK" || echo "$v REJECTED"
done
```

Set the variable in its own statement if you script a rewrite — `VAR=x sed "...\1 $VAR" file` expands
`$VAR` before the prefix assignment applies and writes an empty value.

## 4. Check the deliverable is self-sufficient

```bash
grep -n 'build:' build/docker-compose.yml                 # must print nothing
grep -n "image: $(jq -r '.name+":"+.version' package.json)" build/docker-compose.yml
grep -n 'PASTE ' build/install.sh                         # must print nothing
tar -tzf release/$(jq -r '.name+":"+.version' package.json).tar.gz
```

Expected archive contents: `./install.sh`, `./docker-compose.yml`, `./images/<name>:<version>.tar`.
The archive has **no `files/` directory** by design — the operator supplies it — so flag it if a
change starts depending on it being present.

## 5. Portability and history checks

- `release.sh` must stay runnable on macOS: no GNU-only `sed -i`, no new GNU-isms.
- `bash -n release.sh && bash -n templates/install.sh && bash -n test.sh` catches syntax breaks cheaply.
- The release tarball name contains a **colon**; note it as a Windows/`scp` hazard when handing off.

## 6. Runtime behaviour

Static validation does not prove the stack starts. Use the `astra-sandbox` skill to run the built
deliverable, and remember that sandbox shares the dev host kernel, so it cannot clear any
kernel-level question (notably whether `security_opt: seccomp:unconfined` is still required on Astra).

## Reporting

State which of the checks actually ran and their exit status. If 1.21 validation was skipped, say so —
that is precisely the failure mode that ships silently.

#!/bin/bash

# ======================================= COLORS =======================================
RED=$'\033[31m'; GREEN=$'\033[32m'; YELLOW=$'\033[33m'; BOLD=$'\033[1m'; OFF=$'\033[0m'

step()  { printf '\n%s==>%s %s\n' "$BOLD" "$OFF" "$1"; }
ok()    { printf '    %s✓%s %s\n' "$GREEN" "$OFF" "$1"; }
warn()  { printf '    %s!%s %s\n' "$YELLOW" "$OFF" "$1"; }
info()  { printf '    %s>%s %s\n' "$YELLOW" "$OFF" "$1"; }
fail()  { printf '\n%sError:%s %s\n\n' "$RED" "$OFF" "$1"; }

color() {
  echo "$1$2$OFF"
}
# ======================================================================================

compose() {
  docker-compose "$@"
}

abort() {
  fail "$1"
  exit 1
}

IMAGE="PASTE IMAGE HERE"
VERSION="PASTE VERSION HERE"
TAG="$IMAGE:$VERSION"

step "Prepare files"
mkdir -p files      || abort "cannot create ./files - is this directory writable?"
chmod -R a+rX files || abort "cannot make ./files readable - the container runs as 1001:1001"
ok "Fixed file permissions"

step "Loading image"
# On a first install there is nothing to stop and no previous tag; neither is an error.
if compose down >/dev/null 2>&1; then ok "Stopped app"; else info "Nothing was running before"; fi
if docker rmi "$TAG" >/dev/null 2>&1; then ok "Removed previous tag"; else info "No previous $TAG image"; fi
docker load -i ./images/*.tar || abort "docker load failed - is ./images/ populated with the full tar from the release archive?"
ok "Loaded image $TAG"

step "Running the app"
compose up -d || abort "'docker-compose up -d' failed"

CID=$(compose ps -q files | head -1)
[ -n "$CID" ] || abort "docker-compose created no container for service 'files'"

# 'up -d' returns as soon as the container is created. A startup failure (port 80
# already taken, ./files unreadable, seccomp/runc denial) appears a few seconds
# later, so poll the state instead of trusting the exit status.
state="unknown unknown"
for i in $(seq 1 45); do
  read -r status health <<< "$(docker inspect -f '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}nohealth{{end}}' "$CID" 2>/dev/null || echo missing unknown)"
  state="$status $health"
  case "$status" in
    exited|dead|removed|missing)
      docker logs --tail 20 "$CID" 2>&1 | sed 's/^/    /'
      abort "container died shortly after being created (state: $status)"
      ;;
  esac
  case "$health" in
    healthy)   ok "App is running (healthy)"; exit 0 ;;
    unhealthy)
      docker logs --tail 20 "$CID" 2>&1 | sed 's/^/    /'
      abort "healthcheck failed - the service is up but not answering on 127.0.0.1:8080"
      ;;
  esac
  sleep 2
done

if [ "$status" = running ]; then
  warn "App is running but its healthcheck never settled ($state) - check 'docker logs $CID'"
else
  abort "app never reached the running state ($state) - 'docker logs $CID' says why"
fi
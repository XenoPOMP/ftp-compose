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
  docker-compose $@
}

IMAGE="PASTE IMAGE HERE"
VERSION="PASTE VERSION HERE"
TAG="$IMAGE:$VERSION"

step "Prepare files"
mkdir -p files ;
chmod -R a+rX files                       ; ok "Fixed file permissions"

step "Loading image"
compose down &>/dev/null                  ; ok "Stopped app"
docker rmi $TAG &>/dev/null               ; ok "Removed previous tag"
docker load -i ./images/*.tar &>/dev/null ; ok "Loaded image $TAG"

step "Running the app"
compose up -d &>/dev/null ; ok "App is running"
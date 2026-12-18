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
    docker compose -f test/docker-compose.yml $@
}

# Generate production image of app that will be tested
./release.sh
rm -rf test/src/*.tar.gz
cp release/*.tar.gz test/src/prod.tar.gz

# Now lets run tests!
step "Preparing tests"
docker load -i test/images/*.tar &>/dev/null    ; ok "Loaded Astra image"
compose down &>/dev/null                        ; ok "Stopped previous compose projects"

step "Running tests"
compose up -d --build
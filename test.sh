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
compose up -d --build || { fail "sandbox container did not start"; exit 1; }

# CMD is 'tail -f /dev/null' so the sandbox survives the deploy; the deliverable is
# therefore started here, once the nested daemon is actually reachable.
step "Waiting for the nested daemon"
ready=0
for i in $(seq 1 60); do
    if compose exec -T test docker info >/dev/null 2>&1; then ready=1; break; fi
    sleep 1
done
if [ "$ready" -ne 1 ]; then
    fail "nested dockerd never became ready in 60s (see: docker logs test-test-1)"
    exit 1
fi
ok "Nested daemon ready"

step "Deploying the deliverable"
compose exec -T test ./install.sh || fail "install.sh failed inside the sandbox"

info "Sandbox is left running: compose exec test bash"
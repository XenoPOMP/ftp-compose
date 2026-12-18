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

TESTS_FOLDER="test"
PROJECT_NAME="$(cat package.json | jq -r '.name')"
export COMPOSE_PROJECT_NAME="$PROJECT_NAME-test-prod"
PROD_ENV_LABEL="Astra Linux >= 1.7, Docker Engine >= 20, Docker Compose == 1.21"

compose() {
    # "$@" must stay quoted: unquoted, a `--format '{{.X}} {{.Y}}'` argument is
    # word-split and docker receives a broken template.
    # COMPOSE_PROJECT_NAME="$PROJECT_NAME-test-prod" docker compose -f $TESTS_FOLDER/docker-compose.yml "$@"
    docker compose -f $TESTS_FOLDER/docker-compose.yml "$@"
}

# Generate production image of app that will be tested
./release.sh
rm -rf $TESTS_FOLDER/src/*.tar.gz
cp release/*.tar.gz $TESTS_FOLDER/src/prod.tar.gz

# Now lets run tests!
step "Preparing tests"
docker load -i $TESTS_FOLDER/images/*.tar &>/dev/null    ; ok "Loaded Astra image"
# -v clears the nested daemon's /var/lib/docker. Without it a dockerd that was
# killed instead of stopped leaves stale libnetwork records behind, and the next
# deploy dies with "network project_default is ambiguous (2 matches found on name)".
compose down -v --remove-orphans &>/dev/null      ; ok "Stopped previous compose projects"

step "Running tests"
compose up -d --build || { fail "sandbox container did not start"; exit 1; }

step "Waiting for the nested daemon"
ready=0
for i in $(seq 1 "${SANDBOX_WAIT:-420}"); do
    if compose exec -T test docker info >/dev/null 2>&1; then ready=1; break; fi
    if [ $((i % 30)) -eq 0 ]; then info "still waiting for the nested daemon (${i}s)"; fi
    sleep 1
done
if [ "$ready" -ne 1 ]; then
    fail "nested dockerd never became ready - the entrypoint already dumped /var/log/dockerd.log into the container log"
    compose logs --tail 60 test 2>&1 | sed 's/^/    /'
    exit 1
fi
ok "Nested daemon ready"

# The image CMD (./install.sh) performs the deploy as soon as the daemon is up, so
# this waits for its result rather than starting a second one.
step "Waiting for the deployment"
deployed=0
for i in $(seq 1 45); do
    app=$(compose exec -T test docker ps -a --format '{{.Names}} {{.Status}}' 2>/dev/null) || app=""
    case "$app" in
        # `docker ps` puts the uptime between the two words, so match on the
        # health marker itself rather than a literal "Up (healthy)".
        *"(healthy)"*)
            ok "Deployed: $app"
            deployed=1
            break
            ;;
        *"(unhealthy)"*|*"Exited"*|*"Restarting"*|*"Dead"*)
            fail "App did not come up cleanly: $app"
            compose logs --tail 25 test 2>&1 | sed 's/^/    /'
            deployed=2
            break
            ;;
    esac
    sleep 2
done

if [ "$deployed" -eq 0 ]; then
    fail "no app container reached a settled state in 90s - if CMD is not ./install.sh, run it with: compose exec test ./install.sh"
    compose logs --tail 25 test 2>&1 | sed 's/^/    /'
fi

# Print error message with red color
if [ ! "$deployed" -eq 1 ]; then
    echo $(color "$BOLD$RED" "APP CAN\`T RUN AT $PROD_ENV_LABEL...")
    exit 1
fi

compose down -v --remove-orphans &>/dev/null ; ok "Stopped compose stack after test run"

echo ""
echo $(color "$BOLD$GREEN" "APP CAN RUN AT $PROD_ENV_LABEL!")
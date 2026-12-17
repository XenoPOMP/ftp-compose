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

# ======================================= SCRIPTS =======================================
docker-build() {
    docker buildx build \
        --platform linux/amd64 \
        $@

        # -t $IMAGE:$VERSION \
        # .
}
cleanup() {
    if [[ -d $1 ]]; then
        rm -rf $1 ; mkdir $1
        ok "Cleared $1 dir"
    else
        mkdir -p $1
        ok "Created $1 dir"
    fi
}
copy-asset() {
    cp $1 $2 ; ok "cp $1 -> $2"
}
# Rewrites the released compose file for use without the build context:
# drops "build: ." and pins "image:" to the tag that was just saved.
patch-compose() {
    local tmp="$1.tmp"
    sed -e '/^[[:space:]]*build:[[:space:]]*\.[[:space:]]*$/d' \
        -e "s|^\([[:space:]]*image:\).*|\1 $TAG|" "$1" > "$tmp" && mv "$tmp" "$1"
    ok "Patched $1 (removed build, set image to $TAG)"
}
# =======================================================================================


# ======================================= PROGRAM =======================================

IMAGE=$(cat package.json | jq '.name' -r)
VERSION=$(cat package.json | jq '.version' -r)
TAG="$IMAGE:$VERSION"

# Print all gathered data
step "Gathering project info before build"
info "Name:             $IMAGE"
info "Version:          $VERSION"
info "Docker image tag: $TAG"

# In this step we recreate dist folders if they exist
step "Cleaning release folders"
cleanup ./build ; mkdir -p build/images ; mkdir -p build/files
cleanup ./release

# Start build proccess
TAG_LABEL=$(color "$BOLD$GREEN" "$TAG")
ARCHIVE_FILE="./build/images/$IMAGE:$VERSION.tar"
ARCHIVE_FILE_LABEL=$(color "$BOLD$GREEN" "$ARCHIVE_FILE")

step "Building image"
docker-build -t $TAG .              &>/dev/null ; ok "Built image $TAG_LABEL"
docker save -o $ARCHIVE_FILE $TAG   &>/dev/null ; ok "Saved $TAG_LABEL as $ARCHIVE_FILE_LABEL"

step "Copying templates into build folder"
copy-asset compose.yaml build/docker-compose.yml
patch-compose build/docker-compose.yml

copy-asset templates/install.sh build/install.sh
cat build/install.sh | sed "s/PASTE IMAGE HERE/$IMAGE/g" | tee build/install.sh &>/dev/null
cat build/install.sh | sed "s/PASTE VERSION HERE/$VERSION/g" | tee build/install.sh &>/dev/null

copy-asset templates/.gitkeep build/files/.gitkeep

step "Creating archive"
cd build
FILES="$(find . \( -type f \) -and \( -not -wholename "*/files/*" \))"
tar -czf ../release/$TAG.tar.gz $FILES ; ok "Created release/$TAG.tar.gz with these contents:" ; echo "$(tar -tzf ../release/$TAG.tar.gz)"

# =======================================================================================
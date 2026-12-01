#!/bin/bash
set -euo pipefail

app="${1:?usage: smoke-hub.sh path-to-Corvus-Hub.app}"
binary="$app/Contents/MacOS/CorvusHub"
fixture="$(mktemp -d)"
trap '/usr/bin/find "$fixture" -depth -delete' EXIT

run_demo() {
    local home="$fixture/${1#--demo-}"
    mkdir -p "$home"
    CORVUS_HUB_HOME="$home" NOTIFY=off "$binary" "$@"
}

run_demo --demo-collections
run_demo --demo-personal-selection
run_demo --demo-agents
run_demo --demo-github-inbox --fixture

source="$fixture/git-fixture"
git init -q "$source"
touch "$source/tracked.txt" "$source/private.txt"
git -C "$source" add tracked.txt
git -C "$source" -c user.name='CI Fixture' -c user.email='fixture@example.invalid' commit -qm fixture
run_demo --demo-studio "$source"

resources="$app/Contents/Resources/CorvusHub_CorvusHub.bundle"
test "$(find "$resources" -name 'court-*.png' | wc -l | tr -d ' ')" = 16
echo 'Verified all 16 Court resources in the packaged app.'

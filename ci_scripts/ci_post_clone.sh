#!/bin/sh
# Run by Xcode Cloud after it clones the repository.
#
# Config/Local.xcconfig is gitignored because it holds a developer's own Team ID, so a
# fresh clone has no signing team. Recreate it from the team Xcode Cloud builds for.
set -eu

: "${CI_TEAM_ID:?CI_TEAM_ID is not set; this script is meant to run in Xcode Cloud}"
: "${CI_PRIMARY_REPOSITORY_PATH:?CI_PRIMARY_REPOSITORY_PATH is not set}"

echo "LOCAL_DEVELOPMENT_TEAM = $CI_TEAM_ID" > "$CI_PRIMARY_REPOSITORY_PATH/Config/Local.xcconfig"
echo "Wrote Config/Local.xcconfig"

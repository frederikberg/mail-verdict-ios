#!/usr/bin/env bash
# Wait for an artifact another job of the same run uploads, and unpack it. Hosted runners have no
# network path between jobs, so the two jobs of a walk meet through artifacts, which the API
# serves as soon as they are uploaded. Everything passed this way is public: a public key, a
# tunnel's name, a host key.
#
#   fetch-artifact.sh <artifact> <dest-dir> <timeout-seconds> <job-to-watch>
#
# Gives up early when <job-to-watch>, the job that should upload it, has already finished.
# Needs GH_TOKEN with `actions: read`. Bash 3.2: this runs on macOS too.
set -o pipefail

name=${1:?usage: fetch-artifact.sh <artifact> <dest-dir> <timeout-seconds> <job-to-watch>}
dest=${2:?}
timeout=${3:?}
watch=${4:?}
run="repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"
deadline=$((SECONDS + timeout))

job_status() {
  gh api "$run/jobs" --jq ".jobs[] | select(.name == \"$1\") | .status" 2> /dev/null | head -1
}

while :; do
  id=$(gh api "$run/artifacts" --jq ".artifacts[] | select(.name == \"$name\") | .id" 2> /dev/null | head -1)
  [ -n "$id" ] && break
  if [ "$(job_status "$watch")" = completed ]; then
    echo "::error::job '$watch' finished without uploading '$name'"
    exit 1
  fi
  if [ "$SECONDS" -ge "$deadline" ]; then
    echo "::error::'$name' did not appear within ${timeout}s"
    exit 1
  fi
  sleep 10
done

mkdir -p "$dest"
gh api "repos/$GITHUB_REPOSITORY/actions/artifacts/$id/zip" > "$dest/.artifact.zip" \
  && unzip -o -q "$dest/.artifact.zip" -d "$dest" \
  && rm -f "$dest/.artifact.zip" \
  || { echo "::error::could not download '$name'"; exit 1; }
echo "fetched '$name' after ${SECONDS}s"

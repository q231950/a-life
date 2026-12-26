#!/bin/sh
# Updates the a*life server on the machine it runs on: pulls the latest code,
# builds the server again and starts it, then clears out what is left over.
# It works from any directory, since it finds a-life-server next to itself.
#
# Your own changes in the checkout, such as an agents file copied over the
# template, are put aside while it pulls and put back afterwards (git pull
# --autostash). If they can't be put back cleanly, it stops before building
# and says so; they're safe in `git stash list`.
#
# Only one runs at a time: one started while another runs says so and stops.
#
#   ./pull-and-build.sh                         by hand, as ever
#   ./pull-and-build.sh --deploy-dir <folder>   for a deploy asked for in the app
#
# With --deploy-dir, the folder the server shares with this machine (see
# Updating in a-life-server/README.md), it takes the server's request out of
# it, deploys only from main, and writes how it is going there, in `status`,
# with what it prints in `deploy.log`, for the server and the app to read.
# The a-life-deploy service runs it that way when the app asks.
set -e

deploy_dir=""
while [ $# -gt 0 ]; do
    case "$1" in
        --deploy-dir)
            [ $# -ge 2 ] || { echo "--deploy-dir needs a folder" >&2; exit 64; }
            deploy_dir="$2"
            shift 2
            ;;
        *)
            echo "Usage: $0 [--deploy-dir <folder>]" >&2
            exit 64
            ;;
    esac
done
if [ -n "$deploy_dir" ]; then
    deploy_dir="$(cd "$deploy_dir" && pwd)"
fi

cd "$(dirname "$0")/a-life-server"

started=""
commit=""

# Writes the status file in one go, so the server never reads half of one:
# the state, when it finished, its exit code and a message, each of which
# but the state may be empty, with when it started and the commit.
write_status() {
    [ -n "$deploy_dir" ] || return 0
    {
        echo "state=$1"
        echo "started=$started"
        echo "finished=$2"
        echo "commit=$commit"
        echo "exit_code=$3"
        echo "message=$4"
    } > "$deploy_dir/status.tmp"
    mv -f "$deploy_dir/status.tmp" "$deploy_dir/status"
}

# The server's request is taken, whatever comes of it, so the path unit
# doesn't start this again for the same one.
if [ -n "$deploy_dir" ]; then
    rm -f "$deploy_dir/request"
fi

# One at a time, by a lock in the checkout's .git, which is let go however
# this ends.
if command -v flock >/dev/null 2>&1; then
    exec 9> "$(git rev-parse --absolute-git-dir)/a-life-deploy.lock"
    if ! flock -n 9; then
        echo "Another deploy is running already, so this one stops. Wait for that one to finish." >&2
        # One started by hand writes no status, so say why this one didn't
        # run; one started from the app is writing its own.
        if [ -n "$deploy_dir" ] && ! grep -qx 'state=running' "$deploy_dir/status" 2>/dev/null; then
            started="$(date +%s)"
            write_status failed "$(date +%s)" 75 "Another deploy was running on the server's machine already, maybe one started by hand, so this one didn't run. Try again once it has finished."
        fi
        exit 75
    fi
else
    echo "flock isn't installed, so nothing keeps two deploys from running at once." >&2
fi

# From here on, with --deploy-dir, everything it prints goes to deploy.log,
# and however it ends, the status says.
step="starting"
failure=""
if [ -n "$deploy_dir" ]; then
    exec > "$deploy_dir/deploy.log" 2>&1
    started="$(date +%s)"
    commit="$(git rev-parse HEAD 2>/dev/null || true)"
    write_status running "" "" "Started. Pulling the latest main…"
    trap 'code=$?
        if [ "$code" -eq 0 ]; then
            write_status finished "$(date +%s)" 0 "Deployed $(echo "$commit" | cut -c1-7)."
        else
            write_status failed "$(date +%s)" "$code" "${failure:-It stopped while $step, with exit code $code. The log says why.}"
        fi' EXIT
    echo "A deploy asked for in the app, started $(date)"

    # Only main is deployed from the app.
    branch="$(git rev-parse --abbrev-ref HEAD)"
    if [ "$branch" != "main" ]; then
        failure="The checkout on the server's machine is on $branch, not main, so nothing was deployed. Switch it back with git switch main."
        echo "$failure"
        exit 1
    fi
fi

# Fetch the new code, putting your own changes aside and back again.
step="pulling the latest code"
pull_log="$(mktemp)"
pulled=0
git pull --autostash > "$pull_log" 2>&1 || pulled=$?
cat "$pull_log"
if grep -q "resulted in conflicts" "$pull_log" || [ -n "$(git diff --name-only --diff-filter=U)" ]; then
    rm -f "$pull_log"
    failure="git pulled, but couldn't put your local changes back without conflicts, so nothing was built. Your changes are safe in the stash: sort it out by hand, with git status and git stash list."
    echo "$failure"
    exit 1
fi
rm -f "$pull_log"
if [ "$pulled" -ne 0 ]; then
    failure="git pull failed (exit code $pulled), so nothing was built. The log says why."
    echo "$failure"
    exit 1
fi

# The commit the server is built from, for it to tell the app.
commit="$(git rev-parse HEAD)"
export ALIFE_COMMIT="$commit"
write_status running "" "" "Pulled $(echo "$commit" | cut -c1-7). Building the server…"

# Build the image again and start the server; the volumes stay as they are.
step="building and starting the server"
docker compose up -d --build

# Remove old images and build cache, so the disk doesn't fill up.
step="clearing out old images"
docker image prune -f
docker builder prune -f --filter until=24h

echo "Deploy finished"

#!/bin/sh
# Updates the a*life server on the machine it runs on: pulls the latest code,
# builds the server again and starts it, then clears out what is left over.
# It works from any directory, since it finds a-life-server next to itself.
set -e

cd "$(dirname "$0")/a-life-server"

# Fetch the new code.
git pull

# Build the image again and start the server; the volumes stay as they are.
docker compose up -d --build

# Remove old images and build cache, so the disk doesn't fill up.
docker image prune -f
docker builder prune -f --filter until=24h

echo "Deploy finished"

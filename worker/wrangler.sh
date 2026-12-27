#!/bin/zsh
# Runs wrangler with Node 24, whatever version is installed: ./wrangler.sh login
cd "$(dirname "$0")"
PATH="$(dirname "$(npx -y node@24 -p process.execPath)"):$PATH" WRANGLER_SEND_METRICS=false exec npx wrangler "$@"

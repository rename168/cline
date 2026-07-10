#!/usr/bin/env bash
set -euo pipefail

# Build and install the Cline CLI from local source.
# Run this from the repo root after making code changes.
# Usage: bash scripts/build-and-install-cli.sh

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

echo "=== Step 1: Build SDK packages ==="
bun run build:sdk

echo ""
echo "=== Step 2: Build CLI JS bundle ==="
bun -F @cline/cli build

echo ""
echo "=== Step 3: Build compiled binary (current platform only) ==="
cd apps/cli
bun run build:platforms:single --skip-sdk-build

echo ""
echo "=== Step 4: Install binary globally ==="

# Detect the platform binary we just built
PLATFORM_BIN="$REPO_ROOT/apps/cli/dist/cli-darwin-arm64/bin/cline"
if [ ! -f "$PLATFORM_BIN" ]; then
    echo "ERROR: Built binary not found at $PLATFORM_BIN"
    exit 1
fi

# Detect npm global root
NPM_GLOBAL_ROOT="$(npm root -g)"
CLINE_PKG_DIR="$NPM_GLOBAL_ROOT/cline"

if [ ! -d "$CLINE_PKG_DIR" ]; then
    echo "ERROR: cline package not found at $CLINE_PKG_DIR"
    echo "Have you installed cline globally? Try: npm install -g cline"
    exit 1
fi

echo "  Found cline installation at: $CLINE_PKG_DIR"

# Determine platform (darwin-arm64 by build output directory naming)
PLATFORM_DIR="$NPM_GLOBAL_ROOT/@cline/cli-darwin-arm64"
if [ -d "$PLATFORM_DIR" ]; then
    INSTALLED_BIN="$PLATFORM_DIR/bin/cline"
    cp "$PLATFORM_BIN" "$INSTALLED_BIN"
    echo "  -> Replaced $INSTALLED_BIN"
fi

# Replace cached binary
CACHED_BIN="$CLINE_PKG_DIR/bin/.cline"
if [ -f "$CACHED_BIN" ]; then
    cp "$PLATFORM_BIN" "$CACHED_BIN"
    echo "  -> Replaced $CACHED_BIN"
fi

echo ""
echo "=== Done! ==="
echo "Run 'cline' from anywhere to use your locally built version."
echo ""
echo "Verify with: cline --version"

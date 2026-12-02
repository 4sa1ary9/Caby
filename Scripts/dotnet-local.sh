#!/usr/bin/env zsh
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

if [[ -x "$REPO_ROOT/.cache/dotnet-sdk/dotnet" ]]; then
  DOTNET_BIN="$REPO_ROOT/.cache/dotnet-sdk/dotnet"
  export DOTNET_ROOT="$REPO_ROOT/.cache/dotnet-sdk"
elif [[ -x "/opt/homebrew/opt/dotnet@10/bin/dotnet" ]]; then
  DOTNET_BIN="/opt/homebrew/opt/dotnet@10/bin/dotnet"
  export DOTNET_ROOT="/opt/homebrew/opt/dotnet@10/libexec"
elif command -v dotnet >/dev/null 2>&1; then
  DOTNET_BIN="$(command -v dotnet)"
else
  echo "Error: .NET 10 SDK not found in .cache/dotnet-sdk or PATH." >&2
  exit 1
fi

export DOTNET_CLI_HOME="$REPO_ROOT/.cache/dotnet"
export NUGET_PACKAGES="$REPO_ROOT/.cache/nuget"
export DOTNET_CLI_TELEMETRY_OPTOUT=1
export AVALONIA_TELEMETRY_OPTOUT=1
export DOTNET_NOLOGO=1
export DOTNET_SKIP_FIRST_TIME_EXPERIENCE=1

mkdir -p "$DOTNET_CLI_HOME" "$NUGET_PACKAGES"
exec "$DOTNET_BIN" "$@"

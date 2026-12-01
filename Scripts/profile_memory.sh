#!/bin/zsh
set -euo pipefail

pid=${1:-$(pgrep -n -x Caby || true)}
if [[ -z $pid ]]; then
    print -u2 '未找到运行中的 Caby。请先启动应用，或传入 PID。'
    exit 1
fi
rss=$(ps -o rss= -p "$pid")
print -r -- "Caby PID $pid，RSS ${rss//[[:space:]]/} KiB"
/usr/bin/footprint --noCategories -p "$pid"

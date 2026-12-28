#!/usr/bin/env bash
set -euo pipefail

# ====== 配置区（前几行改这里即可） ======
OWNER="rbouteiller"
REPO="airplay-esp32"
ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
OUT_FILE="$ROOT_DIR/airplay-esp32.tar.gz"
# =======================================

if (( $# > 1 )) || [[ ${1:-} && ! $1 =~ ^[0-9a-fA-F]{40}$ ]]; then
  printf '用法：./download.sh [官方提交的完整 SHA]\n' >&2
  exit 2
fi
ARCHIVE_REF="${1:-refs/tags/beta}"
URL="https://github.com/${OWNER}/${REPO}/archive/${ARCHIVE_REF}.tar.gz"
TMP_FILE="$(mktemp "${OUT_FILE}.tmp.XXXXXXXX")"

cleanup() {
  rm -f "$TMP_FILE"
}
trap cleanup EXIT

echo "Downloading: $URL"
echo "Target file: $OUT_FILE"

if command -v curl >/dev/null 2>&1; then
  curl -fsSL -o "$TMP_FILE" "$URL"
elif command -v wget >/dev/null 2>&1; then
  wget -q --show-progress -O "$TMP_FILE" "$URL"
else
  echo "Error: curl or wget is required." >&2
  exit 1
fi

# 校验是否为合法的 gzip tar 包，避免把 404/HTML 错误页存成最终文件
gzip -t "$TMP_FILE"
mv -f "$TMP_FILE" "$OUT_FILE"

echo "Done: $OUT_FILE ($(du -h "$OUT_FILE" | awk '{print $1}'))"

#!/usr/bin/env bash
# 使い捨ての PostgreSQL を起動し、引数のコマンドを実行して後始末する。
# 使い方: scripts/with_db.sh COMMAND [ARGS...]
# PG_BIN で PostgreSQL の実行ファイルの場所を指定できる。
set -euo pipefail

if [ $# -eq 0 ]; then
  echo "usage: $0 COMMAND [ARGS...]" >&2
  exit 2
fi

if [ -z "${PG_BIN:-}" ]; then
  PG_BIN=$(ls -d /usr/lib/postgresql/*/bin 2>/dev/null | sort -V | tail -1 || true)
fi
if [ ! -x "${PG_BIN:-}/initdb" ]; then
  echo "initdb が見つかりません。PG_BIN を指定してください" >&2
  exit 2
fi

# ソケットのパスには長さの上限があるため、短い場所に置く。
dir=$(mktemp -d /tmp/jrpg.XXXXXX)
# PostgreSQL は root で起動できない。
run=()
if [ "$(id -u)" -eq 0 ]; then
  chown postgres "$dir"
  run=(runuser -u postgres --)
fi

server() { (cd "$dir" && "${run[@]}" "$PG_BIN/$1" "${@:2}"); }

cleanup() {
  server pg_ctl -D "$dir/data" -m immediate -w stop >/dev/null 2>&1 || true
  rm -rf -- "$dir"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

server initdb -D "$dir/data" -U postgres --auth=trust --locale=C.UTF-8 -E UTF8 >/dev/null
if ! server pg_ctl -D "$dir/data" -l "$dir/log" -w \
  -o "-k $dir -p 5432 -c listen_addresses=''" start >/dev/null; then
  cat "$dir/log" >&2
  exit 1
fi

export JR_PG_SOCKET_DIR=$dir JR_PG_PORT=5432 JR_PG_DATABASE=postgres JR_PG_USER=postgres
unset JR_PG_HOST JR_PG_PASSWORD

status=0
"$@" || status=$?
exit "$status"

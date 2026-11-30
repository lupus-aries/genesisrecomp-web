#!/usr/bin/env bash
# Alvo Linux do Recompendium: scripts/port-linux.sh <nome> <rom.md|rom.bin>
# Mesma receita do port.sh (port publicado do jogo, versão pinada), compilada nativa para x86_64.
# Gera build/linux-<nome>/<nome>.tar.gz (ROM dentro: só da instância do dono). Jogos sem receita ainda não têm.
# RC_LINUX_WORK: outro disco para o trabalho.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
name="$1"; ROM="$(realpath "$2")"
out="$ROOT/build/linux-$name"
aw="${RC_LINUX_WORK:-$ROOT/games}/linux-$name"

sha=$(sha1sum "$ROM" | cut -c1-40)
recipe=$(awk -F'\t' -v s="$sha" '$1==s {print $2}' "$ROOT/games.tsv")
[ -n "$recipe" ] || { echo "sem pacote Linux: o recomp genérico do Mega Drive ainda não gera nativo" >&2; exit 3; }
# shellcheck disable=SC1091
source "$ROOT/recipes/common.sh"
# shellcheck disable=SC1090
source "$ROOT/recipes/$recipe.sh"
work="$aw"   # as receitas usam $work para arquivos auxiliares

echo "== [1/3] port $recipe (${COMMIT:0:7})"
src="$ROOT/games/.src/$recipe-$COMMIT"
if [ ! -d "$src/.git" ]; then
  rm -rf "$src"; mkdir -p "$src"
  git -C "$src" init -q
  git -C "$src" remote add origin "$REPO"
  git -C "$src" fetch -q --depth 1 origin "$COMMIT"
  git -C "$src" checkout -q FETCH_HEAD
  git -C "$src" submodule update -q --init --recursive
fi
rm -rf "$aw"; mkdir -p "$aw"
cp "$ROM" "$aw/game.bin"; ROM="$aw/game.bin"
cp -a "$src" "$aw/src"
cd "$aw/src"
HOST_ARGS=()
recipe_prepare

echo "== [2/3] gerando o C e compilando para x86_64"
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release \
  "${CMAKE_ARGS[@]}" "${HOST_ARGS[@]}" > "$aw/linux.log" 2>&1 || { grep -A5 'CMake Error' "$aw/linux.log" >&2; exit 1; }
ninja -C build "$EXE" >> "$aw/linux.log" 2>&1 || { grep -m5 -E 'error|FAILED' "$aw/linux.log" >&2; exit 1; }

echo "== [3/3] pacote"
rm -rf "$out"; mkdir -p "$out/$name"
strip -o "$out/$name/$EXE" "build/$EXE"
cp "$ROM" "$out/$name/game.bin"
printf '#!/bin/sh\ncd "$(dirname "$0")" && exec ./%s --no-launcher "$PWD/game.bin" "$@"\n' "$EXE" > "$out/$name/$name"
chmod +x "$out/$name/$name"
tar -C "$out" -czf "$out/$name.tar.gz" "$name"
cd "$ROOT"; rm -rf "$aw" "$out/$name"
echo "== pronto: $out/$name.tar.gz"

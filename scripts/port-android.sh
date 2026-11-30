#!/usr/bin/env bash
# Alvo Android do Recompendium: scripts/port-android.sh <nome> <rom.md|rom.bin>
# Mesma receita do port.sh (port publicado do jogo, versão pinada), compilada com o NDK e empacotada pela
# casca comum. Gera build/android-<nome>/<nome>.apk (ROM dentro: só da instância do dono).
# Jogos sem receita (recomp genérico) ainda não têm APK. RC_ANDROID_WORK: outro disco para o trabalho.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
name="$1"; ROM="$(realpath "$2")"
out="$ROOT/build/android-$name"
aw="${RC_ANDROID_WORK:-$ROOT/games}/android-$name"
NDK="$ANDROID_HOME/ndk/27.1.12297006"

sha=$(sha1sum "$ROM" | cut -c1-40)
recipe=$(awk -F'\t' -v s="$sha" '$1==s {print $2}' "$ROOT/games.tsv")
[ -n "$recipe" ] || { echo "sem APK: o recomp genérico do Mega Drive ainda não gera Android" >&2; exit 3; }
shell="$(bash "$ROOT/scripts/android-shell.sh")"
# shellcheck disable=SC1091
source "$ROOT/recipes/common.sh"
# shellcheck disable=SC1090
source "$ROOT/recipes/$recipe.sh"
work="$aw"   # as receitas usam $work para arquivos auxiliares (gerador nativo)

echo "== [1/4] port $recipe (${COMMIT:0:7})"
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

# motor antigo: o gerador (GenesisRecomp) é compilado no mesmo build; aqui ele precisa ser nativo da máquina
if [ ${#HOST_ARGS[@]} -eq 0 ]; then
  gen="$(find . -path '*/cmake/GenesisRecompGenerated.cmake' | head -1)"; eng="$(dirname "$(dirname "$gen")")"
  cmake -S "$eng/recompiler" -B "$aw/host" -DCMAKE_BUILD_TYPE=Release > "$aw/host.log" 2>&1
  cmake --build "$aw/host" --parallel >> "$aw/host.log" 2>&1
  sed -i "s|COMMAND GenesisRecomp \${_recompiler_args}|COMMAND \"$aw/host/GenesisRecomp\" \${_recompiler_args}|" "$gen"
  grep -q "$aw/host/GenesisRecomp" "$gen" || { echo "erro: não consegui apontar o gerador nativo" >&2; exit 1; }
fi

echo "== [2/4] gerando o C e compilando para ARM64 (libmain.so)"
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake" \
  -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-29 -DANDROID_STL=c++_shared \
  -DCMAKE_PROJECT_INCLUDE="$shell/cmake/rc-android.cmake" -DRC_ANDROID_TARGET="$EXE" \
  -DRC_SDL2_SOURCE="$shell/sdl2" -DSDL2_DIR="$shell/cmake/sdl2" \
  "${CMAKE_ARGS[@]}" "${HOST_ARGS[@]}" > "$aw/android.log" 2>&1 || { grep -A5 'CMake Error' "$aw/android.log" >&2; exit 1; }
ninja -C build "$EXE" SDL2 >> "$aw/android.log" 2>&1 || { grep -m5 -E 'error|FAILED' "$aw/android.log" >&2; exit 1; }

echo "== [3/4] arquivos do jogo"
st="$aw/stage"; mkdir -p "$st/jni/arm64-v8a" "$st/assets/game"
llvm="$NDK/toolchains/llvm/prebuilt/linux-x86_64"
"$llvm/bin/llvm-strip" -o "$st/jni/arm64-v8a/libmain.so" build/libmain.so
"$llvm/bin/llvm-strip" -o "$st/jni/arm64-v8a/libSDL2.so" build/rc-sdl2/libSDL2.so
cp "$llvm/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so" "$st/jni/arm64-v8a/"
cp "$ROM" "$st/assets/game/game.bin"

echo "== [4/4] APK"
bash "$shell/build-apk.sh" --out "$out/$name.apk" --app-id "dev.recompendium.genesis.$name" \
  --title "$(awk -F'\t' -v s="$sha" '$1==s {print $3}' "$ROOT/games.tsv" | sed -E 's/ *\(.*$//')" \
  --sdl 2 --sdl-java "$shell/sdl2/android-project/app/src/main/java" --libs "SDL2,main" \
  --jni "$st/jni" --assets "$st/assets" --args "--no-launcher|@FILES@/game.bin" --pad genesis --log "$aw/gradle.log"
cd "$ROOT"; rm -rf "$aw"
echo "== pronto: $out/$name.apk"

#!/bin/bash
#
# tests/deps_test.sh — testes do comando `deps` (lib/deps.sh).
#
# Usa brew/apt-get/sudo FALSOS num PATH isolado: nada é instalado de verdade.
#
set -euo pipefail

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$TEST_DIR/.." && pwd)"

export CP_SCRIPT_DIR="$REPO_DIR"
# shellcheck source=../lib/common.sh
source "$REPO_DIR/lib/common.sh"
# shellcheck source=../lib/deps.sh
source "$REPO_DIR/lib/deps.sh"

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# fake_bin <dir> <nome> <corpo>: cria um executável falso que registra a chamada.
fake_bin() {
  mkdir -p "$1"
  printf '#!/bin/sh\necho "%s $*" >> "%s/calls.log"\n%s\n' "$2" "$work" "$3" > "$1/$2"
  /bin/chmod +x "$1/$2"
}
# O "instalador" cria um magick falso no mesmo PATH.
installs_magick='printf "#!/bin/sh\\n" > "${0%/*}/magick"; /bin/chmod +x "${0%/*}/magick"'

# --- WSL/Linux: apt-get via sudo --------------------------------------------------
bin="$work/apt"
fake_bin "$bin" sudo 'exec "$@"'
fake_bin "$bin" apt-get "[ \"\$1\" = install ] && $installs_magick; exit 0"
( PATH="$bin"; CP_PLATFORM=windows; deps_run ) > "$work/out" 2>&1 || { cat "$work/out"; fail "deps via apt-get falhou"; }
grep -q 'apt-get install -y imagemagick' "$work/calls.log" || fail "apt-get install imagemagick não foi chamado"
pass "WSL: instala imagemagick via sudo apt-get"

# --- Já instalado: não chama nada -------------------------------------------------
: > "$work/calls.log"
( PATH="$bin"; CP_PLATFORM=windows; deps_run ) > "$work/out" 2>&1 || fail "deps com ImageMagick presente falhou"
grep -q 'já instalado' "$work/out" || fail "deveria avisar que já está instalado"
[ ! -s "$work/calls.log" ] || fail "não deveria chamar o instalador se já está instalado"
pass "não reinstala quando magick/convert já existe"

# --- macOS: brew ----------------------------------------------------------------
: > "$work/calls.log"
bin="$work/brew"
fake_bin "$bin" brew "$installs_magick"
( PATH="$bin"; CP_PLATFORM=macos; deps_run ) > "$work/out" 2>&1 || { cat "$work/out"; fail "deps via brew falhou"; }
grep -q 'brew install imagemagick' "$work/calls.log" || fail "brew install imagemagick não foi chamado"
pass "macOS: instala imagemagick via brew"

# --- Sem instalador: falha com mensagem -----------------------------------------
mkdir -p "$work/vazio"
if ( PATH="$work/vazio"; CP_PLATFORM=windows; deps_run ) > "$work/out" 2>&1; then
  fail "deveria falhar sem apt-get/winget"
fi
grep -q 'Instale manualmente' "$work/out" || fail "mensagem de instalação manual ausente"
pass "sem instalador conhecido, falha com instrução manual"

printf '\nTodos os testes de deps passaram.\n'

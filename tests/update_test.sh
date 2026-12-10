#!/bin/bash
#
# tests/update_test.sh — testes de lib/update.sh (update_fetch).
#
# Valida que update_fetch baixa e extrai o tarball da ferramenta para o
# diretório de destino. Usa o hook CP_UPDATE_URL apontando para um tarball
# `file://` local, para rodar de forma determinística e sem acesso à rede.
# O tarball de mentira reproduz o layout de um archive do GitHub (todo o
# conteúdo do repo sob uma pasta de topo "claude-profiler-<algo>/"), para
# que o teste também cubra a remoção dessa pasta de topo (strip-components).
#
set -euo pipefail

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$TEST_DIR/.." && pwd)"

export CP_SCRIPT_DIR="$REPO_DIR"
# shellcheck source=../lib/common.sh
source "$REPO_DIR/lib/common.sh"
# shellcheck source=../lib/update.sh
source "$REPO_DIR/lib/update.sh"

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# --- Monta um tarball "de mentira" com o layout de um archive do GitHub -------
# O GitHub empacota o repositório sob uma pasta de topo (ex.:
# claude-profiler-main/). update_fetch deve remover essa pasta e deixar o
# conteúdo do repo diretamente na raiz do destino.
src="$work/claude-profiler-fake"
mkdir -p "$src/lib"
printf '#!/bin/bash\necho fake install\n' > "$src/install.sh"
printf 'CP_VERSION="9.9.9"\n'             > "$src/lib/common.sh"
printf '#!/bin/bash\necho fake cli\n'     > "$src/claude-profiler"

tarball="$work/fake.tar.gz"
tar -czf "$tarball" -C "$work" "claude-profiler-fake"

# --- Caminho feliz: download + extração ---------------------------------------
dest="$work/dest"
mkdir -p "$dest"
export CP_UPDATE_URL="file://$tarball"
update_fetch "$dest" "irrelevante" >/dev/null 2>&1 \
  || fail "update_fetch retornou erro com um tarball válido"

[ -f "$dest/install.sh" ] \
  || fail "install.sh não foi extraído para a raiz do destino"
pass "install.sh extraído na raiz do destino (pasta de topo removida)"

[ -f "$dest/lib/common.sh" ] \
  || fail "lib/common.sh não foi extraído"
grep -q 'CP_VERSION="9.9.9"' "$dest/lib/common.sh" \
  || fail "conteúdo de lib/common.sh não confere com o do tarball"
pass "árvore do repositório extraída com o conteúdo correto"

[ -f "$dest/claude-profiler" ] \
  || fail "executável claude-profiler não foi extraído"
pass "executável claude-profiler extraído"

# --- Caminho de erro: download inexistente deve falhar ------------------------
dest2="$work/dest2"
mkdir -p "$dest2"
export CP_UPDATE_URL="file://$work/nao-existe.tar.gz"
if update_fetch "$dest2" "irrelevante" >/dev/null 2>&1; then
  fail "update_fetch deveria falhar quando o download não existe"
fi
pass "update_fetch falha corretamente quando o download não existe"

# =============================================================================
# update_run — integração em sandbox (CP_HOME temporário + tarball falso cujo
# install.sh só escreve nesse CP_HOME, sem tocar em ~/.zshrc, symlinks, etc.)
# =============================================================================

# Constrói um tarball falso a partir de uma pasta-repo montada em $1, cujo
# claude-profiler-fake/install.sh e lib/common.sh são fornecidos pelo teste.
# Ecoa o caminho do .tar.gz gerado.
make_fake_tarball() {
  local root="$1"          # diretório onde montar o repo falso
  local version="$2"       # CP_VERSION que o install.sh vai instalar
  local install_body="$3"  # corpo do install.sh
  local repo="$root/claude-profiler-fake"
  mkdir -p "$repo/lib"
  printf 'CP_VERSION="%s"\n' "$version" > "$repo/lib/common.sh"
  printf '#!/bin/bash\necho fake cli\n'  > "$repo/claude-profiler"
  printf '%s\n' "$install_body"          > "$repo/install.sh"
  chmod +x "$repo/install.sh"
  tar -czf "$root/fake.tar.gz" -C "$root" "claude-profiler-fake"
  printf '%s' "$root/fake.tar.gz"
}

# install.sh falso "bom": copia lib/common.sh para dentro de CP_HOME e cria
# um marcador novo. Respeita a env var CP_HOME (como o install.sh real).
GOOD_INSTALL='#!/bin/bash
set -euo pipefail
D="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
H="${CP_HOME:-$HOME/.claude-profiler}"
mkdir -p "$H/lib"
cp "$D/lib/common.sh" "$H/lib/common.sh"
cp "$D/claude-profiler" "$H/claude-profiler"
touch "$H/NEW_MARKER"'

# --- Caminho feliz: update_run atualiza CP_HOME e reporta a nova versão -------
run1="$(mktemp -d)"
home1="$run1/home"
mkdir -p "$home1/lib"
printf 'CP_VERSION="1.0.0"\n' > "$home1/lib/common.sh"   # "instalação" atual
touch "$home1/OLD_MARKER"

tb1="$(make_fake_tarball "$run1/pkg" "9.9.9" "$GOOD_INSTALL")"
export CP_HOME="$home1"
export CP_UPDATE_URL="file://$tb1"
export CP_GUI_APP="$run1/sem-gui"   # sem GUI instalada: update_gui não faz nada

out1="$run1/out.txt"
if ! update_run > "$out1" 2>&1; then
  cat "$out1" >&2
  fail "update_run retornou erro no caminho feliz"
fi

grep -q 'CP_VERSION="9.9.9"' "$home1/lib/common.sh" \
  || fail "CP_HOME/lib/common.sh não foi atualizado para a nova versão"
[ -f "$home1/NEW_MARKER" ] \
  || fail "o novo conteúdo (NEW_MARKER) não foi instalado em CP_HOME"
pass "update_run instalou a nova versão em CP_HOME"

# A versão "anterior" reportada é o CP_VERSION carregado (não um literal fixo,
# para o teste não quebrar a cada bump de versão); a "nova" vem do tarball.
grep -q '9.9.9' "$out1"        || fail "update_run não reportou a nova versão (9.9.9)"
grep -q "$CP_VERSION" "$out1"  || fail "update_run não reportou a versão anterior (v$CP_VERSION)"
pass "update_run reportou a transição de versão (v$CP_VERSION → 9.9.9)"

rm -rf "$run1"
unset CP_HOME CP_UPDATE_URL

# --- Falha no install: update_run deve restaurar o backup ---------------------
run2="$(mktemp -d)"
home2="$run2/home"
mkdir -p "$home2/lib"
printf 'CP_VERSION="1.0.0"\n' > "$home2/lib/common.sh"
touch "$home2/OLD_MARKER"

# install.sh que danifica CP_HOME e então falha — força o caminho de restore.
BAD_INSTALL='#!/bin/bash
H="${CP_HOME:-$HOME/.claude-profiler}"
rm -rf "$H/lib"
exit 1'
tb2="$(make_fake_tarball "$run2/pkg" "9.9.9" "$BAD_INSTALL")"
export CP_HOME="$home2"
export CP_UPDATE_URL="file://$tb2"

if update_run >/dev/null 2>&1; then
  fail "update_run deveria retornar erro quando o install falha"
fi
pass "update_run falha quando o install falha"

[ -f "$home2/lib/common.sh" ] \
  || fail "backup não foi restaurado: lib/common.sh sumiu após a falha"
grep -q 'CP_VERSION="1.0.0"' "$home2/lib/common.sh" \
  || fail "backup não foi restaurado com a versão anterior"
[ -f "$home2/OLD_MARKER" ] \
  || fail "backup não foi restaurado: OLD_MARKER sumiu"
pass "update_run restaurou o backup após falha no install"

rm -rf "$run2"
unset CP_HOME CP_UPDATE_URL

# =============================================================================
# update_gui — macOS, com curl/defaults/hdiutil/ditto FALSOS num PATH isolado.
# =============================================================================
g="$(mktemp -d)"
trap 'rm -rf "$work" "$g"' EXIT
mkdir -p "$g/bin" "$g/tmp"
fake() { printf '#!/bin/bash\n%s\n' "$2" > "$g/bin/$1"; chmod +x "$g/bin/$1"; }
# curl -I devolve o redirect de /releases/latest; curl -o "baixa" o dmg.
fake curl 'if [ "$1" = -fsI ]; then printf "HTTP/2 302\r\nlocation: https://x/releases/tag/v$(cat "'"$g"'/tag")\r\n"; exit 0; fi
while [ $# -gt 0 ]; do [ "$1" = -o ] && echo dmg > "$2"; shift; done'
fake defaults 'cat "$2.plist.version"'  # defaults read <plist sem .plist> <chave>
fake hdiutil '[ "$1" = attach ] && { mnt="${@: -2:1}"; mkdir -p "$mnt/Claude Profiler.app"; echo nova > "$mnt/Claude Profiler.app/marca"; }; exit 0'
fake ditto 'cp -R "$1" "$2"'
gui="$g/Claude Profiler.app"
mkdir -p "$gui/Contents"; echo 1.0.0 > "$gui/Contents/Info.plist.version"
run_gui() { ( PATH="$g/bin:$PATH"; CP_PLATFORM=macos; CP_GUI_APP="$gui"; update_gui "$g/tmp" ) 2>&1; }

echo 1.0.0 > "$g/tag"
out="$(run_gui)" || fail "update_gui falhou com a GUI já atualizada: $out"
case "$out" in *"já está na v1.0.0"*) ;; *) fail "não reconheceu a GUI atualizada: $out" ;; esac
[ ! -e "$gui/marca" ] || fail "trocou a GUI mesmo já atualizada"
pass "update_gui: GUI na versão da release não é reinstalada"

echo 2.0.0 > "$g/tag"
out="$(run_gui)" || fail "update_gui falhou na atualização: $out"
[ "$(cat "$gui/marca" 2>/dev/null)" = nova ] || fail "GUI não foi trocada pela do dmg: $out"
[ ! -e "$gui.new" ] || fail "sobrou a cópia temporária $gui.new"
pass "update_gui: troca a GUI pela versão nova da release"

out="$( PATH="$g/bin:$PATH"; CP_PLATFORM=macos; CP_GUI_APP="$g/nada.app"; update_gui "$g/tmp" 2>&1 )" \
  || fail "update_gui sem GUI instalada deveria ser no-op"
[ -z "$out" ] || fail "update_gui sem GUI instalada não deveria fazer nada: $out"
pass "update_gui: sem GUI instalada, não faz nada"

printf '\nTodos os testes de update passaram.\n'

#!/bin/bash
#
# tests/windows_test.sh — testes do backend Windows (lib/windows.sh).
#
# Roda só no WSL/Git Bash. Tudo acontece em uma pasta temporária do Windows,
# com um claude.exe FALSO (cópia do whoami.exe): nada é escrito no Menu
# Iniciar, no ~/.zshrc nem no profiles.json reais, e nenhum Claude é aberto.
#
set -euo pipefail

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$TEST_DIR/.." && pwd)"

export CP_SCRIPT_DIR="$REPO_DIR"
# shellcheck source=../lib/common.sh
source "$REPO_DIR/lib/common.sh"
if [ "$CP_PLATFORM" != "windows" ]; then
  printf 'SKIP: testes do Windows só rodam no WSL/Git Bash\n'
  exit 0
fi

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

if command -v wslpath >/dev/null 2>&1; then topath() { wslpath -u "$1"; }; else topath() { cygpath -u "$1"; }; fi
wtemp="$(topath "$(powershell.exe -NoProfile -Command '[IO.Path]::GetTempPath()' | tr -d '\r')")"
work="${wtemp%/}/claude-profiler-test-$$"
home="$(mktemp -d)"
trap 'rm -rf "$work" "$home"' EXIT
mkdir -p "$work/orig"
cp "$(topath 'C:\Windows\System32\whoami.exe')" "$work/orig/claude.exe"

cpx() {
  env -u CP_HOME -u CP_SCRIPT_DIR -u CP_PLATFORM \
      HOME="$home" SHELL=/bin/zsh \
      CP_APPLICATIONS_DIR="$work/Programs" CP_APP_SUPPORT_DIR="$work/profiles" \
      CP_WIN_APPS_DIR="$work/apps" CP_ORIGINAL_APP="$work/orig" \
      CP_WIN_LAUNCH_EXE="$work/orig/claude.exe" \
      "$REPO_DIR/claude-profiler" "$@"
}
log="$home/out.log"
run() { cpx "$@" > "$log" 2>&1 || { cat "$log" >&2; fail "'$*' retornou erro"; }; }

# --- add full ------------------------------------------------------------------
run add Trabalho
[ -f "$work/Programs/Claude Trabalho.lnk" ] || fail "atalho do perfil full não foi criado"
[ -f "$work/apps/Claude Trabalho/claude.exe" ] || fail "perfil full não copiou o Claude"
[ -d "$work/profiles/Claude-Trabalho/user-data" ] || fail "user-data do perfil não foi criado"
grep -q '"type": "full"' "$home/.claude-profiler/profiles.json" || fail "profiles.json sem type=full"
grep -q "^alias claude-trabalho=" "$home/.zshrc_claude_aliases" || fail "alias não criado"
pass "add cria atalho, cópia local, user-data e alias"

# O atalho abre a CÓPIA local, com o --user-data-dir do perfil.
cpx doctor > "$log" 2>&1 || true
grep -q 'atalho abre .*apps\\Claude Trabalho\\claude.exe' "$log" || { cat "$log"; fail "atalho full não aponta para a cópia local"; }
grep -q 'atalho usa o --user-data-dir do perfil' "$log" || fail "atalho sem --user-data-dir"
! grep -q '\[fail\]' "$log" || { cat "$log"; fail "doctor reportou falhas"; }
pass "doctor valida o atalho full (alvo e --user-data-dir)"

# --- add wrapper ---------------------------------------------------------------
run add "Cliente B" --wrapper --icon "$REPO_DIR/assets/icon_background.png"
grep -qi 'ignorad' "$log" || fail "--icon deveria ser ignorado no modo wrapper"
[ -f "$work/Programs/Claude Cliente B.lnk" ] || fail "atalho wrapper não criado"
[ ! -e "$work/apps/Claude Cliente B" ] || fail "wrapper não deveria copiar o Claude"
grep -q '"type": "wrapper"' "$home/.claude-profiler/profiles.json" || fail "profiles.json sem type=wrapper"
cpx doctor > "$log" 2>&1 || true
grep -q 'atalho abre .*orig\\claude.exe' "$log" || { cat "$log"; fail "atalho wrapper não abre o Claude instalado"; }
pass "add --wrapper cria só o atalho para o Claude instalado"

# --- ícone ---------------------------------------------------------------------
run add Pessoal --icon "$REPO_DIR/assets/icon_background.png"
ico="$work/apps/Claude Pessoal/profile.ico"
[ -s "$ico" ] || fail ".ico não foi gerado"
[ "$(head -c 4 "$ico" | od -An -tx1 | tr -d ' ')" = "00000100" ] || fail "profile.ico não tem cabeçalho ICO"
grep -qF "$REPO_DIR/assets/icon_background.png" "$home/.claude-profiler/profiles.json" || fail "ícone não registrado"
pass "--icon png gera .ico e registra o ícone"

# --- rename preserva dados e ícone --------------------------------------------
echo conversa > "$work/profiles/Claude-Pessoal/user-data/dado.txt"
run rename Pessoal "Pessoal Novo"
[ -f "$work/profiles/Claude-Pessoal-Novo/user-data/dado.txt" ] || fail "rename perdeu os dados"
[ ! -e "$work/Programs/Claude Pessoal.lnk" ] && [ ! -e "$work/apps/Claude Pessoal" ] || fail "rename deixou o perfil antigo"
[ -s "$work/apps/Claude Pessoal Novo/profile.ico" ] || fail "rename perdeu o ícone"
pass "rename move dados, atalho, cópia e ícone"

# --- repair --------------------------------------------------------------------
rm "$work/Programs/Claude Trabalho.lnk"
rm -rf "$work/apps/Claude Pessoal Novo"
run repair
[ -f "$work/Programs/Claude Trabalho.lnk" ] || fail "repair não recriou o atalho"
[ -f "$work/apps/Claude Pessoal Novo/claude.exe" ] || fail "repair não recriou a cópia local"
cpx doctor > "$log" 2>&1 || true
! grep -q '\[fail\]' "$log" || { cat "$log"; fail "doctor ainda reporta falhas após repair"; }
pass "repair recria atalho e cópia local"

# --- sync ----------------------------------------------------------------------
run sync
grep -q '3 ok, 0 com falha' "$log" || { cat "$log"; fail "sync não sincronizou os 3 perfis"; }
pass "sync recria todos os perfis"

# --- export/import preserva dados e tipo ---------------------------------------
echo oi > "$work/profiles/Claude-Cliente-B/user-data/x.txt"
run export cliente-b "$home/cb.zip"
run remove cliente-b --yes
[ ! -e "$work/profiles/Claude-Cliente-B" ] || fail "remove --yes não apagou a configuração"
run import "$home/cb.zip"
[ "$(cat "$work/profiles/Claude-Cliente-B/user-data/x.txt")" = "oi" ] || fail "import não restaurou os dados"
grep -q '"type": "wrapper"' "$home/.claude-profiler/profiles.json" || fail "import perdeu type=wrapper"
[ ! -e "$work/apps/Claude Cliente B" ] || fail "import recriou o wrapper como full"
pass "export/import preservam dados e tipo"

# --- status --------------------------------------------------------------------
run status
grep -q 'Claude Trabalho' "$log" && grep -q 'Não' "$log" || { cat "$log"; fail "status inesperado"; }
pass "status lista os perfis parados"

# --- remove full apaga a cópia local -------------------------------------------
run remove trabalho --yes
[ ! -e "$work/Programs/Claude Trabalho.lnk" ] && [ ! -e "$work/apps/Claude Trabalho" ] || fail "remove deixou atalho/cópia"
pass "remove apaga atalho e cópia local"

printf '\nTodos os testes do Windows passaram.\n'

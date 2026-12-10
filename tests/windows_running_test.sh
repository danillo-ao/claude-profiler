#!/bin/bash
#
# tests/windows_running_test.sh — perfis abertos no Windows: bundle_remove não
# os apaga e `stop` os encerra. Só no WSL. Usa uma pasta de teste no %TEMP% do
# Windows com executáveis do sistema rodando com o nome claude.exe; nenhum
# perfil real é tocado.
#
set -euo pipefail

grep -qi microsoft /proc/version 2>/dev/null || { echo "SKIP: só roda no WSL"; exit 0; }

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$TEST_DIR/.." && pwd)"
export CP_SCRIPT_DIR="$REPO_DIR"
for m in common metadata icon alias launcher bundle profile windows; do
  # shellcheck source=/dev/null
  source "$REPO_DIR/lib/$m.sh"
done

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

CP_WIN_APPS_DIR="$(mktemp -d "$WIN_LOCALAPPDATA/Temp/cp-remove-test.XXXXXX")"
app="$CP_WIN_APPS_DIR/Claude Teste.lnk"
payload="$(win_payload_dir "$app")"
mkdir -p "$payload"
cp /mnt/c/Windows/System32/timeout.exe "$payload/$WIN_EXE"
touch "$app"
pid=""
cleanup() {
  [ -z "$pid" ] || win_ps "Stop-Process -Id $pid -ErrorAction SilentlyContinue" >/dev/null 2>&1 || true
  rm -rf "$CP_WIN_APPS_DIR"
}
trap cleanup EXIT

pid="$(win_ps "(Start-Process -WindowStyle Hidden -PassThru -FilePath $(win_psq "$(win_path "$payload/$WIN_EXE")") -ArgumentList '/t','60','/nobreak').Id")"
sleep 1

win_payload_in_use "$payload" || fail "não detectou o claude.exe rodando de dentro da pasta"
pass "detecta perfil aberto"

if out="$(bundle_remove "$app" 2>&1)"; then fail "bundle_remove deveria recusar um perfil aberto"; fi
case "$out" in *"está aberto"*) ;; *) fail "mensagem inesperada: $out" ;; esac
[ -f "$app" ] && [ -f "$payload/$WIN_EXE" ] || fail "apagou arquivos de um perfil aberto"
pass "recusa remover perfil aberto, sem apagar nada"

win_ps "Stop-Process -Id $pid" >/dev/null; pid=""; sleep 1
win_payload_in_use "$payload" && fail "ainda acha que o perfil está aberto"
bundle_remove "$app" >/dev/null 2>&1 || fail "bundle_remove falhou com o perfil fechado"
[ ! -e "$app" ] && [ ! -e "$payload" ] || fail "não removeu o perfil fechado"
pass "remove normalmente com o perfil fechado"

# --- stop -----------------------------------------------------------------------
# Perfil num CP_HOME de teste; os "claude.exe" são cópias do cmd.exe esperando
# com ping, e o --user-data-dir vai num comentário (rem) da linha de comando.
CP_HOME="$CP_WIN_APPS_DIR/home"; CP_DB_FILE="$CP_HOME/profiles.json"
config="$CP_WIN_APPS_DIR/config/Claude-Teste"
mkdir -p "$payload" "$config" "$CP_WIN_APPS_DIR/fora"
touch "$app"
meta_add "teste" "Claude Teste" "$app" "$config" "" "1.0" "full"
cp /mnt/c/Windows/System32/cmd.exe "$payload/$WIN_EXE"
cp /mnt/c/Windows/System32/cmd.exe "$CP_WIN_APPS_DIR/fora/$WIN_EXE"
start_fake() { # <exe> <user-data-dir>
  win_ps "(Start-Process -WindowStyle Hidden -PassThru -FilePath $(win_psq "$(win_path "$1")") -ArgumentList '/c ping -n 30 127.0.0.1 >nul & rem --user-data-dir=$(win_path "$2")').Id"
}
p_dentro="$(start_fake "$payload/$WIN_EXE" "$CP_WIN_APPS_DIR/outro")"
p_udd="$(start_fake "$CP_WIN_APPS_DIR/fora/$WIN_EXE" "$config/user-data")"
p_outro="$(start_fake "$CP_WIN_APPS_DIR/fora/$WIN_EXE" "$CP_WIN_APPS_DIR/config/Claude-Teste2/user-data")"
pid="$p_outro" # cleanup encerra o que sobrar
sleep 1
alive() { [ -n "$(win_ps "Get-Process -Id $1 -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Id")" ]; }

out="$(profile_stop teste 2>&1)" || fail "stop falhou: $out"
case "$out" in *"encerrado (2 processos)"*) ;; *) fail "stop deveria encerrar 2 processos: $out" ;; esac
alive "$p_dentro" && fail "não encerrou o claude.exe da cópia do perfil"
alive "$p_udd" && fail "não encerrou o claude.exe com o --user-data-dir do perfil"
pass "stop encerra os processos do perfil (cópia local e --user-data-dir)"
alive "$p_outro" || fail "stop encerrou o processo de OUTRO perfil"
pass "stop não toca em outro perfil"

out="$(profile_stop teste 2>&1)" || fail "stop falhou sem processos: $out"
case "$out" in *"não está aberto"*) ;; *) fail "mensagem inesperada sem processos: $out" ;; esac
pass "stop avisa quando o perfil não está aberto"

printf '\nTodos os testes de perfis abertos no Windows passaram.\n'

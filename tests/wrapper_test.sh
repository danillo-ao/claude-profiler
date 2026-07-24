#!/bin/bash
#
# tests/wrapper_test.sh — testes do modo wrapper (add --wrapper).
#
# Cobre:
#   A) o novo campo `type` em profiles.json (metadata.sh);
#   B) bundle_create_wrapper (bundle.sh) contra um Claude.app FALSO montado
#      em temp (sem depender do Claude Desktop real).
#
set -euo pipefail

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$TEST_DIR/.." && pwd)"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# CP_HOME em temp para o profiles.json de teste não tocar o real.
export CP_HOME="$work/cphome"
mkdir -p "$CP_HOME"
export CP_SCRIPT_DIR="$REPO_DIR"

# shellcheck source=../lib/common.sh
source "$REPO_DIR/lib/common.sh"
# shellcheck source=../lib/metadata.sh
source "$REPO_DIR/lib/metadata.sh"
# shellcheck source=../lib/icon.sh
source "$REPO_DIR/lib/icon.sh"
# shellcheck source=../lib/launcher.sh
source "$REPO_DIR/lib/launcher.sh"
# shellcheck source=../lib/bundle.sh
source "$REPO_DIR/lib/bundle.sh"

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

# =============================================================================
# A) Campo `type` em profiles.json
# =============================================================================

meta_add "trab" "Claude Trab" "/Applications/Claude Trab.app" "$work/cfg-trab" "" "1.0.0" "wrapper"
[ "$(meta_get trab type)" = "wrapper" ] \
  || fail "type=wrapper não fez round-trip (leu: '$(meta_get trab type)')"
pass "type=wrapper faz round-trip no profiles.json"

meta_add "pess" "Claude Pess" "/Applications/Claude Pess.app" "$work/cfg-pess" "" "1.0.0"
[ "$(meta_get pess type)" = "full" ] \
  || fail "meta_add sem type deveria assumir 'full' (leu: '$(meta_get pess type)')"
pass "meta_add sem argumento type assume 'full'"

# Retrocompatibilidade: um profiles.json legado (sem a chave type) é lido como
# full.
cat > "$CP_HOME/profiles.json" <<'JSON'
{
  "profiles": [
  {
    "id": "legado",
    "name": "Claude Legado",
    "app": "/Applications/Claude Legado.app",
    "config": "/tmp/x",
    "icon": "",
    "version": "1.0.0",
    "created_at": "2026-01-01T00:00:00Z",
    "last_sync": "2026-01-01T00:00:00Z"
  }
  ]
}
JSON
[ "$(meta_get legado type)" = "full" ] \
  || fail "perfil legado sem type deveria ser lido como 'full' (leu: '$(meta_get legado type)')"
pass "perfil legado (sem type) é lido como 'full'"

printf '\n(A) metadata OK\n'

# =============================================================================
# B) bundle_create_wrapper contra um Claude.app FALSO
# =============================================================================

# Monta um Claude.app mínimo em temp e aponta CP_ORIGINAL_APP para ele.
orig="$work/FakeClaude.app"
mkdir -p "$orig/Contents/MacOS" "$orig/Contents/Resources"
cat > "$orig/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>Claude</string>
  <key>CFBundleIdentifier</key><string>com.anthropic.claude</string>
  <key>CFBundleShortVersionString</key><string>1.24.99</string>
  <key>CFBundleIconFile</key><string>electron.icns</string>
</dict>
</plist>
PLIST
printf '#!/bin/bash\necho "electron original"\n' > "$orig/Contents/MacOS/Claude"
chmod +x "$orig/Contents/MacOS/Claude"
printf 'ICNS-FAKE' > "$orig/Contents/Resources/electron.icns"

export CP_ORIGINAL_APP="$orig"

wrap="$work/Claude Wrap.app"
wrap_cfg="$work/wrap-cfg"
bundle_create_wrapper "$wrap" "$wrap_cfg" "0" "Claude Wrap" >/dev/null 2>&1 \
  || fail "bundle_create_wrapper retornou erro"

# Info.plist: nome do perfil e versão herdada do original.
[ -f "$wrap/Contents/Info.plist" ] || fail "Info.plist da casca não foi criado"
got_name="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleName' "$wrap/Contents/Info.plist" 2>/dev/null || true)"
[ "$got_name" = "Claude Wrap" ] || fail "CFBundleName da casca errado (=$got_name)"
got_ver="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$wrap/Contents/Info.plist" 2>/dev/null || true)"
[ "$got_ver" = "1.24.99" ] || fail "versão da casca não herdou a do original (=$got_ver)"
pass "Info.plist da casca com nome próprio e versão do Claude original"

# Launcher: existe, executável, aponta para o binário ORIGINAL (absoluto),
# com --user-data-dir e CLAUDE_CONFIG_DIR do perfil.
launcher="$wrap/Contents/MacOS/Claude"
[ -x "$launcher" ] || fail "launcher da casca ausente/não-executável"
# A casca abre uma NOVA instância via LaunchServices (open -n -a). Executar o
# binário Electron diretamente não cria uma instância separada corretamente.
grep -q 'open -n -a' "$launcher" \
  || fail "launcher da casca deve usar 'open -n -a' para abrir nova instância"
grep -qF "$orig" "$launcher" \
  || fail "launcher não referencia o Claude.app ORIGINAL"
grep -q -- '--user-data-dir' "$launcher" || fail "launcher não define --user-data-dir"
grep -qF "$wrap_cfg" "$launcher" || fail "launcher não referencia o diretório do perfil"
pass "launcher-casca usa 'open -n -a' no Claude.app original com --user-data-dir"

# Argumentos extras (ex.: `claude-profiler open <perfil> -- --foo`) precisam
# chegar ao app, como já acontece no launcher do modo full.
grep -qF '"$@"' "$launcher" \
  || fail "launcher-casca não repassa argumentos extras (\"\$@\")"
pass "launcher-casca repassa argumentos extras ao app"

# --- Detecção de "em execução" para perfis casca -----------------------------
# Num perfil casca o processo é o binário ORIGINAL do Claude, então não pode
# ser identificado pelo caminho do bundle: a identificação é pelo --user-data-dir.
udd="$work/udd-em-execucao"
# O `; true` é essencial: com um único comando, o bash faz exec-replacement e
# se substitui pelo `sleep`, perdendo os argumentos da linha de comando (e
# então não haveria o que o pgrep encontrar).
bash -c 'sleep 30; true' fake-claude --user-data-dir="$udd" &
bg_pid=$!
sleep 0.4
cp_is_profile_running "/caminho/inexistente.app" "wrapper" "$udd" \
  || { kill "$bg_pid" 2>/dev/null || true; fail "perfil casca em execução não foi detectado"; }
pass "casca em execução é detectada pelo --user-data-dir"
kill "$bg_pid" 2>/dev/null || true
wait "$bg_pid" 2>/dev/null || true

if cp_is_profile_running "/caminho/inexistente.app" "wrapper" "$work/udd-que-nunca-rodou"; then
  fail "perfil casca parado não deveria ser reportado como em execução"
fi
pass "casca parada não é reportada como em execução"

# Ícone do Claude copiado.
[ -f "$wrap/Contents/Resources/electron.icns" ] || fail "ícone do Claude não foi copiado para a casca"
pass "ícone (.icns) do Claude copiado para a casca"

# NÃO copiou o Electron: sem binário local "Claude-bin".
[ ! -e "$wrap/Contents/MacOS/Claude-bin" ] || fail "casca não deveria ter cópia local do binário (Claude-bin)"
pass "casca não copiou o binário do Electron (sem Claude-bin)"

printf '\n(B) bundle_create_wrapper OK\n'

# =============================================================================
# C) End-to-end: `claude-profiler add --wrapper` em sandbox completo.
#    HOME e CP_APPLICATIONS_DIR são redirecionados para temp, então nada é
#    escrito no /Applications, no ~/.zshrc nem no profiles.json reais.
# =============================================================================

sandbox="$work/e2e"
mkdir -p "$sandbox/home" "$sandbox/Applications"

# Claude.app falso dentro do "/Applications" do sandbox.
fake="$sandbox/Applications/Claude.app"
mkdir -p "$fake/Contents/MacOS" "$fake/Contents/Resources"
cp "$orig/Contents/Info.plist"               "$fake/Contents/Info.plist"
cp "$orig/Contents/MacOS/Claude"             "$fake/Contents/MacOS/Claude"
cp "$orig/Contents/Resources/electron.icns"  "$fake/Contents/Resources/electron.icns"
chmod +x "$fake/Contents/MacOS/Claude"

e2e_log="$work/e2e.log"
env -u CP_HOME -u CP_ORIGINAL_APP -u CP_SCRIPT_DIR \
    HOME="$sandbox/home" CP_APPLICATIONS_DIR="$sandbox/Applications" \
    "$REPO_DIR/claude-profiler" add "Teste Wrap" --wrapper > "$e2e_log" 2>&1 \
  || { cat "$e2e_log" >&2; fail "'add --wrapper' retornou erro"; }

e2e_app="$sandbox/Applications/Claude Teste Wrap.app"
[ -d "$e2e_app" ] || fail "casca não foi criada em $e2e_app"
pass "e2e: add --wrapper criou a casca em Applications"

grep -q '"type": "wrapper"' "$sandbox/home/.claude-profiler/profiles.json" \
  || fail "profiles.json não registrou type=wrapper"
pass "e2e: profiles.json registrou type=wrapper"

grep -q "^alias claude-teste-wrap=" "$sandbox/home/.zshrc_claude_aliases" \
  || fail "alias do perfil wrapper não foi criado"
pass "e2e: alias criado normalmente para o perfil wrapper"

grep -q 'open -n -a' "$e2e_app/Contents/MacOS/Claude" \
  || fail "launcher da casca não usa 'open -n -a'"
grep -qF "$fake" "$e2e_app/Contents/MacOS/Claude" \
  || fail "launcher da casca não referencia o Claude.app original"
grep -q -- '--user-data-dir' "$e2e_app/Contents/MacOS/Claude" \
  || fail "launcher da casca não define --user-data-dir"
pass "e2e: launcher abre o Claude.app original via open -n -a com --user-data-dir"

[ ! -e "$e2e_app/Contents/MacOS/Claude-bin" ] \
  || fail "casca não deveria conter cópia do Electron"
pass "e2e: nenhuma cópia do binário do Electron na casca"

# A casca deve ser ordens de grandeza menor que um bundle completo.
wrap_kb="$(du -sk "$e2e_app" | awk '{print $1}')"
[ "$wrap_kb" -lt 1024 ] || fail "casca deveria pesar poucos KB (mediu ${wrap_kb}KB)"
pass "e2e: casca é leve (${wrap_kb}KB)"

# --icon NÃO se aplica a perfis wrapper: a casca usa sempre o ícone do Claude
# original. A flag deve ser avisada como ignorada, sem alterar o ícone nem ser
# registrada em profiles.json.
cust_png="$sandbox/custom.png"
printf 'CONTEUDO-IRRELEVANTE' > "$cust_png"
icon_log="$work/e2e-icon.log"
env -u CP_HOME -u CP_ORIGINAL_APP -u CP_SCRIPT_DIR \
    HOME="$sandbox/home" CP_APPLICATIONS_DIR="$sandbox/Applications" \
    "$REPO_DIR/claude-profiler" add "Wrap Icone" --wrapper --icon "$cust_png" > "$icon_log" 2>&1 \
  || { cat "$icon_log" >&2; fail "'add --wrapper --icon' retornou erro"; }

grep -qi 'ignorad' "$icon_log" \
  || fail "esperado aviso de que --icon é ignorado em perfis wrapper"
pass "e2e: --icon avisa que é ignorado no modo wrapper"

icon_app="$sandbox/Applications/Claude Wrap Icone.app"
cmp -s "$icon_app/Contents/Resources/electron.icns" "$fake/Contents/Resources/electron.icns" \
  || fail "casca deveria manter o ícone ORIGINAL do Claude, não o passado em --icon"
pass "e2e: casca usa o ícone original do Claude mesmo com --icon"

if grep -qF "$cust_png" "$sandbox/home/.claude-profiler/profiles.json"; then
  fail "profiles.json não deveria registrar ícone customizado em perfil wrapper"
fi
pass "e2e: profiles.json não registra ícone customizado em perfil wrapper"

printf '\n(C) end-to-end OK\n'

# =============================================================================
# D) export/import preservam o tipo do perfil
#    Sem isso, exportar uma casca e reimportá-la produziria silenciosamente um
#    perfil FULL (cópia de ~GB) — justamente o que --wrapper evita.
# =============================================================================

cpx() {
  env -u CP_HOME -u CP_ORIGINAL_APP -u CP_SCRIPT_DIR \
      HOME="$sandbox/home" CP_APPLICATIONS_DIR="$sandbox/Applications" \
      "$REPO_DIR/claude-profiler" "$@"
}

zip_path="$sandbox/teste-wrap.zip"
cpx export "Teste Wrap" "$zip_path" >/dev/null 2>&1 \
  || fail "export de um perfil casca falhou"
[ -f "$zip_path" ] || fail "arquivo de export não foi gerado"

unzip -p "$zip_path" '*/metadata.json' 2>/dev/null | grep -q '"type": "wrapper"' \
  || fail "metadata.json exportado não registrou type=wrapper"
pass "export registra type=wrapper no metadata.json"

cpx remove "Teste Wrap" --yes >/dev/null 2>&1 || fail "remove do perfil casca falhou"
cpx import "$zip_path" >/dev/null 2>&1 || fail "import do perfil casca falhou"

grep -q '"type": "wrapper"' "$sandbox/home/.claude-profiler/profiles.json" \
  || fail "perfil importado perdeu o type=wrapper"
[ ! -e "$e2e_app/Contents/MacOS/Claude-bin" ] \
  || fail "import recriou a casca como perfil FULL (copiou o Electron)"
pass "import preserva o tipo wrapper (não vira cópia completa)"

printf '\n(D) export/import OK\n'
printf '\nTodos os testes de wrapper passaram.\n'

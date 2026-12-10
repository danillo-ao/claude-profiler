#!/bin/bash
#
# tests/gui_bridge_test.sh — testa o script de ponte que a GUI (gui/src-tauri)
# usa para chamar o claude-profiler. Roda com um HOME falso: nada real é tocado.
#
set -euo pipefail

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$TEST_DIR/.." && pwd)"

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# O script vive entre r#" e "# em main.rs.
script="$(awk '/r#"/{f=1;next} /^"#;/{f=0} f' "$REPO_DIR/gui/src-tauri/src/main.rs")"
[ -n "$script" ] || fail "script de ponte não encontrado em main.rs"
bridge() { HOME="$work/home" PATH="$work/bin:$PATH" bash -c "$script" claude-profiler "$@"; }

# --- Sem instalação: mensagem clara e código 127 --------------------------------
rc=0; out="$(bridge list)" || rc=$?
[ "$rc" = 127 ] || fail "esperado rc 127 sem instalação, veio $rc"
case "$out" in *"não está instalado"*) ;; *) fail "mensagem de instalação ausente: $out" ;; esac
pass "sem instalação, avisa e sai com 127"

# --- CLI falso que ecoa os argumentos, um por linha -----------------------------
mkdir -p "$work/home/.claude-profiler" "$work/bin"
printf '#!/bin/bash\nprintf "%%s\\n" "$@"\necho erro >&2\n' > "$work/home/.claude-profiler/claude-profiler"
chmod +x "$work/home/.claude-profiler/claude-profiler"
echo '{"profiles": []}' > "$work/home/.claude-profiler/profiles.json"

[ "$(bridge __json)" = '{"profiles": []}' ] || fail "__json não devolveu o profiles.json"
pass "__json devolve o profiles.json"

out="$(bridge add "Cliente A" --wrapper)"
[ "$out" = $'add\nCliente A\n--wrapper\nerro' ] || fail "argumentos/stderr não repassados: $out"
pass "repassa argumentos com espaço e junta o stderr"

# wslpath falso: só existe no WSL, aqui simulamos.
printf '#!/bin/sh\necho "/mnt/c/convertido"\n' > "$work/bin/wslpath"
chmod +x "$work/bin/wslpath"
out="$(bridge export porter 'C:\Users\Ana\a b.zip' /tmp/x)"
[ "$out" = $'export\nporter\n/mnt/c/convertido\n/tmp/x\nerro' ] || fail "caminho do Windows não convertido: $out"
pass "converte só caminhos do Windows (C:\\...)"

printf 'imagem' > "$work/icone.png"
[ "$(bridge __icon "$work/icone.png")" = "$(printf imagem | base64)" ] || fail "__icon não devolveu o base64 do arquivo"
rc=0; bridge __icon "$work/nao-existe.png" >/dev/null || rc=$?
[ "$rc" != 0 ] || fail "__icon com arquivo ausente deveria falhar"
pass "__icon devolve a imagem em base64 e falha se ela não existe"

printf '\nTodos os testes da ponte da GUI passaram.\n'

#!/bin/bash
#
# tests/json_valid_test.sh — testes de cp_json_valid (lib/common.sh).
#
# Regressão: o `doctor` validava profiles.json com `plutil -lint`, que NÃO
# entende JSON — falha em QUALQUER objeto JSON (inclusive um profiles.json
# perfeitamente válido, e até o seed vazio {"profiles": []}), reportando
# "JSON inválido" por engano. cp_json_valid usa `plutil -convert` (que entende
# JSON) e deve aceitar JSON válido e rejeitar JSON quebrado.
#
set -euo pipefail

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$TEST_DIR/.." && pwd)"

export CP_SCRIPT_DIR="$REPO_DIR"
# shellcheck source=../lib/common.sh
source "$REPO_DIR/lib/common.sh"

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# profiles.json válido, no MESMO formato que lib/metadata.sh gera (o objeto do
# array fica com indentação "peculiar", mas é JSON válido — foi exatamente
# esse arquivo que o doctor reprovou por engano).
good="$work/good.json"
printf '{\n  "profiles": [\n  {\n    "id": "porter",\n    "name": "Claude Porter"\n  }\n  ]\n}\n' > "$good"

# Seed vazio distribuído com a ferramenta.
empty="$work/empty.json"
printf '{\n  "profiles": []\n}\n' > "$empty"

# JSON genuinamente quebrado.
bad="$work/bad.json"
printf '{\n  "profiles": [ {"id":\n}\n' > "$bad"

cp_json_valid "$good" \
  || fail "cp_json_valid reprovou um profiles.json válido (com perfil)"
pass "aceita profiles.json válido (com perfil)"

cp_json_valid "$empty" \
  || fail "cp_json_valid reprovou o seed vazio {\"profiles\": []}"
pass "aceita o seed vazio"

if cp_has_cmd plutil || cp_has_cmd jq || cp_has_cmd python3; then
  if cp_json_valid "$bad"; then
    fail "cp_json_valid aceitou JSON quebrado"
  fi
  pass "rejeita JSON quebrado"
else
  printf 'SKIP: sem validador de JSON — validação de invalidez não exercida\n'
fi

printf '\nTodos os testes de cp_json_valid passaram.\n'

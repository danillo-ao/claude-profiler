#!/bin/bash
#
# Launcher gerado automaticamente pelo claude-profiler.
# NÃO EDITE ESTE ARQUIVO MANUALMENTE — suas alterações serão perdidas na
# próxima sincronização. Para corrigir um launcher quebrado, use:
#   claude-profiler repair
#
# Este script substitui, dentro deste mesmo bundle, o binário Electron
# original (que foi renomeado para "__REAL_BINARY_NAME__" no momento da
# criação do perfil). Ele NÃO depende de /Applications/Claude.app em tempo
# de execução — o Claude.app original só foi usado como origem da cópia na
# criação (ou em uma sincronização posterior via `claude-profiler sync`).
#
# O binário real é localizado a partir do próprio caminho deste launcher
# (e não de um caminho absoluto fixo), para que o perfil continue
# funcionando mesmo se o usuário mover ou renomear o .app manualmente no
# Finder.
#
set -euo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"

REAL_BINARY="$SCRIPT_DIR/__REAL_BINARY_NAME__"
export CLAUDE_CONFIG_DIR="__CONFIG_DIR__"
USER_DATA_DIR="__USER_DATA_DIR__"
PROFILE_NAME="__PROFILE_NAME__"

mkdir -p "$USER_DATA_DIR" "$CLAUDE_CONFIG_DIR"

if [ ! -x "$REAL_BINARY" ]; then
  osascript -e "display alert \"Claude Profiler\" message \"O binário deste perfil ($PROFILE_NAME) não foi encontrado em $REAL_BINARY. Rode: claude-profiler repair\"" >/dev/null 2>&1 || true
  echo "claude-profiler: binário local ausente: $REAL_BINARY" >&2
  exit 1
fi

exec "$REAL_BINARY" --user-data-dir="$USER_DATA_DIR" "$@"

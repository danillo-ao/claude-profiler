#!/bin/bash
#
# Launcher WRAPPER gerado automaticamente pelo claude-profiler.
# NÃO EDITE ESTE ARQUIVO MANUALMENTE — suas alterações serão perdidas na
# próxima sincronização. Para corrigir um launcher quebrado, use:
#   claude-profiler repair
#
# Ao contrário do launcher padrão (que roda uma cópia LOCAL do binário
# Electron dentro do próprio bundle), este launcher-casca abre uma NOVA
# instância do Claude ORIGINAL através do LaunchServices (`open -n -a`),
# passando o --user-data-dir do perfil.
#
# Por que `open -n -a` e não `exec` no binário: executar o binário Electron
# diretamente não produz uma instância separada corretamente (o app não recebe
# o contexto de bundle adequado). O `open -n` pede explicitamente ao macOS uma
# NOVA instância, e `--args` repassa os argumentos ao app.
#
# Consequência: como o app é lançado pelo LaunchServices, variáveis de
# ambiente definidas aqui NÃO chegam até ele. O isolamento do perfil vem do
# --user-data-dir. (O CLAUDE_CONFIG_DIR, usado pela CLI, é definido pelo alias
# de shell do perfil — veja `claude-profiler aliases`.)
#
# Este perfil-casca depende do Claude Desktop continuar instalado: se o app
# original for removido, o perfil deixa de abrir.
#
set -euo pipefail

ORIGINAL_APP="__ORIGINAL_APP__"
CONFIG_DIR="__CONFIG_DIR__"
USER_DATA_DIR="__USER_DATA_DIR__"
PROFILE_NAME="__PROFILE_NAME__"

mkdir -p "$USER_DATA_DIR" "$CONFIG_DIR"

if [ ! -d "$ORIGINAL_APP" ]; then
  osascript -e "display alert \"Claude Profiler\" message \"O Claude original não foi encontrado em $ORIGINAL_APP (perfil $PROFILE_NAME). Reinstale o Claude Desktop ou rode: claude-profiler repair\"" >/dev/null 2>&1 || true
  echo "claude-profiler: Claude.app original ausente: $ORIGINAL_APP" >&2
  exit 1
fi

exec open -n -a "$ORIGINAL_APP" --args --user-data-dir="$USER_DATA_DIR" "$@"

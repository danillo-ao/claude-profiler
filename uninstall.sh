#!/bin/bash
#
# uninstall.sh — remove a instalação do claude-profiler.
#
# Por padrão, remove apenas a ferramenta (~/.claude-profiler e o link
# simbólico do executável). Os aplicativos de perfil (/Applications/Claude
# *.app), suas configurações (~/Library/Application Support/Claude-*) e os
# aliases NÃO são removidos, a menos que --purge seja informado.
#
set -euo pipefail

CP_HOME="${CP_HOME:-$HOME/.claude-profiler}"
PURGE=0

for arg in "$@"; do
  case "$arg" in
    --purge) PURGE=1 ;;
  esac
done

echo "==> Desinstalando claude-profiler"

# Remove os links simbólicos conhecidos.
for bin in /opt/homebrew/bin/claude-profiler /usr/local/bin/claude-profiler "$HOME/.local/bin/claude-profiler"; do
  if [ -L "$bin" ]; then
    rm -f "$bin"
    echo "==> Removido link: $bin"
  fi
done

if [ "$PURGE" = "1" ]; then
  echo "==> --purge informado: removendo perfis, apps e configurações"

  if [ -x "$CP_HOME/claude-profiler" ] && [ -f "$CP_HOME/profiles.json" ]; then
    # Usa o próprio claude-profiler para remover perfis de forma consistente
    # (apaga bundle, config e alias de cada um).
    ids="$("$CP_HOME/claude-profiler" list 2>/dev/null | tail -n +2 | awk '{print $1}')"
    for id in $ids; do
      "$CP_HOME/claude-profiler" remove "$id" --yes >/dev/null 2>&1 || true
    done
  fi

  rm -f "$HOME/.zshrc_claude_aliases"
  echo "==> Arquivo de aliases removido"
fi

if [ -d "$CP_HOME" ]; then
  rm -rf "$CP_HOME"
  echo "==> Removido: $CP_HOME"
fi

echo ""
echo "Desinstalação concluída."
if [ "$PURGE" != "1" ]; then
  echo "Os aplicativos de perfil, configurações e aliases foram preservados."
  echo "Para removê-los também, rode: ./uninstall.sh --purge"
fi

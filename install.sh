#!/bin/bash
#
# install.sh — instala o claude-profiler para o usuário atual.
#
# Copia o executável, lib/, templates/ e assets/ para ~/.claude-profiler
# (ou $CP_HOME, se definido), cria profiles.json inicial e garante que o
# comando `claude-profiler` esteja disponível no PATH.
#
set -euo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
CP_HOME="${CP_HOME:-$HOME/.claude-profiler}"

echo "==> Instalando claude-profiler em: $CP_HOME"

mkdir -p "$CP_HOME"
rm -rf "$CP_HOME/lib" "$CP_HOME/templates" "$CP_HOME/assets"
cp -R "$SCRIPT_DIR/lib" "$CP_HOME/lib"
cp -R "$SCRIPT_DIR/templates" "$CP_HOME/templates"
cp -R "$SCRIPT_DIR/assets" "$CP_HOME/assets"
cp "$SCRIPT_DIR/claude-profiler" "$CP_HOME/claude-profiler"

chmod +x "$CP_HOME/claude-profiler"
find "$CP_HOME/lib" -type f -name '*.sh' -exec chmod +x {} \;
find "$CP_HOME/templates" -type f -name '*.sh' -exec chmod +x {} \;

if [ ! -f "$CP_HOME/profiles.json" ]; then
  cp "$SCRIPT_DIR/profiles.example.json" "$CP_HOME/profiles.json"
  echo "==> profiles.json inicial criado (a partir de profiles.example.json)"
else
  echo "==> profiles.json existente preservado"
fi

# --- Publica o executável no PATH -------------------------------------------
BIN_DIR=""
for candidate in /opt/homebrew/bin /usr/local/bin; do
  if [ -d "$candidate" ]; then
    case ":$PATH:" in
      *":$candidate:"*) BIN_DIR="$candidate"; break ;;
    esac
  fi
done

if [ -n "$BIN_DIR" ] && [ -w "$BIN_DIR" ]; then
  ln -sf "$CP_HOME/claude-profiler" "$BIN_DIR/claude-profiler"
  echo "==> Link simbólico criado: $BIN_DIR/claude-profiler"
else
  mkdir -p "$HOME/.local/bin"
  ln -sf "$CP_HOME/claude-profiler" "$HOME/.local/bin/claude-profiler"
  echo "==> Link simbólico criado: $HOME/.local/bin/claude-profiler"

  ZSHRC="$HOME/.zshrc"
  [ -f "$ZSHRC" ] || touch "$ZSHRC"
  if ! grep -qF '.local/bin' "$ZSHRC" 2>/dev/null; then
    {
      printf '\n# claude-profiler\n'
      printf 'export PATH="$HOME/.local/bin:$PATH"\n'
    } >> "$ZSHRC"
    echo "==> Adicionado \$HOME/.local/bin ao PATH em ~/.zshrc (abra um novo terminal)"
  fi
fi

echo ""
echo "Instalação concluída."
echo "Rode 'claude-profiler doctor' (em um novo terminal, se o PATH acabou de ser alterado)"
echo "e 'claude-profiler add <nome>' para criar seu primeiro perfil."

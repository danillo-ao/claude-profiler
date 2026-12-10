#!/bin/bash
#
# lib/alias.sh — gerenciamento de aliases de shell para os perfis.
#
# Todos os aliases ficam em ~/.zshrc_claude_aliases, e este arquivo é
# importado automaticamente a partir de ~/.zshrc (se ainda não estiver).
#
[ -n "${CP_ALIAS_SH_LOADED:-}" ] && return 0
CP_ALIAS_SH_LOADED=1

CP_ALIAS_SOURCE_MARKER="# >>> claude-profiler aliases >>>"
CP_ALIAS_SOURCE_MARKER_END="# <<< claude-profiler aliases <<<"

# Garante que o arquivo de aliases exista, com cabeçalho explicativo.
alias_ensure_file() {
  if [ ! -f "$CP_ALIASES_FILE" ]; then
    {
      printf '# Aliases gerados automaticamente pelo claude-profiler.\n'
      printf '# Não edite manualmente — use "claude-profiler" para gerenciar perfis.\n'
    } > "$CP_ALIASES_FILE"
  fi
}

# Garante que ~/.zshrc importe o arquivo de aliases.
alias_ensure_sourced() {
  [ -f "$CP_ZSHRC" ] || touch "$CP_ZSHRC"

  if grep -qF "$CP_ALIAS_SOURCE_MARKER" "$CP_ZSHRC" 2>/dev/null; then
    return 0
  fi

  {
    printf '\n%s\n' "$CP_ALIAS_SOURCE_MARKER"
    printf '[ -f "%s" ] && source "%s"\n' "$CP_ALIASES_FILE" "$CP_ALIASES_FILE"
    printf '%s\n' "$CP_ALIAS_SOURCE_MARKER_END"
  } >> "$CP_ZSHRC"

  cp_log_info "Adicionada importação de $CP_ALIASES_FILE em $CP_ZSHRC"
}

# alias_add <id> <config_path>
alias_add() {
  local id="$1" config_path="$2"
  local alias_name="${CP_ALIAS_PREFIX}${id}"

  alias_ensure_file
  alias_remove "$id"

  printf "alias %s='CLAUDE_CONFIG_DIR=\"%s\" claude'\n" "$alias_name" "$config_path" >> "$CP_ALIASES_FILE"

  alias_ensure_sourced
}

# alias_remove <id>
alias_remove() {
  local id="$1"
  local alias_name="${CP_ALIAS_PREFIX}${id}"
  local tmp

  [ -f "$CP_ALIASES_FILE" ] || return 0

  tmp="${CP_ALIASES_FILE}.tmp.$$"
  grep -v "^alias ${alias_name}=" "$CP_ALIASES_FILE" > "$tmp" 2>/dev/null || true
  mv "$tmp" "$CP_ALIASES_FILE"
}

# alias_rename <old_id> <new_id> <config_path>
alias_rename() {
  local old_id="$1" new_id="$2" config_path="$3"
  alias_remove "$old_id"
  alias_add "$new_id" "$config_path"
}

# Lista o conteúdo atual do arquivo de aliases.
alias_list() {
  alias_ensure_file
  if [ ! -s "$CP_ALIASES_FILE" ]; then
    printf 'Nenhum alias configurado ainda.\n'
    return 0
  fi
  grep '^alias ' "$CP_ALIASES_FILE" || printf 'Nenhum alias configurado ainda.\n'
}

# Verifica se existe um alias para o id informado.
alias_exists() {
  local id="$1"
  local alias_name="${CP_ALIAS_PREFIX}${id}"
  [ -f "$CP_ALIASES_FILE" ] && grep -q "^alias ${alias_name}=" "$CP_ALIASES_FILE" 2>/dev/null
}

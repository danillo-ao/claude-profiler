#!/bin/bash
#
# lib/status.sh — tabela de status de todos os perfis.
#
[ -n "${CP_STATUS_SH_LOADED:-}" ] && return 0
CP_STATUS_SH_LOADED=1

status_run() {
  local count
  count="$(meta_count)"

  printf '%s%-14s %-8s %-24s %-10s %-10s %-8s %s%s\n' \
    "$CP_COLOR_BOLD" "NOME" "TIPO" "VERSÃO" "EXECUTANDO" "ESPAÇO" "BUNDLE" "CONFIGURAÇÃO" "$CP_COLOR_RESET"

  if [ "$count" -eq 0 ]; then
    printf 'Nenhum perfil cadastrado.\n'
    return 0
  fi

  meta_load
  local i
  for i in "${!CP_META_ID[@]}"; do
    local id="${CP_META_ID[$i]}"
    local name="${CP_META_NAME[$i]}"
    local app="${CP_META_APP[$i]}"
    local config="${CP_META_CONFIG[$i]}"
    local version="${CP_META_VERSION[$i]}"
    local type="${CP_META_TYPE[$i]:-full}"

    local running="Não"
    cp_is_profile_running "$app" "$type" "$config/user-data" && running="Sim"

    local size
    size="$(cp_human_size "$(bundle_disk_path "$app")")"

    local bundle_status="ausente"
    [ -e "$app" ] && bundle_status="ok"

    local config_status="ausente"
    [ -d "$config" ] && config_status="ok"

    printf '%-14s %-8s %-24s %-10s %-10s %-8s %s (%s)\n' \
      "$name" "$type" "$version" "$running" "$size" "$bundle_status" "$config" "$config_status"
  done
}

# Também exibe a versão do Claude.app original e espaço total ocupado por
# todos os perfis, como resumo no final.
status_summary() {
  printf '\n'
  if [ -d "$CP_ORIGINAL_APP" ]; then
    printf 'Claude original: v%s (%s)\n' "$(bundle_version "$CP_ORIGINAL_APP")" "$(cp_human_size "$CP_ORIGINAL_APP")"
  else
    cp_log_warn "Claude original não encontrado em $CP_ORIGINAL_APP"
  fi
}

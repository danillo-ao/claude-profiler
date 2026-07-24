#!/bin/bash
#
# lib/sync.sh — recria todos os bundles de perfil a partir do Claude.app
# atual, preservando configuração, ícones e aliases. Útil depois que o
# Claude Desktop é atualizado (a atualização substitui /Applications/Claude.app
# e derruba a assinatura/launcher customizados dos perfis).
#
[ -n "${CP_SYNC_SH_LOADED:-}" ] && return 0
CP_SYNC_SH_LOADED=1

sync_run() {
  bundle_require_original
  local count
  count="$(meta_count)"

  if [ "$count" -eq 0 ]; then
    cp_log_info "Nenhum perfil cadastrado para sincronizar."
    return 0
  fi

  cp_log_info "Sincronizando $count perfil(is) com $CP_ORIGINAL_APP ..."

  local ok=0 fail=0
  local id
  meta_load
  local ids=("${CP_META_ID[@]}")
  for id in "${ids[@]}"; do
    [ -n "$id" ] || continue
    if sync_one "$id"; then
      ok=$((ok + 1))
    else
      fail=$((fail + 1))
      cp_log_error "Falha ao sincronizar perfil '$id'"
    fi
  done

  cp_log_success "Sincronização concluída: $ok ok, $fail com falha."
  [ "$fail" -eq 0 ]
}

# Recria um único perfil preservando config/ícone/alias.
sync_one() {
  local id="$1"
  local name app config icon version type

  name="$(meta_get "$id" name)"
  app="$(meta_get "$id" app)"
  config="$(meta_get "$id" config)"
  icon="$(meta_get "$id" icon)"
  type="$(meta_get "$id" type)"

  cp_ensure_dir "$config"

  # Perfis-casca são recriados como casca (não viram cópia completa).
  if [ "$type" = "wrapper" ]; then
    bundle_create_wrapper "$app" "$config" "1" "$name" || return 1
  else
    bundle_create "$app" "$config" "1" "$name" || return 1
  fi

  if [ -n "$icon" ] && [ -f "$icon" ]; then
    # Reassina/registra de novo depois de trocar o ícone (ver comentário
    # equivalente em lib/profile.sh) — bundle_create já assinou o bundle
    # antes de sabermos se havia um ícone customizado a reaplicar.
    icon_install "$app" "$icon"
    bundle_codesign "$app" || true
    bundle_register "$app"
  fi

  version="$(bundle_version "$app")"
  meta_update_field "$id" "version" "$version"
  meta_update_field "$id" "last_sync" "$(cp_now_iso)"

  alias_add "$id" "$config"

  cp_log_success "Perfil '$id' sincronizado (v$version)"
}

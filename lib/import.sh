#!/bin/bash
#
# lib/import.sh — restaura completamente um perfil a partir de um arquivo
# gerado por `claude-profiler export`.
#
[ -n "${CP_IMPORT_SH_LOADED:-}" ] && return 0
CP_IMPORT_SH_LOADED=1

# Lê um único campo de um metadata.json simples (mesmo formato usado pelo
# export). Não depende de jq.
import_read_metadata_field() {
  local file="$1" field="$2"
  sed -n "s/^ *\"${field}\": \"\\(.*\\)\",\\{0,1\\}\$/\\1/p" "$file" | head -n1
}

# import_run <arquivo.zip> [--force]
import_run() {
  local zip_path="${1:-}"
  local force=0
  [ "${2:-}" = "--force" ] && force=1
  [ -n "$zip_path" ] || cp_die "Uso: claude-profiler import <arquivo.zip> [--force]"

  cp_require_cmd unzip
  [ -f "$zip_path" ] || cp_die "Arquivo não encontrado: $zip_path"

  local staging
  staging="$(mktemp -d)"
  unzip -q "$zip_path" -d "$staging"

  local profile_dir
  profile_dir="$(find "$staging" -maxdepth 1 -mindepth 1 -type d | head -n1)"
  [ -n "$profile_dir" ] || cp_die "Arquivo de exportação inválido (diretório de perfil não encontrado)"

  local metadata="$profile_dir/metadata.json"
  [ -f "$metadata" ] || cp_die "Arquivo de exportação inválido (metadata.json ausente)"

  local id name type
  id="$(import_read_metadata_field "$metadata" id)"
  name="$(import_read_metadata_field "$metadata" name)"
  [ -n "$id" ] && [ -n "$name" ] || cp_die "metadata.json inválido"

  # `type` só existe em exports gerados a partir da v1.2.0; exports antigos
  # (sem o campo) são perfis full.
  type="$(import_read_metadata_field "$metadata" type)"
  [ -n "$type" ] || type="full"

  if meta_exists "$id" && [ "$force" != "1" ]; then
    cp_confirm "Perfil '$id' já existe. Sobrescrever?" || { cp_log_info "Importação cancelada."; rm -rf "$staging"; return 0; }
  fi

  # Usa cp_calc_names_from_id (não cp_calc_names) porque "$name" lido do
  # metadata.json já é o nome de exibição completo (ex: "Claude Trabalho"),
  # e não um nome bruto digitado pelo usuário — recalcular com cp_calc_names
  # prefixaria "Claude " novamente, resultando em "Claude Claude Trabalho".
  cp_calc_names_from_id "$id" "$name"

  cp_ensure_dir "$CP_CALC_CONFIG_PATH"
  if [ -d "$profile_dir/config" ]; then
    rm -rf "$CP_CALC_CONFIG_PATH"
    cp -R "$profile_dir/config" "$CP_CALC_CONFIG_PATH"
  fi

  local icon_source=""
  icon_source="$(find "$profile_dir" -maxdepth 1 -name 'icon-source.*' | head -n1)"

  if meta_exists "$CP_CALC_ID"; then
    bundle_remove "$(meta_get "$CP_CALC_ID" app)"
  fi

  if [ "$type" = "wrapper" ]; then
    bundle_create_wrapper "$CP_CALC_APP_PATH" "$CP_CALC_CONFIG_PATH" "1" "$CP_CALC_DISPLAY_NAME"
    # Perfis casca usam sempre o ícone do Claude original (ver lib/bundle.sh).
    icon_source=""
  else
    bundle_create "$CP_CALC_APP_PATH" "$CP_CALC_CONFIG_PATH" "1" "$CP_CALC_DISPLAY_NAME"
  fi

  local icon_stored=""
  if [ -n "$icon_source" ]; then
    icon_install "$CP_CALC_APP_PATH" "$icon_source"
    bundle_codesign "$CP_CALC_APP_PATH" || true
    bundle_register "$CP_CALC_APP_PATH"
    icon_stored="$icon_source"
  fi

  local version
  version="$(bundle_version "$CP_CALC_APP_PATH")"

  if meta_exists "$CP_CALC_ID"; then
    meta_update_field "$CP_CALC_ID" "app" "$CP_CALC_APP_PATH"
    meta_update_field "$CP_CALC_ID" "config" "$CP_CALC_CONFIG_PATH"
    meta_update_field "$CP_CALC_ID" "version" "$version"
    [ -n "$icon_stored" ] && meta_update_field "$CP_CALC_ID" "icon" "$icon_stored"
    meta_update_field "$CP_CALC_ID" "type" "$type"
    meta_update_field "$CP_CALC_ID" "last_sync" "$(cp_now_iso)"
  else
    meta_add "$CP_CALC_ID" "$CP_CALC_DISPLAY_NAME" "$CP_CALC_APP_PATH" "$CP_CALC_CONFIG_PATH" "$icon_stored" "$version" "$type"
  fi

  alias_add "$CP_CALC_ID" "$CP_CALC_CONFIG_PATH"

  rm -rf "$staging"

  cp_log_success "Perfil '$CP_CALC_DISPLAY_NAME' importado com sucesso."
}

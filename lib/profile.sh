#!/bin/bash
#
# lib/profile.sh — orquestração de alto nível: add/remove/rename/open.
#
[ -n "${CP_PROFILE_SH_LOADED:-}" ] && return 0
CP_PROFILE_SH_LOADED=1

# profile_add <nome_bruto> [--icon <arquivo>] [--force]
profile_add() {
  local raw_name="" icon_source="" force=0

  while [ $# -gt 0 ]; do
    case "$1" in
      --icon)
        icon_source="${2:-}"
        [ -n "$icon_source" ] || cp_die "--icon requer um caminho de arquivo"
        [ -f "$icon_source" ] || cp_die "Arquivo de ícone não encontrado: $icon_source"
        icon_source="$(cp_resolve_path "$icon_source")"
        shift 2
        ;;
      --force)
        force=1
        shift
        ;;
      -*)
        cp_die "Opção desconhecida: $1"
        ;;
      *)
        if [ -z "$raw_name" ]; then
          raw_name="$1"
        else
          raw_name="$raw_name $1"
        fi
        shift
        ;;
    esac
  done

  [ -n "$raw_name" ] || cp_die "Uso: claude-profiler add <nome> [--icon arquivo.png]"

  bundle_require_original
  cp_calc_names "$raw_name"

  if meta_exists "$CP_CALC_ID" && [ "$force" != "1" ]; then
    cp_die "Perfil '$CP_CALC_ID' já existe. Use 'claude-profiler rename' ou remova-o primeiro."
  fi

  cp_ensure_dir "$CP_CALC_CONFIG_PATH"

  bundle_create "$CP_CALC_APP_PATH" "$CP_CALC_CONFIG_PATH" "$force" "$CP_CALC_DISPLAY_NAME"

  local icon_stored=""
  if [ -n "$icon_source" ]; then
    # icon_install precisa rodar DEPOIS do codesign feito dentro de
    # bundle_create (senão o ícone substituído ficaria fora do que a
    # assinatura ad-hoc selou) — por isso reassinamos e registramos de
    # novo aqui, depois que o ícone já foi trocado.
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
    meta_update_field "$CP_CALC_ID" "last_sync" "$(cp_now_iso)"
  else
    meta_add "$CP_CALC_ID" "$CP_CALC_DISPLAY_NAME" "$CP_CALC_APP_PATH" "$CP_CALC_CONFIG_PATH" "$icon_stored" "$version"
  fi

  alias_add "$CP_CALC_ID" "$CP_CALC_CONFIG_PATH"

  cp_log_success "Perfil '$CP_CALC_DISPLAY_NAME' criado."
  printf '  App:    %s\n' "$CP_CALC_APP_PATH"
  printf '  Config: %s\n' "$CP_CALC_CONFIG_PATH"
  printf '  Alias:  %s\n' "$CP_CALC_ALIAS_NAME"
  if [ -n "$icon_stored" ]; then
    printf '  Dica: se o novo ícone não aparecer de imediato no Finder/Dock,\n'
    printf '        rode: killall Finder; killall Dock\n'
  fi
}

# Resolve um argumento de nome/id do usuário para o id efetivamente
# cadastrado em profiles.json (aceita tanto "Trabalho" quanto "trabalho").
profile_resolve_id() {
  local input="$1"
  local slug
  slug="$(cp_slugify "$(cp_title_case "$input")")"
  if meta_exists "$slug"; then
    printf '%s' "$slug"
    return 0
  fi
  # tenta casar diretamente (já pode ser um id)
  slug="$(cp_slugify "$input")"
  if meta_exists "$slug"; then
    printf '%s' "$slug"
    return 0
  fi
  return 1
}

# profile_remove <nome> [--keep-config] [--yes]
profile_remove() {
  local raw_name="" keep_config=0 assume_yes=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --keep-config) keep_config=1; shift ;;
      --yes|-y) assume_yes=1; shift ;;
      *) raw_name="$1"; shift ;;
    esac
  done
  [ -n "$raw_name" ] || cp_die "Uso: claude-profiler remove <nome>"

  local id app_path config_path
  id="$(profile_resolve_id "$raw_name")" || cp_die "Perfil '$raw_name' não encontrado"
  app_path="$(meta_get "$id" app)"
  config_path="$(meta_get "$id" config)"

  if [ "$assume_yes" != "1" ]; then
    cp_confirm "Remover perfil '$id' ($app_path)?" || { cp_log_info "Cancelado."; return 0; }
  fi

  bundle_remove "$app_path"
  alias_remove "$id"
  meta_remove "$id"

  if [ "$keep_config" != "1" ]; then
    if [ "$assume_yes" = "1" ] || cp_confirm "Também apagar a configuração em '$config_path'?"; then
      rm -rf "$config_path"
    fi
  fi

  cp_log_success "Perfil '$id' removido."
}

# profile_rename <antigo> <novo>
profile_rename() {
  local raw_old="${1:-}" raw_new="${2:-}"
  [ -n "$raw_old" ] && [ -n "$raw_new" ] || cp_die "Uso: claude-profiler rename <antigo> <novo>"

  local old_id
  old_id="$(profile_resolve_id "$raw_old")" || cp_die "Perfil '$raw_old' não encontrado"

  local old_app old_config old_icon old_version
  old_app="$(meta_get "$old_id" app)"
  old_config="$(meta_get "$old_id" config)"
  old_icon="$(meta_get "$old_id" icon)"
  old_version="$(meta_get "$old_id" version)"

  cp_calc_names "$raw_new"
  if meta_exists "$CP_CALC_ID"; then
    cp_die "Já existe um perfil com o nome '$CP_CALC_DISPLAY_NAME'"
  fi

  # Recria o bundle com a nova identidade, preservando a configuração.
  bundle_remove "$old_app"
  if [ "$old_config" != "$CP_CALC_CONFIG_PATH" ]; then
    cp_ensure_dir "$(dirname "$CP_CALC_CONFIG_PATH")"
    mv "$old_config" "$CP_CALC_CONFIG_PATH"
  fi

  bundle_create "$CP_CALC_APP_PATH" "$CP_CALC_CONFIG_PATH" "1" "$CP_CALC_DISPLAY_NAME"
  if [ -n "$old_icon" ] && [ -f "$old_icon" ]; then
    icon_install "$CP_CALC_APP_PATH" "$old_icon"
    bundle_codesign "$CP_CALC_APP_PATH" || true
    bundle_register "$CP_CALC_APP_PATH"
  fi

  meta_rename "$old_id" "$CP_CALC_ID" "$CP_CALC_DISPLAY_NAME" "$CP_CALC_APP_PATH" "$CP_CALC_CONFIG_PATH"
  meta_update_field "$CP_CALC_ID" "icon" "$old_icon"
  meta_update_field "$CP_CALC_ID" "version" "$old_version"

  alias_rename "$old_id" "$CP_CALC_ID" "$CP_CALC_CONFIG_PATH"

  cp_log_success "Perfil renomeado: '$old_id' -> '$CP_CALC_ID' ($CP_CALC_DISPLAY_NAME)"
}

# profile_open <nome> [-- args extras]
profile_open() {
  local raw_name="${1:-}"
  [ -n "$raw_name" ] || cp_die "Uso: claude-profiler open <nome> [-- args...]"
  shift || true
  local id app_path
  id="$(profile_resolve_id "$raw_name")" || cp_die "Perfil '$raw_name' não encontrado"
  app_path="$(meta_get "$id" app)"
  [ -d "$app_path" ] || cp_die "Bundle não encontrado em $app_path (rode 'claude-profiler repair')"

  cp_log_info "Abrindo $app_path ..."
  if [ $# -gt 0 ]; then
    open -a "$app_path" --args "$@"
  else
    open -a "$app_path"
  fi
}

# Lista todos os perfis cadastrados em formato simples.
profile_list() {
  local count
  count="$(meta_count)"
  if [ "$count" -eq 0 ]; then
    printf 'Nenhum perfil cadastrado. Use: claude-profiler add <nome>\n'
    return 0
  fi

  meta_load
  local i
  printf '%-16s %-26s %-8s %s\n' "ID" "NOME" "VERSÃO" "APP"
  for i in "${!CP_META_ID[@]}"; do
    printf '%-16s %-26s %-8s %s\n' \
      "${CP_META_ID[$i]}" "${CP_META_NAME[$i]}" "${CP_META_VERSION[$i]}" "${CP_META_APP[$i]}"
  done
}

#!/bin/bash
#
# lib/profile.sh — orquestração de alto nível: add/remove/rename/open.
#
[ -n "${CP_PROFILE_SH_LOADED:-}" ] && return 0
CP_PROFILE_SH_LOADED=1

# profile_add <nome_bruto> [--icon <arquivo>] [--force] [--wrapper]
#
# --wrapper cria um perfil-CASCA: em vez de duplicar todo o bundle do Claude,
# gera um .app mínimo que executa o binário ORIGINAL com o --user-data-dir e o
# CLAUDE_CONFIG_DIR do perfil (ver lib/bundle.sh, bundle_create_wrapper).
profile_add() {
  local raw_name="" icon_source="" force=0 wrapper=0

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
      --wrapper)
        wrapper=1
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

  [ -n "$raw_name" ] || cp_die "Uso: claude-profiler add <nome> [--icon arquivo.png] [--force] [--wrapper]"

  local profile_type="full"
  [ "$wrapper" = "1" ] && profile_type="wrapper"

  # Perfis-casca usam sempre o ícone do Claude original: não faz sentido
  # instalar um ícone customizado num bundle que é só um atalho para o app
  # original. A flag é aceita e ignorada (com aviso), em vez de virar erro.
  if [ "$profile_type" = "wrapper" ] && [ -n "$icon_source" ]; then
    cp_log_warn "--icon é ignorado em perfis --wrapper: a casca usa sempre o ícone do Claude original."
    icon_source=""
  fi

  bundle_require_original
  cp_calc_names "$raw_name"

  if meta_exists "$CP_CALC_ID" && [ "$force" != "1" ]; then
    cp_die "Perfil '$CP_CALC_ID' já existe. Use 'claude-profiler rename' ou remova-o primeiro."
  fi

  cp_ensure_dir "$CP_CALC_CONFIG_PATH"

  if [ "$profile_type" = "wrapper" ]; then
    bundle_create_wrapper "$CP_CALC_APP_PATH" "$CP_CALC_CONFIG_PATH" "$force" "$CP_CALC_DISPLAY_NAME"
  else
    bundle_create "$CP_CALC_APP_PATH" "$CP_CALC_CONFIG_PATH" "$force" "$CP_CALC_DISPLAY_NAME"
  fi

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
    meta_update_field "$CP_CALC_ID" "type" "$profile_type"
    meta_update_field "$CP_CALC_ID" "last_sync" "$(cp_now_iso)"
  else
    meta_add "$CP_CALC_ID" "$CP_CALC_DISPLAY_NAME" "$CP_CALC_APP_PATH" "$CP_CALC_CONFIG_PATH" "$icon_stored" "$version" "$profile_type"
  fi

  alias_add "$CP_CALC_ID" "$CP_CALC_CONFIG_PATH"

  cp_log_success "Perfil '$CP_CALC_DISPLAY_NAME' criado."
  printf '  Tipo:   %s\n' "$profile_type"
  printf '  App:    %s\n' "$CP_CALC_APP_PATH"
  printf '  Config: %s\n' "$CP_CALC_CONFIG_PATH"
  printf '  Alias:  %s\n' "$CP_CALC_ALIAS_NAME"
  if [ "$profile_type" = "wrapper" ]; then
    printf '  Nota:   casca leve — executa o binário original em %s.\n' "$CP_ORIGINAL_APP"
    printf '          Se o Claude Desktop for removido, este perfil deixa de abrir.\n'
  fi
  if [ -n "$icon_stored" ] && [ "$CP_PLATFORM" = "macos" ]; then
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

  local old_app old_config old_icon old_version old_type
  old_app="$(meta_get "$old_id" app)"
  old_config="$(meta_get "$old_id" config)"
  old_icon="$(meta_get "$old_id" icon)"
  old_version="$(meta_get "$old_id" version)"
  old_type="$(meta_get "$old_id" type)"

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

  if [ "$old_type" = "wrapper" ]; then
    bundle_create_wrapper "$CP_CALC_APP_PATH" "$CP_CALC_CONFIG_PATH" "1" "$CP_CALC_DISPLAY_NAME"
  else
    bundle_create "$CP_CALC_APP_PATH" "$CP_CALC_CONFIG_PATH" "1" "$CP_CALC_DISPLAY_NAME"
  fi
  if [ -n "$old_icon" ] && [ -f "$old_icon" ]; then
    icon_install "$CP_CALC_APP_PATH" "$old_icon"
    bundle_codesign "$CP_CALC_APP_PATH" || true
    bundle_register "$CP_CALC_APP_PATH"
  fi

  meta_rename "$old_id" "$CP_CALC_ID" "$CP_CALC_DISPLAY_NAME" "$CP_CALC_APP_PATH" "$CP_CALC_CONFIG_PATH"
  meta_update_field "$CP_CALC_ID" "icon" "$old_icon"
  meta_update_field "$CP_CALC_ID" "version" "$old_version"
  meta_update_field "$CP_CALC_ID" "type" "$old_type"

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

# profile_icon <nome> <arquivo> — troca o ícone de um perfil full existente.
# Como no `add`, profiles.json guarda o caminho de origem, que `sync`,
# `repair` e `rename` reaplicam depois.
profile_icon() {
  local raw_name="${1:-}" icon_source="${2:-}"
  [ -n "$raw_name" ] && [ -n "$icon_source" ] || cp_die "Uso: claude-profiler icon <nome> <arquivo>"
  [ -f "$icon_source" ] || cp_die "Arquivo de ícone não encontrado: $icon_source"
  icon_source="$(cp_resolve_path "$icon_source")"

  local id app_path
  id="$(profile_resolve_id "$raw_name")" || cp_die "Perfil '$raw_name' não encontrado"
  [ "$(meta_get "$id" type)" != "wrapper" ] || cp_die "Perfis wrapper usam sempre o ícone do Claude original."
  app_path="$(meta_get "$id" app)"
  [ -e "$app_path" ] || cp_die "App não encontrado em $app_path (rode 'claude-profiler repair')"

  icon_install "$app_path" "$icon_source"
  bundle_codesign "$app_path" || true
  bundle_register "$app_path"
  meta_update_field "$id" "icon" "$icon_source"
}

# profile_stop <nome> — encerra os processos do perfil, com o mesmo critério de
# cp_is_profile_running: o binário do próprio bundle (full) ou o
# --user-data-dir do perfil (wrapper, que roda o Claude original).
profile_stop() {
  local raw_name="${1:-}"
  [ -n "$raw_name" ] || cp_die "Uso: claude-profiler stop <nome>"
  local id pattern
  id="$(profile_resolve_id "$raw_name")" || cp_die "Perfil '$raw_name' não encontrado"
  if [ "$(meta_get "$id" type)" = "wrapper" ]; then
    pattern="--user-data-dir=$(meta_get "$id" config)/user-data"
  else
    pattern="$(meta_get "$id" app)/Contents/MacOS/"
  fi
  if pkill -f -- "$pattern"; then
    cp_log_success "Perfil '$id' encerrado."
  else
    cp_log_info "Perfil '$id' não está aberto."
  fi
}

# profile_redirect <nome> — só existe no Windows (ver lib/windows.sh), onde o
# retorno do login SSO (link claude://) iria para a instância principal.
profile_redirect() {
  cp_die "'redirect' só é necessário no Windows. No macOS, faça o login direto na janela do perfil."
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
  printf '%-16s %-8s %-26s %-8s %s\n' "ID" "TIPO" "NOME" "VERSÃO" "APP"
  for i in "${!CP_META_ID[@]}"; do
    printf '%-16s %-8s %-26s %-8s %s\n' \
      "${CP_META_ID[$i]}" "${CP_META_TYPE[$i]:-full}" "${CP_META_NAME[$i]}" \
      "${CP_META_VERSION[$i]}" "${CP_META_APP[$i]}"
  done
}

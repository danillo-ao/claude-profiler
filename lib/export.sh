#!/bin/bash
#
# lib/export.sh — exporta um perfil (configuração + ícone + metadata) para
# um arquivo .claude-profiler.zip portátil.
#
[ -n "${CP_EXPORT_SH_LOADED:-}" ] && return 0
CP_EXPORT_SH_LOADED=1

# export_run <nome> [destino.zip]
export_run() {
  local raw_name="${1:-}"
  local dest="${2:-}"
  [ -n "$raw_name" ] || cp_die "Uso: claude-profiler export <nome> [destino.zip]"

  cp_require_cmd zip

  local id
  id="$(profile_resolve_id "$raw_name")" || cp_die "Perfil '$raw_name' não encontrado"

  local name config icon version created type
  name="$(meta_get "$id" name)"
  config="$(meta_get "$id" config)"
  icon="$(meta_get "$id" icon)"
  version="$(meta_get "$id" version)"
  created="$(meta_get "$id" created_at)"
  type="$(meta_get "$id" type)"

  [ -n "$dest" ] || dest="./${id}.claude-profiler.zip"

  local staging
  staging="$(mktemp -d)/${id}"
  mkdir -p "$staging"

  if [ -d "$config" ]; then
    cp -R "$config" "$staging/config"
  else
    cp_log_warn "Diretório de configuração não encontrado, exportando sem configuração"
    mkdir -p "$staging/config"
  fi

  if [ -n "$icon" ] && [ -f "$icon" ]; then
    cp "$icon" "$staging/icon-source$(printf '%s' "$icon" | sed 's/^.*\(\.[A-Za-z0-9]*\)$/\1/')"
  fi

  {
    printf '{\n'
    printf '  "id": "%s",\n'         "$(cp_json_escape "$id")"
    printf '  "type": "%s",\n'       "$(cp_json_escape "$type")"
    printf '  "name": "%s",\n'       "$(cp_json_escape "$name")"
    printf '  "version": "%s",\n'    "$(cp_json_escape "$version")"
    printf '  "created_at": "%s",\n' "$(cp_json_escape "$created")"
    printf '  "exported_at": "%s",\n' "$(cp_json_escape "$(cp_now_iso)")"
    printf '  "claude_profiler_version": "%s"\n' "$(cp_json_escape "$CP_VERSION")"
    printf '}\n'
  } > "$staging/metadata.json"

  local zip_abs
  case "$dest" in
    /*) zip_abs="$dest" ;;
    *)  zip_abs="$(pwd)/$dest" ;;
  esac
  rm -f "$zip_abs"

  if ! ( cd "$(dirname "$staging")" && zip -qr "$zip_abs" "$(basename "$staging")" ); then
    rm -rf "$(dirname "$staging")"
    cp_die "Falha ao gerar o arquivo zip em $zip_abs"
  fi

  rm -rf "$(dirname "$staging")"

  cp_log_success "Perfil exportado para $zip_abs"
}

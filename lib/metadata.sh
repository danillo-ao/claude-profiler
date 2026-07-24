#!/bin/bash
#
# lib/metadata.sh — leitura/escrita de profiles.json.
#
# Implementação sem dependência obrigatória de `jq`: o arquivo é sempre
# gerado por este próprio módulo em um formato fixo e previsível, o que
# permite reconstruí-lo a partir de arrays paralelos em bash 3.2 (sem
# arrays associativos) usando apenas `awk`/`sed`. Quando `jq` está
# disponível ele é usado apenas para validação extra (ver lib/doctor.sh).
#
# IMPORTANTE (bash 3.2 / macOS): sob `set -u`, expandir "${arr[@]}" ou
# "${!arr[@]}" em um array com ZERO elementos é tratado como referência a
# uma variável não definida ("unbound variable") em bash < 4.4 — bug
# corrigido só a partir do bash 4.4. Como o bash nativo do macOS é o 3.2,
# TODO loop sobre os arrays CP_META_* neste arquivo é precedido por uma
# checagem de "${#CP_META_ID[@]}" (essa forma de comprimento é sempre
# segura, mesmo com o array vazio, em qualquer versão do bash).
#
[ -n "${CP_METADATA_SH_LOADED:-}" ] && return 0
CP_METADATA_SH_LOADED=1

# Arrays paralelos (índice = posição do perfil no arquivo).
CP_META_ID=()
CP_META_TYPE=()
CP_META_NAME=()
CP_META_APP=()
CP_META_CONFIG=()
CP_META_ICON=()
CP_META_VERSION=()
CP_META_CREATED=()
CP_META_SYNCED=()

# Cria um profiles.json vazio caso não exista.
meta_init() {
  if [ ! -f "$CP_DB_FILE" ]; then
    cp_ensure_dir "$(dirname "$CP_DB_FILE")"
    printf '{\n  "profiles": []\n}\n' > "$CP_DB_FILE"
  fi
}

# Extrai pares "idx<TAB>chave<TAB>valor" do profiles.json atual.
# Depende do formato fixo gerado por meta_write_all (2 espaços de indentação
# para chaves de objeto, 4 espaços para os campos).
meta_parse() {
  awk '
    BEGIN { idx = -1 }
    /^  \{[[:space:]]*$/ { idx++; next }
    /^  \}/ { next }
    /^    "[A-Za-z_]+": / {
      line = $0
      sub(/^    "/, "", line)
      pos = index(line, "\": \"")
      if (pos == 0) next
      key = substr(line, 1, pos - 1)
      val = substr(line, pos + 4)
      sub(/",?[[:space:]]*$/, "", val)
      gsub(/\\"/, "\"", val)
      gsub(/\\\\/, "\\", val)
      printf "%d\t%s\t%s\n", idx, key, val
    }
  ' "$CP_DB_FILE"
}

# Carrega profiles.json para os arrays CP_META_*.
meta_load() {
  CP_META_ID=(); CP_META_TYPE=(); CP_META_NAME=(); CP_META_APP=(); CP_META_CONFIG=()
  CP_META_ICON=(); CP_META_VERSION=(); CP_META_CREATED=(); CP_META_SYNCED=()

  meta_init

  local idx key val
  while IFS=$'\t' read -r idx key val; do
    case "$key" in
      id)         CP_META_ID[$idx]="$val" ;;
      type)       CP_META_TYPE[$idx]="$val" ;;
      name)       CP_META_NAME[$idx]="$val" ;;
      app)        CP_META_APP[$idx]="$val" ;;
      config)     CP_META_CONFIG[$idx]="$val" ;;
      icon)       CP_META_ICON[$idx]="$val" ;;
      version)    CP_META_VERSION[$idx]="$val" ;;
      created_at) CP_META_CREATED[$idx]="$val" ;;
      last_sync)  CP_META_SYNCED[$idx]="$val" ;;
    esac
  done < <(meta_parse)

  # Retrocompatibilidade: perfis gravados antes do campo `type` (ou por um
  # caminho que não o definiu) são tratados como "full".
  local i
  if [ "${#CP_META_ID[@]}" -gt 0 ]; then
    for i in "${!CP_META_ID[@]}"; do
      [ -n "${CP_META_TYPE[$i]:-}" ] || CP_META_TYPE[$i]="full"
    done
  fi
}

# Regrava profiles.json inteiro a partir dos arrays CP_META_* (atômico).
meta_write_all() {
  meta_init
  local tmp
  tmp="${CP_DB_FILE}.tmp.$$"

  {
    printf '{\n'
    printf '  "profiles": [\n'
    local first=1
    local i
    # Guarda contra o bug de "unbound variable" do bash 3.2 em arrays
    # vazios sob `set -u` (ver comentário no topo do arquivo).
    if [ "${#CP_META_ID[@]}" -gt 0 ]; then
      for i in "${!CP_META_ID[@]}"; do
        if [ "$first" -eq 0 ]; then
          printf ',\n'
        fi
        first=0
        printf '  {\n'
        printf '    "id": "%s",\n'         "$(cp_json_escape "${CP_META_ID[$i]}")"
        printf '    "type": "%s",\n'       "$(cp_json_escape "${CP_META_TYPE[$i]:-full}")"
        printf '    "name": "%s",\n'       "$(cp_json_escape "${CP_META_NAME[$i]}")"
        printf '    "app": "%s",\n'        "$(cp_json_escape "${CP_META_APP[$i]}")"
        printf '    "config": "%s",\n'     "$(cp_json_escape "${CP_META_CONFIG[$i]}")"
        printf '    "icon": "%s",\n'       "$(cp_json_escape "${CP_META_ICON[$i]}")"
        printf '    "version": "%s",\n'    "$(cp_json_escape "${CP_META_VERSION[$i]}")"
        printf '    "created_at": "%s",\n' "$(cp_json_escape "${CP_META_CREATED[$i]}")"
        printf '    "last_sync": "%s"\n'   "$(cp_json_escape "${CP_META_SYNCED[$i]}")"
        printf '  }'
      done
    fi
    if [ "$first" -eq 0 ]; then
      printf '\n'
    fi
    printf '  ]\n'
    printf '}\n'
  } > "$tmp"

  mv "$tmp" "$CP_DB_FILE"
}

# Retorna o índice do array correspondente ao id informado, ou vazio.
meta_find_index() {
  local id="$1"
  local i

  # Guarda contra o bug de "unbound variable" do bash 3.2 (ver topo do
  # arquivo) — sem isso, chamar meta_find_index com profiles.json vazio
  # (ex: o primeiríssimo "claude-profiler add") derrubaria o script inteiro.
  [ "${#CP_META_ID[@]}" -gt 0 ] || return 1

  for i in "${!CP_META_ID[@]}"; do
    if [ "${CP_META_ID[$i]}" = "$id" ]; then
      printf '%s' "$i"
      return 0
    fi
  done
  return 1
}

meta_exists() {
  meta_load
  meta_find_index "$1" >/dev/null 2>&1
}

# meta_get <id> <campo>
meta_get() {
  local id="$1" field="$2" idx
  meta_load
  idx="$(meta_find_index "$id")" || return 1
  case "$field" in
    id)         printf '%s' "${CP_META_ID[$idx]}" ;;
    type)       printf '%s' "${CP_META_TYPE[$idx]:-full}" ;;
    name)       printf '%s' "${CP_META_NAME[$idx]}" ;;
    app)        printf '%s' "${CP_META_APP[$idx]}" ;;
    config)     printf '%s' "${CP_META_CONFIG[$idx]}" ;;
    icon)       printf '%s' "${CP_META_ICON[$idx]}" ;;
    version)    printf '%s' "${CP_META_VERSION[$idx]}" ;;
    created_at) printf '%s' "${CP_META_CREATED[$idx]}" ;;
    last_sync)  printf '%s' "${CP_META_SYNCED[$idx]}" ;;
    *) return 1 ;;
  esac
}

# Lista todos os ids cadastrados, um por linha.
meta_list_ids() {
  meta_load
  local i
  [ "${#CP_META_ID[@]}" -gt 0 ] || return 0
  for i in "${!CP_META_ID[@]}"; do
    printf '%s\n' "${CP_META_ID[$i]}"
  done
}

# meta_add <id> <name> <app> <config> <icon> <version> [type]
# `type` é opcional e assume "full" (perfil com bundle completo); "wrapper"
# para perfis-casca que apontam para o binário original do Claude.
meta_add() {
  local id="$1" name="$2" app="$3" config="$4" icon="$5" version="$6" type="${7:-full}"
  local now
  now="$(cp_now_iso)"

  meta_load
  if meta_find_index "$id" >/dev/null 2>&1; then
    cp_die "Perfil '$id' já existe em profiles.json"
  fi

  local n=${#CP_META_ID[@]}
  CP_META_ID[$n]="$id"
  CP_META_TYPE[$n]="$type"
  CP_META_NAME[$n]="$name"
  CP_META_APP[$n]="$app"
  CP_META_CONFIG[$n]="$config"
  CP_META_ICON[$n]="$icon"
  CP_META_VERSION[$n]="$version"
  CP_META_CREATED[$n]="$now"
  CP_META_SYNCED[$n]="$now"

  meta_write_all
}

# meta_update_field <id> <campo> <valor>
meta_update_field() {
  local id="$1" field="$2" value="$3" idx
  meta_load
  idx="$(meta_find_index "$id")" || cp_die "Perfil '$id' não encontrado"
  case "$field" in
    id)         CP_META_ID[$idx]="$value" ;;
    type)       CP_META_TYPE[$idx]="$value" ;;
    name)       CP_META_NAME[$idx]="$value" ;;
    app)        CP_META_APP[$idx]="$value" ;;
    config)     CP_META_CONFIG[$idx]="$value" ;;
    icon)       CP_META_ICON[$idx]="$value" ;;
    version)    CP_META_VERSION[$idx]="$value" ;;
    created_at) CP_META_CREATED[$idx]="$value" ;;
    last_sync)  CP_META_SYNCED[$idx]="$value" ;;
    *) cp_die "Campo de metadata desconhecido: $field" ;;
  esac
  meta_write_all
}

# Remove um perfil do banco.
meta_remove() {
  local id="$1" idx
  meta_load
  idx="$(meta_find_index "$id")" || cp_die "Perfil '$id' não encontrado"
  unset 'CP_META_ID[idx]' 'CP_META_TYPE[idx]' 'CP_META_NAME[idx]' 'CP_META_APP[idx]' \
        'CP_META_CONFIG[idx]' 'CP_META_ICON[idx]' 'CP_META_VERSION[idx]' \
        'CP_META_CREATED[idx]' 'CP_META_SYNCED[idx]'
  meta_write_all
}

# Renomeia um perfil (id, nome, app e config podem mudar).
meta_rename() {
  local old_id="$1" new_id="$2" new_name="$3" new_app="$4" new_config="$5" idx
  meta_load
  idx="$(meta_find_index "$old_id")" || cp_die "Perfil '$old_id' não encontrado"
  CP_META_ID[$idx]="$new_id"
  CP_META_NAME[$idx]="$new_name"
  CP_META_APP[$idx]="$new_app"
  CP_META_CONFIG[$idx]="$new_config"
  CP_META_SYNCED[$idx]="$(cp_now_iso)"
  meta_write_all
}

# Conta quantos perfis existem.
meta_count() {
  meta_load
  printf '%s' "${#CP_META_ID[@]}"
}

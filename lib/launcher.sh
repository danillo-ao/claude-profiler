#!/bin/bash
#
# lib/launcher.sh — geração do script launcher instalado dentro de
# Contents/MacOS/<executável> de cada bundle de perfil.
#
# O launcher encaminha a execução para uma cópia LOCAL do binário Electron
# (renomeada dentro do próprio bundle por lib/bundle.sh), resolvida em
# tempo de execução a partir do caminho do próprio launcher — nunca para
# /Applications/Claude.app. Isso torna cada perfil independente após a
# criação.
#
[ -n "${CP_LAUNCHER_SH_LOADED:-}" ] && return 0
CP_LAUNCHER_SH_LOADED=1

# launcher_write <destino> <nome_do_binario_local> <config_dir> <user_data_dir> <nome_perfil>
#
# Substitui os marcadores do templates/launcher.sh e grava o resultado em
# <destino>, deixando-o executável. <nome_do_binario_local> é apenas o
# nome do arquivo (ex: "Claude-bin"), resolvido em tempo de execução a
# partir do diretório do próprio launcher — não um caminho absoluto.
launcher_write() {
  local dest="$1"
  local real_binary_name="$2"
  local config_dir="$3"
  local user_data_dir="$4"
  local profile_name="$5"
  local template="$CP_TEMPLATES_DIR/launcher.sh"

  [ -f "$template" ] || cp_die "Template de launcher não encontrado: $template"

  sed \
    -e "s|__REAL_BINARY_NAME__|${real_binary_name}|g" \
    -e "s|__CONFIG_DIR__|${config_dir}|g" \
    -e "s|__USER_DATA_DIR__|${user_data_dir}|g" \
    -e "s|__PROFILE_NAME__|${profile_name}|g" \
    "$template" > "$dest"

  chmod 755 "$dest"
}

# launcher_write_wrapper <destino> <claude_app_original> <config_dir> <user_data_dir> <nome_perfil>
#
# Variante para perfis-casca (--wrapper): o launcher gerado abre uma NOVA
# instância do Claude ORIGINAL via `open -n -a`, em vez de rodar uma cópia
# local do binário. Usa o template templates/launcher-wrapper.sh.
launcher_write_wrapper() {
  local dest="$1"
  local original_app="$2"
  local config_dir="$3"
  local user_data_dir="$4"
  local profile_name="$5"
  local template="$CP_TEMPLATES_DIR/launcher-wrapper.sh"

  [ -f "$template" ] || cp_die "Template de launcher-wrapper não encontrado: $template"

  sed \
    -e "s|__ORIGINAL_APP__|${original_app}|g" \
    -e "s|__CONFIG_DIR__|${config_dir}|g" \
    -e "s|__USER_DATA_DIR__|${user_data_dir}|g" \
    -e "s|__PROFILE_NAME__|${profile_name}|g" \
    "$template" > "$dest"

  chmod 755 "$dest"
}

# Verifica se um launcher-casca instalado é válido: existe, é executável,
# aponta para o Claude.app original esperado e usa `open -n -a` (nova
# instância). Espelha launcher_check, mas para o modo wrapper.
launcher_check_wrapper() {
  local launcher_path="$1"
  local expected_original_app="$2"

  [ -f "$launcher_path" ] || return 1
  [ -x "$launcher_path" ] || return 1
  grep -qF "ORIGINAL_APP=\"${expected_original_app}\"" "$launcher_path" 2>/dev/null || return 1
  grep -q 'open -n -a' "$launcher_path" 2>/dev/null || return 1
  [ -d "$expected_original_app" ]
}

# Verifica se um launcher instalado é válido: existe, é executável, aponta
# (via SCRIPT_DIR relativo) para o nome de binário local esperado, e esse
# binário local de fato existe ao lado dele dentro do bundle.
launcher_check() {
  local launcher_path="$1"
  local expected_real_binary_name="$2"
  local launcher_dir

  [ -f "$launcher_path" ] || return 1
  [ -x "$launcher_path" ] || return 1
  grep -q "REAL_BINARY=\"\$SCRIPT_DIR/${expected_real_binary_name}\"" "$launcher_path" 2>/dev/null || return 1

  launcher_dir="$(dirname "$launcher_path")"
  [ -x "$launcher_dir/$expected_real_binary_name" ]
}

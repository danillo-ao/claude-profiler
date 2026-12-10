#!/bin/bash
#
# lib/doctor.sh — diagnóstico do ambiente e dos perfis cadastrados.
#
# IMPORTANTE (bash 3.2 / macOS): sob `set -u`, expandir "${arr[@]}" ou
# "${!arr[@]}" em um array com ZERO elementos é tratado como referência a
# uma variável não definida ("unbound variable") em bash < 4.4. O bash
# nativo do macOS é o 3.2, então todo loop sobre os arrays CP_META_* neste
# arquivo é precedido por uma checagem de "${#CP_META_ID[@]}" (comprimento,
# sempre seguro mesmo com o array vazio).
#
[ -n "${CP_DOCTOR_SH_LOADED:-}" ] && return 0
CP_DOCTOR_SH_LOADED=1

CP_DOCTOR_WARNINGS=0
CP_DOCTOR_FAILURES=0

doctor_ok()   { printf '  %s[ ok ]%s %s\n'   "$CP_COLOR_GREEN"  "$CP_COLOR_RESET" "$1"; }
doctor_warn() { printf '  %s[warn]%s %s\n'   "$CP_COLOR_YELLOW" "$CP_COLOR_RESET" "$1"; CP_DOCTOR_WARNINGS=$((CP_DOCTOR_WARNINGS + 1)); }
doctor_fail() { printf '  %s[fail]%s %s\n'   "$CP_COLOR_RED"    "$CP_COLOR_RESET" "$1"; CP_DOCTOR_FAILURES=$((CP_DOCTOR_FAILURES + 1)); }

doctor_run() {
  CP_DOCTOR_WARNINGS=0
  CP_DOCTOR_FAILURES=0

  printf '%sAmbiente%s\n' "$CP_COLOR_BOLD" "$CP_COLOR_RESET"
  doctor_check_environment

  printf '\n%sBanco de perfis (profiles.json)%s\n' "$CP_COLOR_BOLD" "$CP_COLOR_RESET"
  doctor_check_db

  printf '\n%sAliases%s\n' "$CP_COLOR_BOLD" "$CP_COLOR_RESET"
  doctor_check_aliases_sourced

  local count
  count="$(meta_count)"
  if [ "$count" -gt 0 ]; then
    printf '\n%sPerfis%s\n' "$CP_COLOR_BOLD" "$CP_COLOR_RESET"
    doctor_check_profiles
  fi

  printf '\nResumo: %d aviso(s), %d falha(s)\n' "$CP_DOCTOR_WARNINGS" "$CP_DOCTOR_FAILURES"

  if [ "$CP_DOCTOR_FAILURES" -gt 0 ]; then
    return 2
  elif [ "$CP_DOCTOR_WARNINGS" -gt 0 ]; then
    return 1
  fi
  return 0
}

doctor_check_environment() {
  if [ -d "$CP_ORIGINAL_APP" ]; then
    doctor_ok "Claude.app original encontrado ($CP_ORIGINAL_APP)"
  else
    doctor_fail "Claude.app não encontrado em $CP_ORIGINAL_APP"
  fi

  local cmd
  for cmd in plutil codesign iconutil osascript zip unzip; do
    if cp_has_cmd "$cmd"; then
      doctor_ok "dependência obrigatória disponível: $cmd"
    else
      doctor_fail "dependência obrigatória ausente: $cmd"
    fi
  done
  [ -x /usr/libexec/PlistBuddy ] && doctor_ok "dependência obrigatória disponível: PlistBuddy" \
    || doctor_fail "dependência obrigatória ausente: /usr/libexec/PlistBuddy"
  cp_has_cmd defaults && doctor_ok "dependência obrigatória disponível: defaults" \
    || doctor_fail "dependência obrigatória ausente: defaults"

  for cmd in jq fileicon; do
    if cp_has_cmd "$cmd"; then
      doctor_ok "dependência opcional disponível: $cmd"
    else
      doctor_warn "dependência opcional ausente: $cmd (funcionalidade reduzida, não bloqueante)"
    fi
  done
  if deps_has_imagemagick; then
    doctor_ok "dependência opcional disponível: ImageMagick (magick/convert)"
  else
    doctor_warn "dependência opcional ausente: ImageMagick, usado só para ícones .svg (instale com: claude-profiler deps)"
  fi
}

doctor_check_db() {
  if [ ! -f "$CP_DB_FILE" ]; then
    doctor_warn "profiles.json não encontrado (será criado automaticamente)"
    return
  fi

  if cp_has_cmd plutil || cp_has_cmd jq || cp_has_cmd python3; then
    if cp_json_valid "$CP_DB_FILE"; then
      doctor_ok "profiles.json é um JSON válido"
    else
      doctor_fail "profiles.json contém JSON inválido (rode: cat \"$CP_DB_FILE\" para inspecionar, ou 'claude-profiler repair' para tentar corrigir)"
      return
    fi
  fi

  # Verifica ids de perfil únicos em profiles.json (sanidade do arquivo —
  # meta_add já impede duplicatas em uso normal; isso pega edição manual).
  meta_load
  if [ "${#CP_META_ID[@]}" -eq 0 ]; then
    doctor_ok "nenhum perfil cadastrado ainda"
  else
    local ids=("${CP_META_ID[@]}")
    local dupes
    dupes="$(printf '%s\n' "${ids[@]}" | sort | uniq -d)"
    if [ -n "$dupes" ]; then
      doctor_fail "ids duplicados em profiles.json: $dupes"
    else
      doctor_ok "todos os ids de perfil são únicos"
    fi
  fi
}

doctor_check_aliases_sourced() {
  if [ -f "$CP_ALIASES_FILE" ]; then
    doctor_ok "arquivo de aliases existe ($CP_ALIASES_FILE)"
  else
    doctor_warn "arquivo de aliases ainda não foi criado"
  fi

  if [ -f "$CP_ZSHRC" ] && grep -qF "$CP_ALIAS_SOURCE_MARKER" "$CP_ZSHRC" 2>/dev/null; then
    doctor_ok "$CP_ZSHRC importa o arquivo de aliases"
  else
    doctor_warn "$CP_ZSHRC não importa $CP_ALIASES_FILE (rode 'claude-profiler repair')"
  fi
}

doctor_check_profiles() {
  meta_load
  local i

  # Guarda contra o bug de "unbound variable" do bash 3.2 em arrays vazios
  # sob `set -u` (ver topo do arquivo). doctor_run só chama esta função
  # quando meta_count > 0, mas a checagem aqui é defesa em profundidade.
  [ "${#CP_META_ID[@]}" -gt 0 ] || return 0

  for i in "${!CP_META_ID[@]}"; do
    local id="${CP_META_ID[$i]}"
    local name="${CP_META_NAME[$i]}"
    local app="${CP_META_APP[$i]}"
    local config="${CP_META_CONFIG[$i]}"
    local icon="${CP_META_ICON[$i]}"
    local type="${CP_META_TYPE[$i]:-full}"

    printf ' %s%s%s (%s)\n' "$CP_COLOR_BOLD" "$name" "$CP_COLOR_RESET" "$type"

    if [ -e "$app" ]; then
      doctor_ok "bundle presente: $app"
    else
      doctor_fail "bundle ausente: $app"
      continue
    fi

    doctor_check_bundle "$app" "$type" "$config"

    if [ -d "$config" ]; then
      doctor_ok "diretório de configuração presente: $config"
      [ -w "$config" ] && doctor_ok "permissões de escrita ok" || doctor_fail "sem permissão de escrita em $config"
    else
      doctor_fail "diretório de configuração ausente: $config"
    fi

    if [ -n "$icon" ] && [ ! -f "$icon" ]; then
      doctor_warn "arquivo de ícone original não existe mais: $icon (ícone já instalado no bundle continua válido)"
    fi

    if alias_exists "$id"; then
      doctor_ok "alias configurado: ${CP_ALIAS_PREFIX}${id}"
    else
      doctor_warn "alias ausente para '$id'"
    fi
  done
}

# doctor_check_bundle <app> <type> <config>
#
# Checagens específicas do macOS para o bundle de um perfil (launcher, bundle
# id, codesign). lib/windows.sh redefine esta função para os atalhos .lnk.
doctor_check_bundle() {
  local app="$1" type="$2"

  local exec_name launcher
  exec_name="$(bundle_executable_name "$app")"
  launcher="$app/Contents/MacOS/$exec_name"

  if [ "$type" = "wrapper" ]; then
    # Perfil-casca: o launcher abre o Claude ORIGINAL via `open -n -a`, e
    # NÃO existe cópia local do Electron dentro do bundle.
    if [ -d "$CP_ORIGINAL_APP" ]; then
      doctor_ok "Claude.app original presente: $CP_ORIGINAL_APP"
    else
      doctor_fail "Claude.app original ausente ($CP_ORIGINAL_APP) — perfis-casca não abrem sem ele"
    fi

    if launcher_check_wrapper "$launcher" "$CP_ORIGINAL_APP"; then
      doctor_ok "launcher-casca válido (abre o Claude original via 'open -n -a')"
    else
      doctor_fail "launcher-casca ausente/inválido em $launcher, ou não aponta para $CP_ORIGINAL_APP"
    fi
  else
    local real_binary_name
    real_binary_name="${exec_name}${bundle_real_binary_suffix}"
    if launcher_check "$launcher" "$real_binary_name"; then
      doctor_ok "launcher válido (encaminha para a cópia local '$real_binary_name', não para o Claude.app original)"
    else
      doctor_fail "launcher ausente/inválido em $launcher, ou binário local '$real_binary_name' ausente"
    fi
  fi

  # Em perfis full o CFBundleIdentifier NÃO é alterado por design (ver
  # lib/bundle.sh) — todos herdam o identifier do Claude.app original. Já a
  # casca tem Info.plist próprio, com identifier exclusivo do perfil.
  local bid
  bid="$(bundle_identifier "$app")"
  if [ -n "$bid" ]; then
    if [ "$type" = "wrapper" ]; then
      doctor_ok "bundle id (próprio da casca): $bid"
    else
      doctor_ok "bundle id (herdado do Claude.app original, por design): $bid"
    fi
  else
    doctor_warn "não foi possível ler CFBundleIdentifier"
  fi

  if codesign -dv "$app" >/dev/null 2>&1; then
    doctor_ok "codesign presente (ad-hoc ou válido)"
  else
    doctor_warn "codesign ausente/ inválido (rode 'claude-profiler repair')"
  fi
}

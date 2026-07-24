#!/bin/bash
#
# lib/repair.sh — corrige automaticamente problemas comuns detectados pelo
# `claude-profiler doctor`: aliases, launcher, binário local, codesign,
# permissões e ícones.
#
[ -n "${CP_REPAIR_SH_LOADED:-}" ] && return 0
CP_REPAIR_SH_LOADED=1

# repair_run [nome_do_perfil]
#
# Sem argumentos, repara todos os perfis. Com um argumento, repara apenas
# o perfil informado.
repair_run() {
  local target="${1:-}"

  alias_ensure_file
  alias_ensure_sourced

  local count
  count="$(meta_count)"
  if [ "$count" -eq 0 ]; then
    cp_log_info "Nenhum perfil cadastrado."
    return 0
  fi

  meta_load
  local ids=("${CP_META_ID[@]}")

  local id
  for id in "${ids[@]}"; do
    [ -n "$id" ] || continue
    if [ -n "$target" ]; then
      local resolved
      resolved="$(profile_resolve_id "$target" 2>/dev/null || true)"
      [ "$id" = "$resolved" ] || continue
    fi
    repair_one "$id"
  done

  cp_log_success "Reparo concluído."
}

repair_one() {
  local id="$1"
  local name app config icon type

  name="$(meta_get "$id" name)"
  app="$(meta_get "$id" app)"
  config="$(meta_get "$id" config)"
  icon="$(meta_get "$id" icon)"
  type="$(meta_get "$id" type)"

  cp_log_info "Reparando perfil '$id' ($type) ..."

  # 1. Diretório de configuração (comum aos dois tipos).
  cp_ensure_dir "$config"

  # 2-5. Bundle/binário/launcher/Info.plist — específicos por tipo.
  if [ "$type" = "wrapper" ]; then
    repair_one_wrapper "$id" "$name" "$app" "$config"
  else
    repair_one_full "$id" "$name" "$app" "$config"
  fi

  # 6. Ícone (se referenciado e existente). icon_install só sobrescreve o
  #    arquivo .icns já referenciado por CFBundleIconFile, sem tocar em
  #    mais nada do Info.plist. Isso roda ANTES do codesign (passo 7) —
  #    reassinar depois de trocar o ícone evita um bundle com assinatura
  #    ad-hoc que não corresponde mais aos recursos reais.
  # Perfis casca usam sempre o ícone do Claude original — nunca reinstalamos um
  # ícone customizado neles (um `icon` remanescente em profiles.json só pode vir
  # de um perfil criado antes dessa regra, ou de edição manual).
  if [ "$type" != "wrapper" ] && [ -n "$icon" ] && [ -f "$icon" ]; then
    icon_install "$app" "$icon"
  fi

  # 7. codesign.
  bundle_codesign "$app" || cp_log_warn "codesign ainda falhando para $app"

  # 8. Permissões gerais.
  chmod -R u+rwX "$app" 2>/dev/null || true

  # 9. Alias.
  alias_add "$id" "$config"

  bundle_register "$app"

  meta_update_field "$id" "last_sync" "$(cp_now_iso)"

  cp_log_success "Perfil '$id' reparado."
}

# Reparo de um perfil FULL: bundle completo, com cópia local do binário
# Electron dentro do próprio .app.
repair_one_full() {
  local id="$1" name="$2" app="$3" config="$4"

  # Bundle ausente por completo -> recria do zero (aqui, e só aqui, o
  # Claude.app original é necessário).
  if [ ! -d "$app" ]; then
    cp_log_warn "Bundle ausente, recriando a partir de $CP_ORIGINAL_APP"
    bundle_create "$app" "$config" "1" "$name"
  fi

  local exec_name real_binary_name real_binary_path launcher
  exec_name="$(bundle_executable_name "$app")"
  real_binary_name="${exec_name}${bundle_real_binary_suffix}"
  real_binary_path="$app/Contents/MacOS/$real_binary_name"
  launcher="$app/Contents/MacOS/$exec_name"

  # Binário local (cópia real do Electron) ausente -> restaura a partir do
  # Claude.app original, se disponível.
  if [ ! -x "$real_binary_path" ]; then
    cp_log_warn "Binário local do perfil ausente, restaurando cópia"
    if [ -f "$CP_ORIGINAL_APP/Contents/MacOS/$(bundle_executable_name "$CP_ORIGINAL_APP")" ]; then
      cp "$CP_ORIGINAL_APP/Contents/MacOS/$(bundle_executable_name "$CP_ORIGINAL_APP")" "$real_binary_path"
      chmod +x "$real_binary_path"
    else
      cp_log_error "Claude.app original também não tem o binário; não foi possível restaurar '$id'"
    fi
  fi

  # Launcher quebrado/ausente.
  if ! launcher_check "$launcher" "$real_binary_name"; then
    cp_log_warn "Reinstalando launcher"
    launcher_write "$launcher" "$real_binary_name" "$config" "$config/user-data" "$name"
  fi
  chmod 755 "$launcher" 2>/dev/null || true

  # Info.plist ausente/corrompido -> restaura uma cópia intacta a partir do
  # Claude.app original (nunca inventamos nome/identificador — ver
  # lib/bundle.sh para a política de não alterar Info.plist).
  local plist="$app/Contents/Info.plist"
  if ! /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist" >/dev/null 2>&1; then
    cp_log_warn "Info.plist corrompido, restaurando"
    repair_restore_info_plist "$app" "$exec_name"
  fi
}

# Reparo de um perfil CASCA (--wrapper): não há binário local a restaurar. O
# que importa é o Claude original existir e o launcher apontar para ele. Como
# recriar a casca é barato (poucos KB), qualquer dano estrutural é resolvido
# regerando-a por inteiro.
repair_one_wrapper() {
  local id="$1" name="$2" app="$3" config="$4"

  if [ ! -d "$app" ]; then
    cp_log_warn "Casca ausente, recriando"
    bundle_create_wrapper "$app" "$config" "1" "$name"
    return 0
  fi

  local exec_name launcher

  if [ ! -d "$CP_ORIGINAL_APP" ]; then
    cp_log_error "Claude.app original ausente ($CP_ORIGINAL_APP): a casca '$id' não abrirá até o Claude Desktop ser reinstalado."
    return 0
  fi

  # Info.plist da casca corrompido -> regenera a casca inteira.
  if ! /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist" >/dev/null 2>&1; then
    cp_log_warn "Info.plist da casca corrompido, recriando a casca"
    bundle_create_wrapper "$app" "$config" "1" "$name"
    return 0
  fi

  exec_name="$(bundle_executable_name "$app")"
  launcher="$app/Contents/MacOS/$exec_name"

  if ! launcher_check_wrapper "$launcher" "$CP_ORIGINAL_APP"; then
    cp_log_warn "Reinstalando launcher-casca"
    launcher_write_wrapper "$launcher" "$CP_ORIGINAL_APP" "$config" "$config/user-data" "$name"
  fi
  chmod 755 "$launcher" 2>/dev/null || true
}

# Restaura Info.plist a partir do Claude.app original sempre que possível
# (preservando fielmente nome/identificador originais). Só recorre ao
# template de referência (templates/Info.plist) como último recurso, caso
# o próprio Claude.app original também não esteja disponível — nesse caso,
# os valores de nome/identificador são apenas placeholders genéricos e o
# usuário é avisado explicitamente.
repair_restore_info_plist() {
  local app_path="$1" exec_name="$2"
  local dest="$app_path/Contents/Info.plist"

  if [ -f "$CP_ORIGINAL_APP/Contents/Info.plist" ]; then
    cp "$CP_ORIGINAL_APP/Contents/Info.plist" "$dest"
    cp_log_success "Info.plist restaurado a partir de $CP_ORIGINAL_APP (sem alterações de nome/identificador)"
    return 0
  fi

  cp_log_warn "Claude.app original indisponível: usando template genérico de Info.plist (nome/identificador serão placeholders — rode 'claude-profiler sync' assim que o Claude.app original estiver disponível novamente)"

  local template="$CP_TEMPLATES_DIR/Info.plist"
  local icon_file
  icon_file="$(icon_bundle_icon_file "$app_path" 2>/dev/null || printf 'AppIcon.icns')"

  [ -f "$template" ] || cp_die "Template Info.plist ausente: $template"

  sed \
    -e "s|__DISPLAY_NAME__|Claude|g" \
    -e "s|__BUNDLE_ID__|com.anthropic.claude|g" \
    -e "s|__EXECUTABLE__|${exec_name}|g" \
    -e "s|__ICON_FILE__|${icon_file}|g" \
    -e "s|__VERSION__|1.0.0|g" \
    "$template" > "$dest"
}

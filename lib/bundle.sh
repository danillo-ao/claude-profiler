#!/bin/bash
#
# lib/bundle.sh — duplicação e manipulação de bundles .app.
#
# Cada perfil é uma cópia COMPLETA e INDEPENDENTE de /Applications/Claude.app
# (ícone, Info.plist, frameworks, recursos e o próprio binário Electron).
# O Claude.app original só é usado no momento da criação/sincronização do
# perfil, como origem do `cp -R`; depois disso o perfil não depende mais
# dele em tempo de execução — o app duplicado continua funcionando mesmo
# que /Applications/Claude.app seja movido, renomeado ou removido.
#
# Para isso, dentro de cada bundle duplicado:
#   1. o binário Electron original (Contents/MacOS/<exec>) é RENOMEADO para
#      um nome interno (ex: "Claude-bin"), permanecendo como uma cópia
#      física local, dentro do próprio bundle;
#   2. um pequeno launcher (ver lib/launcher.sh) é instalado no lugar do
#      nome original (Contents/MacOS/<exec>), e apenas encaminha a execução
#      para esse binário LOCAL (resolvido em tempo de execução a partir do
#      próprio caminho do bundle), definindo --user-data-dir e
#      CLAUDE_CONFIG_DIR específicos do perfil.
#
# O Info.plist duplicado NÃO é alterado por este módulo. A única alteração
# de Info.plist em todo o projeto acontece em lib/icon.sh quando um ícone
# customizado é aplicado: além de reescrever o .icns referenciado por
# CFBundleIconFile, ele remove CFBundleIconName para que o macOS use esse
# .icns em vez do ícone embutido no Assets.car (que teria precedência). Nome,
# CFBundleDisplayName e CFBundleIdentifier permanecem exatamente como no
# Claude.app original.
#
[ -n "${CP_BUNDLE_SH_LOADED:-}" ] && return 0
CP_BUNDLE_SH_LOADED=1

bundle_lsregister_bin="/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister"

# Sufixo usado para renomear o binário Electron real dentro do bundle,
# preservando-o como uma cópia local independente.
bundle_real_binary_suffix="-bin"

# Garante que o Claude.app original esteja instalado.
bundle_require_original() {
  [ -d "$CP_ORIGINAL_APP" ] || cp_die "Claude.app não encontrado em $CP_ORIGINAL_APP. Instale o Claude Desktop antes de criar perfis."
}

# Nome do executável principal declarado no Info.plist de um bundle.
bundle_executable_name() {
  local app_path="$1"
  local plist="$app_path/Contents/Info.plist"
  local name
  name="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$plist" 2>/dev/null || true)"
  [ -n "$name" ] || name="Claude"
  printf '%s' "$name"
}

# Versão declarada no Info.plist de um bundle.
bundle_version() {
  local app_path="$1"
  local plist="$app_path/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist" 2>/dev/null || printf 'unknown'
}

# Bundle identifier declarado no Info.plist de um bundle (apenas leitura —
# este módulo nunca escreve nessa chave; veja o comentário no topo do
# arquivo).
bundle_identifier() {
  local app_path="$1"
  local plist="$app_path/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist" 2>/dev/null || printf ''
}

# Nome do binário Electron real (renomeado) dentro de um bundle de perfil.
bundle_real_binary_name() {
  local app_path="$1"
  printf '%s%s' "$(bundle_executable_name "$app_path")" "$bundle_real_binary_suffix"
}

# Reassina o bundle de forma ad-hoc, restaurando um estado executável válido
# após a duplicação/edição (que invalida a assinatura original).
bundle_codesign() {
  local app_path="$1"
  cp_require_cmd codesign

  local entitlements="$CP_TEMPLATES_DIR/entitlements.plist"
  local args=(--force --deep --sign -)
  if [ -f "$entitlements" ]; then
    args+=(--entitlements "$entitlements")
  fi

  if ! codesign "${args[@]}" "$app_path" >/dev/null 2>&1; then
    cp_log_warn "codesign ad-hoc falhou para $app_path (o app pode pedir permissão do Gatekeeper na primeira execução)"
    return 1
  fi
  return 0
}

# Registra/atualiza o bundle no LaunchServices, para que Dock/Spotlight/Finder
# reconheçam a cópia (mesmo compartilhando o mesmo bundle identifier do
# Claude.app original, cada uma tem um caminho de disco distinto).
bundle_register() {
  local app_path="$1"
  touch "$app_path" 2>/dev/null || true
  if [ -x "$bundle_lsregister_bin" ]; then
    "$bundle_lsregister_bin" -f "$app_path" >/dev/null 2>&1 || true
  fi
}

bundle_unregister() {
  local app_path="$1"
  if [ -x "$bundle_lsregister_bin" ]; then
    "$bundle_lsregister_bin" -u "$app_path" >/dev/null 2>&1 || true
  fi
}

# bundle_create <app_path> <config_dir> <force:0|1> [display_name]
#
# Duplica o Claude.app original em <app_path> e instala o launcher que
# encaminha para a cópia local do binário. <display_name> é usado apenas
# para logs e para um comentário informativo dentro do launcher — nenhuma
# chave do Info.plist é escrita a partir dele.
bundle_create() {
  local app_path="$1"
  local config_dir="$2"
  local force="${3:-0}"
  local display_name="${4:-$(basename "$app_path" .app)}"

  bundle_require_original

  if [ -d "$app_path" ]; then
    if [ "$force" = "1" ]; then
      rm -rf "$app_path"
    else
      cp_die "Já existe um bundle em '$app_path'. Use 'claude-profiler remove' primeiro ou 'sync' para recriar."
    fi
  fi

  cp_log_info "Duplicando $(basename "$CP_ORIGINAL_APP") -> $(basename "$app_path") ..."
  cp -R "$CP_ORIGINAL_APP" "$app_path"

  local exec_name real_binary_name real_binary_path launcher_path
  exec_name="$(bundle_executable_name "$app_path")"
  real_binary_name="${exec_name}${bundle_real_binary_suffix}"
  real_binary_path="$app_path/Contents/MacOS/$real_binary_name"
  launcher_path="$app_path/Contents/MacOS/$exec_name"

  if [ ! -f "$launcher_path" ]; then
    rm -rf "$app_path"
    cp_die "Não foi possível localizar o binário duplicado em $launcher_path"
  fi

  # Renomeia o binário Electron real (já duplicado localmente pelo `cp -R`
  # acima) para um nome interno, e instala o launcher no lugar do nome
  # original. A partir daqui, este bundle não depende mais do Claude.app
  # original em tempo de execução.
  mv "$launcher_path" "$real_binary_path"
  chmod +x "$real_binary_path"

  local user_data_dir="$config_dir/user-data"
  launcher_write "$launcher_path" "$real_binary_name" "$config_dir" "$user_data_dir" "$display_name"

  # Info.plist é deliberadamente deixado intacto (mesmo CFBundleExecutable
  # de sempre, que agora aponta para o launcher; mesmo nome/identificador do
  # Claude.app original). A única exceção é o ícone, tratado por icon.sh.

  bundle_codesign "$app_path" || true
  bundle_register "$app_path"

  cp_log_success "Bundle criado: $app_path"
}

# Remove um bundle de perfil do disco.
bundle_remove() {
  local app_path="$1"
  if [ -d "$app_path" ]; then
    bundle_unregister "$app_path"
    rm -rf "$app_path"
    cp_log_success "Bundle removido: $app_path"
  fi
}

# Verdadeiro se um processo do bundle estiver em execução (reexporta de
# common.sh para manter o "namespace" bundle_* consistente).
bundle_is_running() { cp_is_running "$1"; }

#!/bin/bash
#
# lib/icon.sh — conversão e instalação de ícones customizados em um bundle.
#
# Aceita .icns, .png, .jpg/.jpeg e .svg. Usa ferramentas nativas do macOS
# (sips, iconutil) sempre que possível; usa `fileicon` ou ImageMagick quando
# disponíveis para simplificar/ampliar o suporte, mas nunca falha o processo
# de criação do perfil caso um ícone customizado não possa ser aplicado —
# nesse caso o ícone padrão do Claude (já duplicado junto ao bundle) é
# mantido e um aviso é exibido.
#
[ -n "${CP_ICON_SH_LOADED:-}" ] && return 0
CP_ICON_SH_LOADED=1

# Descobre o nome do arquivo .icns referenciado pelo Info.plist do bundle.
icon_bundle_icon_file() {
  local app_path="$1"
  local plist="$app_path/Contents/Info.plist"
  local name

  [ -f "$plist" ] || { printf '%s' "AppIcon.icns"; return 0; }

  name="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$plist" 2>/dev/null || true)"
  [ -n "$name" ] || name="AppIcon.icns"
  case "$name" in
    *.icns) printf '%s' "$name" ;;
    *)      printf '%s.icns' "$name" ;;
  esac
}

# Faz o macOS usar o ícone LEGADO (CFBundleIconFile -> .icns) em vez do ícone
# do asset catalog (Assets.car).
#
# Por quê: o Claude.app declara `CFBundleIconName` no Info.plist e embute o
# ícone do app dentro de `Contents/Resources/Assets.car`. No macOS moderno
# (Big Sur+, e especialmente com os ícones em camadas do macOS Tahoe/26), o
# Icon Services resolve o ícone do app a partir do asset catalog via
# CFBundleIconName e trata o CFBundleIconFile apenas como fallback. Como este
# módulo troca o ícone reescrevendo o .icns (CFBundleIconFile) — e NÃO o
# Assets.car —, a cópia continuaria exibindo o ícone original no Dock e na
# listagem de Applications enquanto CFBundleIconName existir.
#
# Removendo CFBundleIconName (e a variante em dicionário CFBundleIcons, se
# houver), o macOS passa a usar o .icns customizado que já escrevemos. O
# Assets.car é deixado intacto — sem a chave que o referencia como ícone do
# app, ele simplesmente não é mais consultado para esse fim. Falhas aqui são
# suaves: apenas emitimos um aviso.
icon_force_legacy_icns() {
  local app_path="$1"
  local plist="$app_path/Contents/Info.plist"

  [ -f "$plist" ] || return 0

  local key removed=0
  for key in CFBundleIconName CFBundleIcons; do
    if /usr/libexec/PlistBuddy -c "Print :$key" "$plist" >/dev/null 2>&1; then
      if /usr/libexec/PlistBuddy -c "Delete :$key" "$plist" >/dev/null 2>&1; then
        removed=1
      else
        cp_log_warn "Não foi possível remover $key do Info.plist de $(basename "$app_path"); o macOS pode continuar usando o ícone do asset catalog."
      fi
    fi
  done

  [ "$removed" = "1" ] && cp_log_info "Info.plist ajustado para usar o ícone customizado (.icns) em vez do asset catalog."
  return 0
}

# Rasteriza um SVG para PNG 1024x1024 usando ImageMagick (convert ou magick),
# caso disponível. Retorna 1 se não for possível.
icon_svg_to_png() {
  local svg="$1"
  local out_png="$2"

  if cp_has_cmd magick; then
    magick -background none -density 1024 "$svg" -resize 1024x1024 "$out_png" >/dev/null 2>&1
  elif cp_has_cmd convert; then
    convert -background none -density 1024 "$svg" -resize 1024x1024 "$out_png" >/dev/null 2>&1
  else
    return 1
  fi
}

# Gera um .icns a partir de um PNG usando sips + iconutil (ferramentas
# nativas do macOS).
icon_png_to_icns() {
  local png="$1"
  local out_icns="$2"
  local iconset
  iconset="$(mktemp -d)/icon.iconset"
  mkdir -p "$iconset"

  cp_require_cmd sips "sips é nativo do macOS; verifique sua instalação do sistema."
  cp_require_cmd iconutil "iconutil é nativo do macOS; verifique sua instalação do sistema."

  local size
  for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$png" --out "$iconset/icon_${size}x${size}.png" >/dev/null 2>&1
    local double=$((size * 2))
    sips -z "$double" "$double" "$png" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null 2>&1
  done

  iconutil -c icns "$iconset" -o "$out_icns"
  rm -rf "$(dirname "$iconset")"
}

# icon_install <app_path> <arquivo_de_origem>
#
# Instala o ícone customizado no bundle e atualiza o cache do Finder/Dock.
# Sempre retorna 0 (sucesso "suave") — falhas de conversão apenas emitem
# avisos e mantêm o ícone padrão já presente no bundle duplicado.
icon_install() {
  local app_path="$1"
  local source="$2"

  if [ ! -f "$source" ]; then
    cp_log_warn "Arquivo de ícone não encontrado: $source (mantendo ícone padrão)"
    return 0
  fi

  # Resolve para caminho absoluto: se o valor vier de profiles.json (usado
  # de novo depois por 'sync'/'repair'), um caminho relativo ao diretório
  # de trabalho de quando o perfil foi criado deixaria de existir mais
  # tarde, fazendo o ícone "sumir" silenciosamente em sincronizações
  # futuras mesmo que o arquivo original ainda exista em outro lugar.
  case "$source" in
    /*) ;;
    *) source="$(cd "$(dirname "$source")" >/dev/null 2>&1 && pwd)/$(basename "$source")" ;;
  esac

  # Caminho rápido: fileicon aplica o ícone diretamente, sem mexer no icns
  # interno do bundle.
  if cp_has_cmd fileicon; then
    if fileicon set "$app_path" "$source" >/dev/null 2>&1; then
      cp_log_success "Ícone aplicado via fileicon em $app_path"
      icon_force_legacy_icns "$app_path"
      icon_refresh_cache "$app_path"
      return 0
    fi
    cp_log_warn "fileicon falhou, tentando conversão manual para .icns"
  fi

  local icon_file icon_dest ext work_png tmp_icns
  icon_file="$(icon_bundle_icon_file "$app_path")"
  icon_dest="$app_path/Contents/Resources/$icon_file"
  ext="$(printf '%s' "$source" | awk -F. '{print tolower($NF)}')"
  work_png=""
  tmp_icns="$(mktemp -t claude-profiler-icon).icns"

  case "$ext" in
    icns)
      cp "$source" "$tmp_icns"
      ;;
    png|jpg|jpeg)
      work_png="$source"
      if [ "$ext" != "png" ]; then
        work_png="$(mktemp -t claude-profiler-icon).png"
        if cp_has_cmd sips; then
          sips -s format png "$source" --out "$work_png" >/dev/null 2>&1 || work_png="$source"
        fi
      fi
      icon_png_to_icns "$work_png" "$tmp_icns" || {
        cp_log_warn "Falha ao converter PNG/JPG para .icns (mantendo ícone padrão)"
        return 0
      }
      ;;
    svg)
      work_png="$(mktemp -t claude-profiler-icon).png"
      if icon_svg_to_png "$source" "$work_png"; then
        icon_png_to_icns "$work_png" "$tmp_icns" || {
          cp_log_warn "Falha ao converter SVG rasterizado para .icns (mantendo ícone padrão)"
          return 0
        }
      else
        cp_log_warn "SVG requer ImageMagick (convert/magick), não encontrado. Mantendo ícone padrão."
        return 0
      fi
      ;;
    *)
      cp_log_warn "Formato de ícone não suportado: .$ext (use .icns, .png, .jpg ou .svg)"
      return 0
      ;;
  esac

  if [ -s "$tmp_icns" ]; then
    mkdir -p "$(dirname "$icon_dest")"
    cp "$tmp_icns" "$icon_dest"
    local written_size
    written_size="$(cp_human_size "$icon_dest")"
    cp_log_success "Ícone (${written_size}) escrito em ${icon_dest#"$app_path"/} dentro de $(basename "$app_path")"
    # Sem isto, o macOS ignoraria o .icns recém-escrito e continuaria usando o
    # ícone do Assets.car (ver icon_force_legacy_icns).
    icon_force_legacy_icns "$app_path"
    cp_log_info "Se o Finder/Dock continuarem mostrando o ícone antigo, rode: killall Finder; killall Dock"
  else
    cp_log_warn "Conversão de ícone resultou em arquivo vazio (.icns não gerado); mantendo ícone padrão. Verifique se '$source' é uma imagem válida e se sips/iconutil funcionam neste Mac."
  fi

  rm -f "$tmp_icns"
  icon_refresh_cache "$app_path"
  return 0
}

# Atualiza timestamp do bundle (e do próprio arquivo de ícone/Info.plist) e
# pede ao LaunchServices para reindexar, ajudando o Finder/Dock a refletir
# o novo ícone mais rapidamente. Isso não é 100% garantido — o Icon
# Services do macOS pode manter um cache bem persistente; se o ícone não
# atualizar visualmente mesmo assim, `killall Finder; killall Dock` costuma
# resolver.
icon_refresh_cache() {
  local app_path="$1"
  local icon_file

  touch "$app_path" 2>/dev/null || true
  touch "$app_path/Contents/Info.plist" 2>/dev/null || true

  icon_file="$(icon_bundle_icon_file "$app_path" 2>/dev/null || true)"
  if [ -n "$icon_file" ] && [ -f "$app_path/Contents/Resources/$icon_file" ]; then
    touch "$app_path/Contents/Resources/$icon_file" 2>/dev/null || true
  fi

  local lsregister="/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister"
  if [ -x "$lsregister" ]; then
    "$lsregister" -f "$app_path" >/dev/null 2>&1 || true
  fi
  cp_has_cmd qlmanage && qlmanage -r icons >/dev/null 2>&1 || true
}

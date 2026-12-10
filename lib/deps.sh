#!/bin/bash
#
# lib/deps.sh — instala as dependências opcionais (comando `deps`).
#
# Hoje só o ImageMagick (comandos `magick`/`convert`), usado para converter
# ícones .svg. Qualquer um dos dois comandos basta.
#
[ -n "${CP_DEPS_SH_LOADED:-}" ] && return 0
CP_DEPS_SH_LOADED=1

deps_has_imagemagick() { cp_has_cmd magick || cp_has_cmd convert; }

deps_run() {
  if deps_has_imagemagick; then
    cp_log_success "ImageMagick já instalado ($(command -v magick || command -v convert))"
    return 0
  fi

  cp_log_info "Instalando ImageMagick (magick/convert) ..."
  if [ "$CP_PLATFORM" = "macos" ]; then
    cp_require_cmd brew "Instale o Homebrew (https://brew.sh) e rode 'claude-profiler deps' de novo."
    brew install imagemagick || cp_die "Falha ao instalar o ImageMagick via Homebrew."
  elif cp_has_cmd apt-get; then
    # WSL (Ubuntu/Debian): pede a senha do sudo.
    sudo apt-get update && sudo apt-get install -y imagemagick \
      || cp_die "Falha ao instalar o ImageMagick via apt-get."
  elif cp_has_cmd winget.exe; then
    # Git Bash: instala no Windows.
    winget.exe install --id ImageMagick.ImageMagick -e \
      || cp_die "Falha ao instalar o ImageMagick via winget."
  else
    cp_die "Não sei instalar o ImageMagick neste sistema. Instale manualmente: https://imagemagick.org/script/download.php"
  fi

  deps_has_imagemagick \
    || cp_die "ImageMagick instalado, mas 'magick'/'convert' ainda não está no PATH. Abra um novo terminal e rode 'claude-profiler doctor'."
  cp_log_success "ImageMagick instalado ($(command -v magick || command -v convert))."
}

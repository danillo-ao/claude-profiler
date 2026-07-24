#!/bin/bash
#
# tests/icon_test.sh — testes de lib/icon.sh.
#
# Executa contra um bundle .app "de mentira" montado em um diretório
# temporário (sem depender do Claude.app real), verificando que instalar um
# ícone customizado:
#   1. reescreve o .icns referenciado por CFBundleIconFile; e
#   2. remove CFBundleIconName do Info.plist, para que o macOS use o .icns
#      legado (CFBundleIconFile) em vez do ícone do asset catalog (Assets.car),
#      que tem precedência no macOS moderno e faria a cópia continuar exibindo
#      o ícone original.
#
set -euo pipefail

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$TEST_DIR/.." && pwd)"

# Carrega as libs sob teste com o mesmo CP_SCRIPT_DIR usado em produção.
export CP_SCRIPT_DIR="$REPO_DIR"
# shellcheck source=../lib/common.sh
source "$REPO_DIR/lib/common.sh"
# shellcheck source=../lib/icon.sh
source "$REPO_DIR/lib/icon.sh"

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# --- Monta um bundle .app mínimo com CFBundleIconFile + CFBundleIconName ------
app="$work/Fake.app"
mkdir -p "$app/Contents/Resources"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIconFile</key>
  <string>electron.icns</string>
  <key>CFBundleIconName</key>
  <string>Claude</string>
  <key>CFBundleIdentifier</key>
  <string>com.example.fake</string>
</dict>
</plist>
PLIST

# .icns "original" dentro do bundle: quadrado azul.
orig_png="$work/orig.png"
sips -s format png --setProperty format png -z 512 512 \
  --padColor 0000FF /dev/null --out "$orig_png" >/dev/null 2>&1 || true
if [ ! -f "$orig_png" ]; then
  # Fallback portátil: cria um PNG sólido via um .icns gerado de um retângulo.
  python3 - "$orig_png" <<'PY'
import struct, zlib, sys
def solid_png(path, rgb, size=512):
    w=h=size
    r,g,b=rgb
    raw=bytearray()
    row=bytes([r,g,b])*w
    for _ in range(h):
        raw.append(0); raw+=row
    def chunk(typ,data):
        c=typ+data
        return struct.pack(">I",len(data))+c+struct.pack(">I",zlib.crc32(c)&0xffffffff)
    ihdr=struct.pack(">IIBBBBB",w,h,8,2,0,0,0)
    png=b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",ihdr)+chunk(b"IDAT",zlib.compress(bytes(raw),9))+chunk(b"IEND",b"")
    open(path,"wb").write(png)
solid_png(sys.argv[1],(0,0,255))
PY
fi
icon_png_to_icns "$orig_png" "$app/Contents/Resources/electron.icns"
orig_icns_md5="$(md5 -q "$app/Contents/Resources/electron.icns")"

# Ícone customizado a instalar: quadrado vermelho (conteúdo distinto).
custom_png="$work/custom.png"
python3 - "$custom_png" <<'PY'
import struct, zlib, sys
w=h=512; r,g,b=255,0,0
raw=bytearray(); row=bytes([r,g,b])*w
for _ in range(h): raw.append(0); raw+=row
def chunk(t,d):
    c=t+d; return struct.pack(">I",len(d))+c+struct.pack(">I",zlib.crc32(c)&0xffffffff)
ihdr=struct.pack(">IIBBBBB",w,h,8,2,0,0,0)
open(sys.argv[1],"wb").write(b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",ihdr)+chunk(b"IDAT",zlib.compress(bytes(raw),9))+chunk(b"IEND",b""))
PY

# --- Ação sob teste -----------------------------------------------------------
icon_install "$app" "$custom_png" >/dev/null 2>&1

# --- Verificações -------------------------------------------------------------
new_icns_md5="$(md5 -q "$app/Contents/Resources/electron.icns")"
if [ "$new_icns_md5" = "$orig_icns_md5" ]; then
  fail "electron.icns não foi reescrito pelo icon_install"
fi
pass "electron.icns reescrito com o ícone customizado"

if /usr/libexec/PlistBuddy -c 'Print :CFBundleIconName' "$app/Contents/Info.plist" >/dev/null 2>&1; then
  fail "CFBundleIconName ainda presente — macOS continuaria usando o ícone do Assets.car (ícone original)"
fi
pass "CFBundleIconName removido — macOS usará o electron.icns customizado (CFBundleIconFile)"

# CFBundleIconFile deve permanecer intacto.
icon_file="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$app/Contents/Info.plist" 2>/dev/null || true)"
[ "$icon_file" = "electron.icns" ] || fail "CFBundleIconFile foi alterado indevidamente (=$icon_file)"
pass "CFBundleIconFile preservado (electron.icns)"

printf '\nTodos os testes de ícone passaram.\n'

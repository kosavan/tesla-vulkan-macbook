#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Prueba local y opcional. Reutiliza el ejecutable de pruebas/d3d9/d3d9.c.
set -euo pipefail

usage() {
   cat <<'USO'
Uso: bash pruebas/dxvk-local.sh ICD.json WINE_BIN D3D9_DLL PRUEBA.exe [WINE_LIBS]
  bash pruebas/dxvk-local.sh ~/vk/tesla/tesla_icd.json ~/vk/wine/bin \
      ~/vk/dxvk/x64/d3d9.dll ~/vk/win/d3d9-64.exe

Linux, Bash, GNU coreutils, Wine (wine y wineserver en WINE_BIN) y DXVK 2.2.
Para 32 bits usa Wine WoW64, x32/d3d9.dll y d3d9-32.exe juntos.
Para compilar la prueba de 64 bits desde la raíz del proyecto:
  x86_64-w64-mingw32-gcc -O1 -Wall -o d3d9-64.exe pruebas/d3d9/d3d9.c -ld3d9 -lgdi32
Para 32 bits cambia x86_64 por i686 y el nombre de salida.

WINE_GRAFICOS=null (por omisión) usa un monitor virtual y Present por GDI.
Para probar la presentación en pantalla usa WINE_GRAFICOS=wayland o x11
desde la sesión gráfica. WINE_LIBS es un directorio opcional de bibliotecas.
Usa solo binarios de confianza y un único manifiesto de la GeForce 320M.
El prefijo es temporal. No se descargan ni instalan paquetes.
USO
}

fallo() { echo "ERROR: $*" >&2; exit 1; }
if [[ ${1:-} == --help || ${1:-} == -h ]]; then usage; exit 0; fi
if (( $# < 4 || $# > 5 )); then usage >&2; exit 2; fi

icd=$(realpath -e -- "$1")
bin=$(realpath -e -- "$2")
dll=$(realpath -e -- "$3")
exe=$(realpath -e -- "$4")
[[ $icd == *.json && $icd != *:* ]] || fallo "Se necesita un solo ICD .json"
for f in "$icd" "$dll" "$exe"; do
   [[ -f $f && -r $f ]] || fallo "No se puede leer $f"
done
for f in "$bin/wine" "$bin/wineserver"; do
   [[ -f $f && -x $f ]] || fallo "No se puede ejecutar $f"
done
if (( $# == 5 )); then
   libs=$(realpath -e -- "$5")
   [[ -d $libs && $libs != *:* ]] || fallo "WINE_LIBS debe ser un directorio"
   export LD_LIBRARY_PATH="$libs${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi

graficos=${WINE_GRAFICOS:-null}
case $graficos in
   null) unset DISPLAY WAYLAND_DISPLAY WAYLAND_SOCKET ;;
   wayland) unset DISPLAY ;;
   x11) export XAUTHORITY="${XAUTHORITY:-$HOME/.Xauthority}" ;;
   *) fallo "WINE_GRAFICOS debe ser null, wayland o x11" ;;
esac

umask 077
tmp=$(mktemp -d /tmp/tesla-dxvk.XXXXXXXXXX)
readonly tmp
export WINEPREFIX="$tmp/prefix" WINELOADER="$bin/wine" WINESERVER="$bin/wineserver"
export HOME="$tmp/home" XDG_CACHE_HOME="$tmp/cache" XDG_CONFIG_HOME="$tmp/config" XDG_DATA_HOME="$tmp/data"
export WINEDEBUG=-all WINEDLLOVERRIDES='mscoree,mshtml,winemenubuilder.exe='
unset WINEARCH WINEDLLPATH VK_ADD_DRIVER_FILES DXVK_CONFIG DXVK_CONFIG_FILE DXVK_HUD DXVK_STATE_CACHE_PATH
export VK_DRIVER_FILES="$icd" VK_ICD_FILENAMES="$icd"

limpiar() {
   # wineserver identifica la sesión por WINEPREFIX. Solo parar la de esta prueba.
   if (( $? != 0 )) && [[ -d $WINEPREFIX ]]; then
      timeout -k 2 5 "$WINESERVER" -k >/dev/null 2>&1 || true
      timeout -k 2 10 "$WINESERVER" -w >/dev/null 2>&1 || true
   fi
   cd /
   [[ $tmp == /tmp/tesla-dxvk.?????????? ]] && rm -rf -- "$tmp"
}
trap limpiar EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

mkdir "$HOME" "$tmp/run"
cd "$tmp/run"
# DLL junto al .exe, sin sobrescribir los enlaces de system32 o syswow64.
cp -- "$dll" d3d9.dll
cp -- "$exe" prueba.exe
timeout -k 5 120 "$WINELOADER" wineboot.exe -i
timeout -k 5 30 "$WINELOADER" reg.exe add 'HKCU\Software\Wine\Drivers' /v Graphics /d "$graficos" /f
timeout -k 5 45 "$WINESERVER" -w

gpu='NVIDIA GeForce 320M (MCP89) (NVAF, tesla)'
# Wine X11 puede sustituir el nombre de la GPU por el proveedor de XRandR.
# El ICD ya está aislado. Comprobar el PCI ID y el driver tras crear el dispositivo.
unset DXVK_FILTER_DEVICE_NAME
export DXVK_LOG_LEVEL=info DXVK_LOG_PATH=. DXVK_STATE_CACHE=0
export WINEDLLOVERRIDES="d3d9=n;$WINEDLLOVERRIDES"
echo "ICD: $icd | Wine: $graficos | DLL: $dll | Prueba: $exe"
rc=0
timeout -k 5 120 "$WINELOADER" ./prueba.exe >salida 2>errores || rc=$?
tr -d '\r' <salida >resultado
cat resultado
if (( rc != 0 )) || [[ ! -s prueba_d3d9.log ]]; then
   tail -n 40 errores >&2
   if (( rc != 0 )); then echo "Wine terminó con código $rc" >&2; exit "$rc"; fi
   fallo "DXVK no creó el registro de D3D9"
fi
timeout -k 5 45 "$WINESERVER" -w

# Exigir el dispositivo elegido al crear el VkDevice, no solo el enumerado.
tr -d '\r' <prueba_d3d9.log >dxvk.log
grep -E '^info: +((DXVK|Device|Driver) *:)' dxvk.log || true
grep -Eq '^info: +DXVK: v2\.2$' dxvk.log || fallo "No se cargó DXVK 2.2"
device=$(sed -nE 's/^info: +Device *: +//p' dxvk.log | head -n 1)
[[ $device == "$gpu" || ( $graficos == x11 && $device == modesetting ) ]] || fallo "Nombre de dispositivo inesperado"
grep -Eq '^info: +Driver : tesla ' dxvk.log || fallo "No se confirmó el driver tesla"
grep -Fq "adaptador: $device (" resultado || fallo "D3D9 no confirmó el adaptador"
grep -Fxq 'PCI: 10de:08a0' resultado || fallo "El PCI ID no corresponde a la GeForce 320M de este MacBook"
grep -Fqx 'RESULTADO: todo bien' resultado || fallo "Falló la prueba D3D9"
echo "OK: DXVK 2.2, GeForce 320M, lectura de cuatro píxeles y 30 Present ($graficos)"

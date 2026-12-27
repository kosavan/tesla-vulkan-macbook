#!/usr/bin/env bash
# Compila el driver Vulkan «tesla» (GeForce 320M) dentro de Mesa, en un contenedor Debian 13.
#   tesla/          el driver (se copia a src/tesla/ del árbol de Mesa)
#   parches/*.patch los enganches en el meson de Mesa
#   fuentes/mesa    Mesa (fuera de git); se compila en fuentes/obra
# Resultado: fuentes/salida/libvulkan_tesla.so
# RELEASE=1 ./compilar.sh: versión para publicar (sin asserts ni depuración, -march=core2 -msse4.1: el Core 2 Duo P8600 del Mac
# mini 2010, SSE4.1 sin SSE4.2) en fuentes/obra-release → fuentes/salida/release/libvulkan_tesla.so
set -euo pipefail
cd "$(dirname "$0")"
AQUI=$PWD
MESA=$AQUI/fuentes/mesa
IMAGEN=tesla-mesa
# Debian 13 incluye wayland-protocols 1.44. En Xfce/X11 no es necesario
# compilar Wayland. Para compilar los dos WSI hacen falta protocolos >= 1.50.
PLATFORMS=${TVK_PLATFORMS:-x11}
case "$PLATFORMS" in
  x11|wayland,x11) ;;
  *) echo "TVK_PLATFORMS: x11 o wayland,x11" >&2; exit 2 ;;
esac

# Mesa en la versión con la que se ha probado (el driver usa su runtime Vulkan y el compilador nv50)
MESA_COMMIT=f4a7eabe72a5a70ae38f9f9ffd35259f562b7c7b
if [ ! -d "$MESA/.git" ]; then
  mkdir -p fuentes
  git clone https://gitlab.freedesktop.org/mesa/mesa.git "$MESA"
  git -C "$MESA" checkout -q "$MESA_COMMIT"
fi

podman build -q -t "$IMAGEN" . >/dev/null

# Enganches de meson (una sola vez) y el driver
for p in parches/*.patch; do
  if git -C "$MESA" apply --check "$AQUI/$p" 2>/dev/null; then git -C "$MESA" apply "$AQUI/$p"; fi
done
rsync -a --delete tesla/ "$MESA/src/tesla/"

if [ "${RELEASE:-0}" = 1 ]; then
  OBRA=obra-release SALIDA=salida/release
  OPCIONES="--buildtype=release -Db_ndebug=true"
  CPU="-march=core2 -msse4.1"
else
  OBRA=obra SALIDA=salida
  OPCIONES="--buildtype=debugoptimized -Db_ndebug=false"
  CPU=""
fi
if [ "$PLATFORMS" = x11 ]; then OBRA=$OBRA-x11; fi
mkdir -p fuentes/$OBRA fuentes/$SALIDA
podman run --rm -e PLATFORMS="$PLATFORMS" -e OBRA=$OBRA -e SALIDA=$SALIDA -e OPCIONES="$OPCIONES" -e CFLAGS="$CPU" -e CXXFLAGS="$CPU" -v "$AQUI/fuentes:/f:Z" "$IMAGEN" bash -euc '
  cd /f/mesa
  if [ ! -f /f/$OBRA/build.ninja ]; then
    meson setup /f/$OBRA $OPCIONES \
      -Dvulkan-drivers=tesla -Dgallium-drivers= -Dplatforms="$PLATFORMS" \
      -Dopengl=false -Dgles1=disabled -Dgles2=disabled -Degl=disabled -Dgbm=disabled -Dglx=disabled \
      -Dllvm=disabled -Dvalgrind=disabled -Dlibunwind=disabled -Dlmsensors=disabled \
      -Dbuild-tests=false -Dvideo-codecs= -Dvulkan-layers= -Dtools= -Dxmlconfig=disabled -Dzstd=enabled
  fi
  ninja -C /f/$OBRA
  cp /f/$OBRA/src/tesla/libvulkan_tesla.so /f/$SALIDA/
'
ls -la fuentes/$SALIDA/

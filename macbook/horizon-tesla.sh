#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Opt in per process. Never change the system Vulkan loader or game saves.
set -euo pipefail
dir=$(cd -- "$(dirname -- "$0")" && pwd -P)
width=640 height=400 check=0
for option in "$@"; do
    case "$option" in
        --large) width=1152 height=720 ;;
        --check) check=1 ;;
        *) echo "Usage: $0 [--large] [--check]" >&2; exit 2 ;;
    esac
done
icd=${TVK_ICD:-"$dir/tesla_icd.json"}
launcher=${HORIZON_LAUNCHER:-"$HOME/.local/bin/horizon-launcher"}
if [[ ! -x "$launcher" || ! -r "$icd" || "$icd" != /* || "$icd" == *:* ]]; then
    echo "Expected a Horizon launcher executable and one absolute TVK_ICD path" >&2
    exit 2
fi
if (( check )); then
    python3 - "$icd" <<'PY'
import json
import pathlib
import sys

manifest = pathlib.Path(sys.argv[1])
library = manifest.parent / json.loads(manifest.read_text())["ICD"]["library_path"]
if library.name != "libvulkan_tesla.so" or not library.is_file():
    sys.exit("Tesla ICD library not found")
print("Horizon launcher and Tesla manifest OK")
PY
    printf 'Window %sx%s, render distance 2\n' "$width" "$height"
    exit
fi
cd "$HOME"
unset LD_LIBRARY_PATH
unset LIBGL_ALWAYS_SOFTWARE MESA_LOADER_DRIVER_OVERRIDE GALLIUM_DRIVER LP_NUM_THREADS
unset VK_ICD_FILENAMES VK_ADD_DRIVER_FILES TVK_OPT TVK_GOPT TVK_CODE_KIB
export VK_DRIVER_FILES="$icd" HORIZON_GRAPHICS_API=vulkan WGPU_BACKEND=vulkan
# On MCP89 keep ordinary Vulkan buffers out of the small reserved VRAM.
# Request physical window dimensions even when Xft DPI is above 96.
export TVK_GART_BUFFERS="${TVK_GART_BUFFERS:-1}" WINIT_X11_SCALE_FACTOR=1
export HORIZON_FLAT_DRAWS=0 HORIZON_PARTICLES_GPU=0 HORIZON_GPU_CULL=0
export HORIZON_NO_ENTITY_SKIN=1 HORIZON_HDR_OUTPUT=off
exec "$launcher" play --instance horizon --arg=--width --arg="$width" \
    --arg=--height --arg="$height" --arg=--render-distance --arg=2

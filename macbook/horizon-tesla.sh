#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Opt in per process. Never change the system Vulkan loader or game saves.
set -euo pipefail
dir=$(cd -- "$(dirname -- "$0")" && pwd -P)
icd=${TVK_ICD:-"$dir/tesla_icd.json"}
launcher=${HORIZON_LAUNCHER:-"$HOME/.local/bin/horizon-launcher"}
if [[ ! -x "$launcher" || ! -r "$icd" || "$icd" != /* || "$icd" == *:* ]]; then
    echo "Expected a Horizon launcher executable and one absolute TVK_ICD path" >&2
    exit 2
fi
if [[ ${1:-} == --check ]]; then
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
    exit
fi
if (( $# != 0 )); then echo "Usage: $0 [--check]" >&2; exit 2; fi
cd "$HOME"
unset LIBGL_ALWAYS_SOFTWARE MESA_LOADER_DRIVER_OVERRIDE GALLIUM_DRIVER LP_NUM_THREADS
unset VK_ICD_FILENAMES VK_ADD_DRIVER_FILES TVK_OPT TVK_GOPT TVK_CODE_KIB
export VK_DRIVER_FILES="$icd" HORIZON_GRAPHICS_API=vulkan WGPU_BACKEND=vulkan
export HORIZON_FLAT_DRAWS=0 HORIZON_PARTICLES_GPU=0 HORIZON_GPU_CULL=0
export HORIZON_NO_ENTITY_SKIN=1 HORIZON_HDR_OUTPUT=off
exec "$launcher" play --instance horizon --arg=--width --arg=640 \
    --arg=--height --arg=400 --arg=--render-distance --arg=2

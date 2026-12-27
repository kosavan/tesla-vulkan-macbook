![Tesla Vulkan on a 2010 MacBook7,1 with GeForce 320M, Arch Linux, nouveau and X11](docs/macbook-320m.png)

# GeForce 320M on MacBook7,1

[Русский · результаты и сборка](macbook/README.md) · [Proyecto original en español](README.upstream.md) · [Test code](pruebas/array_stride.c) · [MIT](LICENSE)

This is a hardware experiment based on [José Luis Campaña Pérez’s tesla-vulkan](https://github.com/jlcampana/tesla-vulkan/tree/ff397461dbb6cd6dbc8db7f41bb65aec881a160e). We tried to understand why [Horizon](https://github.com/horizon-rust/horizon) could open its menu on a white MacBook but sometimes crashed when loading a world or drew black trees.

The machine was a **2010 MacBook7,1** with a Core 2 Duo P8600 at 2.40 GHz and integrated GeForce 320M (MCP89, NVAF). It ran Arch Linux, Xfce and X11 with the nouveau kernel driver. The GPU shares system RAM, with 256 MB reserved for graphics. We selected the experimental Vulkan driver for individual processes and left the system OpenGL driver in place.

> [!WARNING]
> Earlier runs produced GPU faults. We also saw corrupted text in Xfce after testing. The cause of the desktop artifacts remains uncertain. Save work before experimenting, use a copy of the world and stop if artifacts appear. Keep the driver local to the test process.

## Two short runs in Horizon

We started a copy of the same world directly with `--world`. Both runs used a **1152 × 720 window, 50% 3D render scale and a two-chunk render distance**. Birch trees and a log were visible in the test scene. Both processes exited with code 0.

![Run 1 averaged 21.0 completed Present calls per second over the last 120 calls. Run 2 averaged 18.0 over the last 360 calls.](docs/present-cadence.png)

The [driver](tesla/tvk_device.c) recorded timestamps on the CPU as Vulkan presentation calls returned. Run 1 averaged **21.0 calls/s** over the last 120 calls. Run 2 averaged **18.0 calls/s** over the last 360, with a median interval of 55.1 ms and a 95th percentile of 61.1 ms. The second run peaked at 71 °C on the CPU and 74 °C on the GPU with automatic fan control.

These samples cover roughly 6 and 20 seconds. They measure submission cadence. Displayed FPS, sustained play and other worlds remain unverified. The charts use [recorded summaries](macbook/README.md). Raw timing traces are not included.

### What changed between the tests

- **Loading a world.** The driver can [reuse freed shader code](tesla/tvk_code_pool.h), uses 2 MiB segments by default and counts descriptor bindings by shader stage. The game reached a world with these changes.
- **Black textures.** Small texture arrays passed our first checks while trees still rendered black. The larger test below exposed a second addressing problem.
- **Memory pressure.** An earlier build (v8) lost the device after 208 presentation calls with `ttm_validate` and `-12` errors. In both runs above (v11), `TVK_GART_BUFFERS=1` let ordinary buffers use shared memory on MCP89. This option is off by default in the driver and enabled in the [Horizon wrapper](macbook/horizon-tesla.sh). Scene conditions varied, so we cannot isolate the effect of this option.

## Testing the texture fix

In one 64 × 64 RGBA8 array with seven mip levels, storage writes used a **32,768-byte** step between layers while the sampler expected **24,576 bytes**. The driver now keeps the native spacing and handles the partial tile row in the compute shader.

![Mismatches dropped from 21,844 of 27,305 to zero on 64 × 64 × 5 and from 6,098 of 9,147 to zero on 70 × 33 × 3, comparing local builds v3 and v7.](docs/array-sampling.png)

The v3 and v7 labels refer to local builds. Both small arrays matched the reference in v7. Horizon used arrays with up to 512 layers. At mip index 2, layer 171 gave a row offset of 171 × 384 = 65,664, which wraps to 128 in 16 bits. For levels that fit in a single tile row, the [compute view](tesla/tvk_image.c) now uses a wider row when the layout allows it.

The [deep test](macbook/TESTS.md) checked **15 selected layers out of 512**, with seven mip levels and 81,915 texels per readback method. Sampling and direct copies matched the reference on v8 and v11. Other formats and taller mip levels still need coverage.

## Running the checks

From a clean checkout on Linux with Git, Podman and rsync, build the X11 driver with `RELEASE=1 TVK_PLATFORMS=x11 ./compilar.sh`. The [build script](compilar.sh) pins Mesa on the first checkout. Follow the [build and launcher notes](macbook/README.md) to create the process-local manifest. Upstream release binaries do not include these changes.

With the [test binaries](macbook/TESTS.md) and manifest already on the test machine, adjust the two paths below for your setup. The helper that builds the test suite also copies it to the SSH target you specify.

```sh
icd="$HOME/vk/tesla/tesla_icd.json"
VK_DRIVER_FILES="$icd" "$HOME/vk/array_stride"
VK_DRIVER_FILES="$icd" "$HOME/vk/array_stride" --deep
```

For timing, set `TVK_FRAME_TIMES` to an absolute path for a new trace in the game process. From the repository root, run `python3 pruebas/present-times.py /path/to/trace.ns --last 120`. The launchers open the menu. The direct world loads described above were separate test invocations.

**Separate D3D9 check.** On local build v3, a small [x86-64 test](pruebas/d3d9/d3d9.c) through Wine 11.23 and DXVK 2.2 on X11 matched four reference pixels and issued 30 Present calls. This only covers that test. Horizon used Vulkan directly.

## Credits and vibe coding

José Luis Campaña Pérez created the [original driver](https://github.com/jlcampana/tesla-vulkan). His [README](README.upstream.md) describes the project’s use of Claude. The original MIT copyright notice is preserved in [LICENSE](LICENSE).

We used **vibe coding** for the MacBook changes. The owner ran the laptop and reported what was visible. OpenAI Codex wrote driver changes, tests and scripts, helped run checks and drafted these notes. The measurements above come from that one machine. This repository contains source and test tools only, with no game, account data or saved worlds.

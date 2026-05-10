# ExecuTorch Build Notes

This note documents how this workspace builds ExecuTorch for NuttX on the XIAO
nRF52840 Sense, and why the build differs from a normal host ExecuTorch build.

The target is a Cortex-M4F system running NuttX. The app side is
`apps/examples/executorch_sine`, which links prebuilt ExecuTorch static
libraries and runs an embedded `.pte` model.

## Current Shape

The main entry point is:

```sh
./build.sh executorch [model.pte]
```

The wrapper:

- Uses ExecuTorch's `arm-baremetal` CMake preset.
- Overrides the toolchain with `executorch/cmake/toolchain-nuttx-oneboard.cmake`.
- Enables the Cortex-M backend and CMSIS-NN kernels.
- Disables host-only components that are not useful on NuttX.
- Uses local `CMSIS-NN` and `CMSIS_5` submodules when present.
- Builds into `executorch/cmake-out-nuttx-baremetal-armgnu`.
- Stages static libraries into `apps/examples/executorch_sine/lib`.
- Optionally copies a `.pte` file into the example app and regenerates the
  embedded model header.

The relevant files are:

- `build.sh`
- `executorch/cmake/toolchain-nuttx-oneboard.cmake`
- `executorch/backends/cortex_m/CMakeLists.txt`
- `executorch/third-party/CMakeLists.txt`
- `apps/examples/executorch_sine/Kconfig`
- `apps/examples/executorch_sine/Make.defs`
- `apps/examples/executorch_sine/Makefile`

## CMSIS Dependencies

ExecuTorch contains the Cortex-M backend integration, but CMSIS-NN itself is an
external dependency. In a normal online CMake build, ExecuTorch's Cortex-M
CMake logic can fetch CMSIS-NN with `FetchContent`.

For this NuttX workspace, the dependencies are pinned as submodules:

```text
executorch/third-party/CMSIS-NN
executorch/third-party/CMSIS_5
```

`build.sh` prefers those local paths and passes them to CMake as:

```text
CMSIS_NN_LOCAL_PATH=executorch/third-party/CMSIS-NN
CMSIS_PATH=executorch/third-party/CMSIS_5
```

This avoids network fetches during configure and keeps the Cortex-M build
reproducible. You can override either location:

```sh
CMSIS_NN_LOCAL_PATH=/path/to/CMSIS-NN \
CMSIS_PATH=/path/to/CMSIS_5 \
./build.sh executorch
```

## Python Environment

ExecuTorch currently requires Python `>=3.10` and `<3.14` for this build path.
The wrapper chooses Python in this order:

1. `PYTHON_EXECUTABLE`
2. The active `VIRTUAL_ENV`
3. `.venv/bin/python` at the workspace root
4. `python3`

It also checks for Python modules needed by the ExecuTorch build, including
`yaml` and `torchgen`.

One workable setup is:

```sh
uv python install 3.13
uv pin 3.13
uv venv
source .venv/bin/activate
uv pip install pyyaml executorch
cd executorch
python install_requirements.py
cd ..
```

## Toolchain

The toolchain file prefers the official Arm GNU Toolchain. On macOS it looks
for the toolchain under `/Applications/ArmGNUToolchain/...`.

Override it with:

```sh
export ARM_GNU_TOOLCHAIN_ROOT=/path/to/arm-none-eabi
```

This matters because some Homebrew `arm-none-eabi-gcc` builds are configured
without the expected bare-metal headers. Symptoms include:

```text
fatal error: stdint.h: No such file or directory
fatal error: stdlib.h: No such file or directory
```

If you switch toolchains, use a fresh CMake build directory or remove the old
cache.

## CMake Options Used By build.sh

The wrapper configures ExecuTorch roughly like this:

```sh
cmake --preset arm-baremetal -B cmake-out-nuttx-baremetal-armgnu \
  -DCMAKE_TOOLCHAIN_FILE=cmake/toolchain-nuttx-oneboard.cmake \
  -DCMAKE_BUILD_TYPE=Release \
  -DEXECUTORCH_OPTIMIZE_SIZE=ON \
  -DEXECUTORCH_ENABLE_LOGGING=OFF \
  -DEXECUTORCH_PAL_DEFAULT=minimal \
  -DEXECUTORCH_BUILD_ARM_BAREMETAL=ON \
  -DEXECUTORCH_BUILD_CORTEX_M=ON \
  -DEXECUTORCH_BUILD_XNNPACK=OFF \
  -DEXECUTORCH_BUILD_CPUINFO=OFF \
  -DEXECUTORCH_BUILD_PTHREADPOOL=OFF \
  -DEXECUTORCH_BUILD_EXECUTOR_RUNNER=OFF \
  -DEXECUTORCH_BUILD_EXTENSION_DATA_LOADER=OFF \
  -DEXECUTORCH_BUILD_EXTENSION_FLAT_TENSOR=OFF \
  -DEXECUTORCH_BUILD_EXTENSION_MODULE=OFF \
  -DEXECUTORCH_BUILD_EXTENSION_NAMED_DATA_MAP=OFF \
  -DEXECUTORCH_BUILD_EXTENSION_TENSOR=OFF \
  -DEXECUTORCH_BUILD_EXTENSION_LLM=OFF \
  -DEXECUTORCH_BUILD_EXTENSION_LLM_RUNNER=OFF \
  -DFLATCC_ALLOW_WERROR=OFF
```

The exact command in `build.sh` also passes Python and CMSIS paths.

## Why Host Components Are Disabled

The NuttX target needs the runtime and selected kernels, not the host runner
stack. Leaving host pieces enabled can pull in dependencies such as XNNPACK,
cpuinfo, pthreadpool, gflags, or LLM support.

Those dependencies can fail in a bare-metal/NuttX cross build with errors such
as:

```text
sched_yield
pthread_once_t
pthread_mutex_t
pthread_cond_t
Do not know how to define a 32-bit integer quantity on your system!
```

For this target, the fix is to explicitly disable the host-side components and
enable only the bare-metal Cortex-M path.

## flatcc Warnings As Errors

On macOS, `flatcc` may fail because upstream CMake settings promote warnings to
errors. Examples include:

```text
implicit-int-conversion-on-negation
unterminated-string-initialization
```

The build passes:

```text
FLATCC_ALLOW_WERROR=OFF
```

The local ExecuTorch third-party CMake adjustments also keep `flatcc` from
failing the whole build on these warnings.

## CMSIS-NN Include Export Issue

When CMSIS-NN is used from a local checkout, its CMake target can expose
source-tree include paths through `INTERFACE_INCLUDE_DIRECTORIES`. Parent
ExecuTorch export checks can reject that with an error like:

```text
Target "cmsis-nn" INTERFACE_INCLUDE_DIRECTORIES property contains path ...
which is prefixed in the source directory
```

The Cortex-M CMake file moves CMSIS-NN interface include directories to
build-time usage:

```cmake
executorch_move_interface_include_directories_to_build_time_only(cmsis-nn)
```

## Staged Libraries

After `cmake --build`, `build.sh` searches the ExecuTorch build tree and stages
the produced static libraries into:

```text
apps/examples/executorch_sine/lib
```

The staged set includes:

```text
libexecutorch.a
libexecutorch_core.a
libextension_runner_util.a
libportable_ops_lib.a
libportable_kernels.a
libkernels_util_all_deps.a
libquantized_ops_lib.a
libquantized_kernels.a
libcortex_m_ops_lib.a
libcortex_m_kernels.a
libcmsis-nn.a
libflatcc.a
libflatccrt.a
```

`libexecutorch_delegate_ethos_u.a` is also staged when produced, but the XIAO
nRF52840 Sense does not have Ethos-U hardware and the corresponding app config
normally remains disabled.

## App-Side Link Integration

The ExecuTorch link settings are now app-local to the sine example:

```text
apps/examples/executorch_sine/Kconfig
apps/examples/executorch_sine/Make.defs
apps/examples/executorch_sine/Makefile
```

`apps/mlearning/executorch` is no longer the owner of this sample's ExecuTorch
build integration. The example directory owns:

- ExecuTorch include paths.
- The library search path.
- The library list.
- The library existence checks.
- The `EXECUTORCH_LINK_CORTEX_M`, `EXECUTORCH_LINK_QUANTIZED`, and
  `EXECUTORCH_LINK_ETHOS_U` options.

## Staging A PTE Model

Build only libraries:

```sh
./build.sh executorch
```

Build libraries and stage a model:

```sh
./build.sh executorch path/to/model.pte
```

When a model is provided, the wrapper:

1. Copies the `.pte` into `apps/examples/executorch_sine/`.
2. Regenerates `apps/examples/executorch_sine/sine_wave_portable_pte.h`.
3. Uses the symbol `executorch_export_sine_wave_portable_pte` by default.

You can override the output paths and symbol:

```sh
EXECUTORCH_PTE_DEST_DIR=apps/examples/my_app \
EXECUTORCH_PTE_HEADER_OUT=apps/examples/my_app/model_pte.h \
EXECUTORCH_PTE_SYMBOL=my_model_pte \
./build.sh executorch /anywhere/model.pte
```

Relative paths are resolved from the workspace root.

## Building NuttX And UF2

After the ExecuTorch libraries have been staged:

```sh
./build.sh nuttx
./build.sh uf2
```

The UF2 image is written to:

```text
nuttx.uf2
```

At the NuttShell prompt, run:

```sh
nsh> executorch_sine
```

## Common Failure Modes

### CMake Still Uses Old Options

CMake cache entries are sticky. If you change the toolchain, CMSIS paths, or
host/bare-metal options, use a fresh build directory or remove the old cache.

The current wrapper uses:

```text
executorch/cmake-out-nuttx-baremetal-armgnu
```

### CMSIS-NN Tries To Download

Make sure submodules are initialized:

```sh
git submodule update --init --recursive --jobs 4
```

Then confirm:

```text
executorch/third-party/CMSIS-NN
executorch/third-party/CMSIS_5
```

exist before running `./build.sh executorch`.

### NuttX Build Cannot Find C++ Headers

The app uses C++17 and ExecuTorch headers. Make sure the NuttX config enables
the C++ toolchain support used by this workspace, including the toolchain C++
runtime selections in `defconfig`.

### Linker Cannot Find ExecuTorch Libraries

Run:

```sh
./build.sh executorch
```

before:

```sh
./build.sh nuttx
```

The NuttX app build expects the staged `.a` files in
`apps/examples/executorch_sine/lib`.

## Summary

This build is intentionally narrow: it builds just enough ExecuTorch for the
NuttX Cortex-M4 sine example, uses local CMSIS submodules for reproducibility,
and stages all runtime libraries directly into the example app directory.

If future work adds host runners, other backends, or a different app layout,
the disabled CMake options and app-local link ownership should be reviewed.

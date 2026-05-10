# XIAO nRF52840 Sense NuttX + ExecuTorch Workspace

This workspace brings together NuttX, NuttX apps, ExecuTorch, and UF2 tooling
for running a small ExecuTorch sine-wave example on the Seeed Studio XIAO
nRF52840 Sense. It also contains board support for the onboard IMU so NuttX can
expose the accelerometer as `/dev/accel0`.

## Repository Layout

- `nuttx/`: NuttX kernel tree with XIAO nRF52840 Sense board changes.
- `apps/`: NuttX apps tree with the accelerometer and ExecuTorch examples.
- `executorch/`: ExecuTorch tree with Cortex-M/NuttX build adjustments.
- `uf2/`: UF2 conversion tooling.
- `build.sh`: Convenience wrapper for ExecuTorch, NuttX, and UF2 builds.
- `defconfig`: Working NuttX configuration for this workspace.

## What Was Added

### XIAO Accelerometer Support

The XIAO nRF52840 Sense onboard IMU is an LSM6DS3TR-C connected to the internal
I2C0 bus. The NuttX board support was adjusted so the sensor can be powered,
probed, and registered at boot.

The important pieces are:

- Board pin definitions for the internal IMU I2C bus and IMU power enable pin.
- Board bringup code that powers the IMU, initializes I2C0, checks `WHO_AM_I`,
  and registers the sensor.
- LSM6DSL driver fixes so the accelerometer data registers and configuration
  paths are used correctly.
- An `accel` example app that opens `/dev/accel0`, starts the sensor, reads raw
  XYZ samples, and stops the sensor.

For the deeper driver walkthrough, see `docs/SENSOR_DRIVER_DESIGN.md`.

### ExecuTorch on Cortex-M4/NuttX

The ExecuTorch build was adapted for a NuttX/Cortex-M4 target:

- Uses ExecuTorch's `arm-baremetal` preset with a NuttX-oriented Arm GNU
  toolchain file.
- Enables the Cortex-M backend and CMSIS-NN kernels.
- Disables host-only pieces such as XNNPACK, cpuinfo, pthreadpool, gflags-based
  runners, and LLM extensions.
- Uses local `CMSIS-NN` and `CMSIS_5` checkouts from `executorch/third-party`.
  These are tracked as git submodules.
- Stages generated static libraries into `apps/examples/executorch_sine/lib`.
- Optionally copies a `.pte` model into the app and regenerates the embedded
  model header.

More detailed build notes are in `docs/EXECUTORCH_BUILD.md`.

## Prerequisites

Install the host tools you normally use for NuttX development, plus:

- Arm GNU Toolchain for `arm-none-eabi`.
- CMake and Ninja or Make.
- Python `>=3.10` and `<3.14`.
- `uv`, if you want to use the Python setup commands below.

The ExecuTorch toolchain file prefers the official Arm GNU Toolchain under
`/Applications/ArmGNUToolchain/...` on macOS. You can override it with:

```sh
export ARM_GNU_TOOLCHAIN_ROOT=/path/to/arm-none-eabi
```

## Initialize

Clone this repository with submodules, or initialize them after cloning:

```sh
git submodule sync --recursive
git submodule update --init --recursive --jobs 4
```

Configure NuttX for the XIAO nRF52840 USB NSH setup and apply this workspace's
saved configuration:

```sh
cd nuttx
./tools/configure.sh xiao-nrf52840:usbnsh
cp ../defconfig .config
make olddefconfig
cd ..
```

Prepare a Python environment for ExecuTorch:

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

## Build

Build ExecuTorch first. This builds the Cortex-M runtime libraries and stages
them under `apps/examples/executorch_sine/lib`.

```sh
./build.sh executorch
```

To stage a model at the same time, pass a `.pte` file:

```sh
./build.sh executorch path/to/model.pte
```

That command copies the model into `apps/examples/executorch_sine/` and
regenerates `apps/examples/executorch_sine/sine_wave_portable_pte.h`.

Then build NuttX:

```sh
./build.sh nuttx
```

The checked-in `defconfig` is focused on the ExecuTorch sine example. To also
build and run the accelerometer sample, enable the board sensor path and app in
`nuttx/.config`:

```text
CONFIG_I2C=y
CONFIG_NRF52_I2C0_MASTER=y
CONFIG_SENSORS_LSM6DSL=y
CONFIG_EXAMPLES_XIAO_ACCEL=y
```

Create a UF2 image:

```sh
./build.sh uf2
```

The UF2 output is written to:

```text
nuttx.uf2
```

## Flash And Run

Put the XIAO nRF52840 Sense into UF2 bootloader mode, usually by double-tapping
reset, then copy `nuttx.uf2` to the mounted UF2 volume.

Open the USB serial console. On macOS this is usually something like:

```sh
screen /dev/tty.usbmodem* 115200
```

At the NuttShell prompt, try the accelerometer example if it was enabled:

```sh
nsh> accel
```

Run the ExecuTorch sine example:

```sh
nsh> executorch_sine
```

## build.sh Commands

```sh
./build.sh help
./build.sh executorch [model.pte]
./build.sh nuttx
./build.sh uf2
```

Useful environment variables:

- `PYTHON_EXECUTABLE`: Python interpreter used for the ExecuTorch build.
- `CMSIS_NN_LOCAL_PATH`: Override the CMSIS-NN checkout path.
- `CMSIS_PATH`: Override the CMSIS_5 checkout path.
- `EXECUTORCH_PTE`: Model path used when no `.pte` argument is passed.
- `EXECUTORCH_PTE_DEST_DIR`: Destination directory for the copied model.
- `EXECUTORCH_PTE_HEADER_OUT`: Generated embedded model header path.
- `EXECUTORCH_PTE_SYMBOL`: C symbol name for the generated model array.

Example:

```sh
EXECUTORCH_PTE_SYMBOL=my_model_pte \
EXECUTORCH_PTE_HEADER_OUT=apps/examples/executorch_sine/my_model_pte.h \
./build.sh executorch /tmp/my_model.pte
```

## Updating Submodules

To update all submodules to the commits recorded by this repository:

```sh
git submodule update --init --recursive --jobs 4
```

To intentionally move submodules to newer upstream commits:

```sh
git submodule update --remote --recursive
```

After moving submodules, review and commit the changed gitlinks intentionally.

## Notes

- `CMSIS-NN` and `CMSIS_5` live under `executorch/third-party` as submodules so
  the Cortex-M build does not depend on CMake fetching them from the network.
- The ExecuTorch static libraries are app-local for this sample:
  `apps/examples/executorch_sine/lib`.
- If CMake behaves as if old options are still enabled, remove or change the
  ExecuTorch build directory. The wrapper currently uses
  `executorch/cmake-out-nuttx-baremetal-armgnu`.
- If `/dev/accel0` is missing at runtime, check that `CONFIG_SENSORS_LSM6DSL`
  is enabled and that board bringup ran successfully.

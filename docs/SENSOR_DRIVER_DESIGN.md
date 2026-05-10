# XIAO nRF52840 Sense IMU Driver Design

This note explains how the onboard accelerometer support for the Seeed Studio
XIAO nRF52840 Sense is wired into NuttX. It is written as a map of the layers
involved, not just as a list of edited files.

The goal is to expose the onboard `LSM6DS3TR-C` IMU as a normal NuttX character
device:

```c
fd = open("/dev/accel0", O_RDONLY);
ioctl(fd, SNIOC_START, 0);
read(fd, xyz, sizeof(xyz));
```

The important NuttX idea is that the application only opens `/dev/accel0`, but
that device node must first be registered by board bringup code.

## Overview

```mermaid
flowchart TD
  A[xiao_accel_main.c] -->|open /dev/accel0| B[accelerometer device node]
  B --> C[register_driver in lsm6dsl.c]
  C --> D[lsm6dsl_sensor_register]
  D --> E[nrf52_lsm6ds3_initialize]
  E --> F[nrf52_bringup]
  F --> G[NSH board init]
  E --> H[nrf52_i2cbus_initialize 0]
  H --> I[I2C0 pins from board.h]
```

In plain terms:

1. The app opens `/dev/accel0`.
2. `/dev/accel0` does not exist automatically.
3. Board bringup powers and probes the IMU.
4. The board-specific IMU init code registers the LSM6DSL sensor driver.
5. NuttX VFS routes `read()` and `ioctl()` to the driver's file operations.

## Layer 1: Board Pin Definitions

Files:

- `nuttx/boards/arm/nrf52/xiao-nrf52840/include/board.h`
- `nuttx/boards/arm/nrf52/xiao-nrf52840/src/xiao-nrf52840.h`

The XIAO nRF52840 Sense onboard IMU is not connected to the external D4/D5 I2C
pins. It is wired to the internal I2C0 bus, and it also needs an IMU power
enable GPIO.

The relevant board mapping is:

```c
#define BOARD_I2C0_SDA_PIN  (GPIO_INPUT  | GPIO_PORT0 | GPIO_PIN(7))
#define BOARD_I2C0_SCL_PIN  (GPIO_OUTPUT | GPIO_PORT0 | GPIO_PIN(27))

#define BOARD_I2C1_SDA_PIN  (GPIO_INPUT  | GPIO_PORT0 | GPIO_PIN(4))
#define BOARD_I2C1_SCL_PIN  (GPIO_OUTPUT | GPIO_PORT0 | GPIO_PIN(5))

#define BOARD_IMU_PWR_PIN   (GPIO_OUTPUT | GPIO_VALUE_ONE | GPIO_DRIVE_S0H1 | \
                             GPIO_PORT1 | GPIO_PIN(8))
```

Meaning:

- `I2C0` is used for the onboard IMU.
- `I2C1` remains available on the external D4/D5 pins.
- `P1.08` enables power to the IMU.

If I2C0 points at the external pins instead, the board cannot talk to the IMU
and `/dev/accel0` never appears.

## Layer 2: Board Bringup

Files:

- `nuttx/boards/arm/nrf52/xiao-nrf52840/src/nrf52_bringup.c`
- `nuttx/boards/arm/nrf52/xiao-nrf52840/src/nrf52_lsm6ds3.c`
- `nuttx/boards/arm/nrf52/xiao-nrf52840/src/Make.defs`
- `nuttx/boards/arm/nrf52/xiao-nrf52840/src/CMakeLists.txt`

The board bringup layer decides which board devices are initialized at boot.
The IMU path is guarded by `CONFIG_SENSORS_LSM6DSL`:

```c
#ifdef CONFIG_SENSORS_LSM6DSL
  ret = nrf52_lsm6ds3_initialize();
#endif
```

The board source file must also be included by the build:

```make
ifeq ($(CONFIG_SENSORS_LSM6DSL), y)
  CSRCS += nrf52_lsm6ds3.c
endif
```

`nrf52_lsm6ds3_initialize()` performs the XIAO-specific setup:

1. Configure and enable the IMU power pin.
2. Initialize I2C0.
3. Read `WHO_AM_I` from the IMU at address `0x6a`.
4. Register `/dev/accel0` through `lsm6dsl_sensor_register()`.

Skeleton:

```c
nrf52_gpio_config(BOARD_IMU_PWR_PIN);
nrf52_gpio_write(BOARD_IMU_PWR_PIN, true);
usleep(10000);

i2c = nrf52_i2cbus_initialize(0);

ret = nrf52_lsm6ds3_readreg(i2c, 0x6a, LSM6DSL_WHO_AM_I, &regval);

ret = lsm6dsl_sensor_register("/dev/accel0", i2c, 0x6a);
```

## Layer 3: LSM6DSL Sensor Driver

Files:

- `nuttx/drivers/sensors/lsm6dsl.c`
- `nuttx/include/nuttx/sensors/lsm6dsl.h`

The XIAO board code reuses NuttX's LSM6DSL sensor driver. The driver registers a
character device and provides the file operation hooks used by VFS:

```c
static const struct file_operations g_fops =
{
  NULL,            /* open */
  NULL,            /* close */
  lsm6dsl_read,    /* read */
  lsm6dsl_write,   /* write */
  NULL,            /* seek */
  lsm6dsl_ioctl,   /* ioctl */
};
```

The registration path starts from:

```c
return lsm6dsl_register(devpath, i2c, addr, &g_lsm6dsl_sensor_ops,
                        LSM6DSL_OUTX_L_XL, sensor_data);
```

Then `lsm6dsl_register()` calls:

```c
ret = register_driver(devpath, &g_fops, 0666, priv);
```

That is the moment `/dev/accel0` becomes visible.

## `read()` Path

`read(fd, xyz, sizeof(xyz))` reaches `lsm6dsl_read()`. The driver uses
`priv->datareg` as the first output register, reads X/Y/Z low and high bytes,
builds signed 16-bit raw samples, and copies them into the user buffer.

One important driver fix was to pass the actual output register address
(`LSM6DSL_OUTX_L_XL`) as `datareg`, not a shift value. If `datareg` is wrong,
`read()` reads from the wrong register range.

## `ioctl()` Path

`ioctl()` reaches `lsm6dsl_ioctl()`, which dispatches sensor commands through
the driver's operation table:

```c
case SNIOC_START:
  ret = priv->ops->start(priv);
  break;

case SNIOC_STOP:
  ret = priv->ops->stop(priv);
  break;
```

The operation table is:

```c
static const struct lsm6dsl_ops_s g_lsm6dsl_sensor_ops =
{
  lsm6dsl_sensor_config,
  lsm6dsl_sensor_start,
  lsm6dsl_sensor_stop,
  lsm6dsl_sensor_read,
  lsm6dsl_selftest
};
```

So the public POSIX-like interface (`open`, `read`, `ioctl`) stays separate from
the sensor-specific implementation.

## Layer 4: Example App

Files:

- `apps/examples/xiao_accel/xiao_accel_main.c`
- `apps/examples/xiao_accel/Kconfig`
- `apps/examples/xiao_accel/Makefile`
- `apps/examples/Make.defs`

The app is built as the `accel` command when `CONFIG_EXAMPLES_XIAO_ACCEL=y`.
It does the simplest useful end-to-end test:

1. Open `/dev/accel0`.
2. Start the sensor with `SNIOC_START`.
3. Read 20 raw XYZ samples.
4. Print raw values and approximate mg values.
5. Stop the sensor with `SNIOC_STOP`.

This is intentionally plain: it demonstrates that NuttX sensors can be used
through normal file APIs rather than a special board-only API.

## Runtime Flow

```mermaid
sequenceDiagram
  participant Boot as boot
  participant NSH as NSH init
  participant Bringup as nrf52_bringup
  participant BoardIMU as nrf52_lsm6ds3_initialize
  participant Driver as lsm6dsl_sensor_register
  participant App as accel app

  Boot->>NSH: OS boot completes
  NSH->>Bringup: boardctl BOARDIOC_INIT
  Bringup->>BoardIMU: initialize IMU
  BoardIMU->>BoardIMU: enable power and I2C0
  BoardIMU->>BoardIMU: read WHO_AM_I
  BoardIMU->>Driver: register /dev/accel0
  App->>Driver: open/read/ioctl via VFS
```

## Required Configuration

The checked-in default configuration is currently focused on the ExecuTorch
sine example. To build the accelerometer sample as well, enable:

```text
CONFIG_I2C=y
CONFIG_NRF52_I2C0_MASTER=y
CONFIG_SENSORS_LSM6DSL=y
CONFIG_EXAMPLES_XIAO_ACCEL=y
```

Then rebuild NuttX and run:

```sh
nsh> accel
```

## Troubleshooting

### `open /dev/accel0: Error 2`

This usually means the device was never registered. Check:

- `CONFIG_I2C=y`
- `CONFIG_NRF52_I2C0_MASTER=y`
- `CONFIG_SENSORS_LSM6DSL=y`
- `nrf52_lsm6ds3.c` is included in the board build.
- The IMU power pin is enabled.
- I2C0 uses the internal IMU pins.
- `WHO_AM_I` succeeds at address `0x6a`.

### `read()` or `ioctl()` Fails

Check:

- `g_fops` points at `lsm6dsl_read` and `lsm6dsl_ioctl`.
- `lsm6dsl_ioctl()` dispatches the command you are using.
- `lsm6dsl_sensor_start()` successfully configures the sensor.
- `priv->datareg` is the real output register address.

### Syslog Is Missing

For a USB CDC console setup, use `CONFIG_SYSLOG_CDCACM=y` and avoid leaving a
conflicting default syslog backend enabled.

## Summary

Adding this driver support required connecting several NuttX layers:

1. Board pin definitions for the IMU bus and power pin.
2. Board bringup that powers and probes the IMU.
3. Sensor driver registration that creates `/dev/accel0`.
4. VFS file operations that connect `read()` and `ioctl()` to the driver.
5. An apps-side command that exercises the device from userspace.

That same pattern is reusable for other I2C sensors on NuttX.

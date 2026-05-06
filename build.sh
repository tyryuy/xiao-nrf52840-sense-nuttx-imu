#!/bin/zsh

OPT=$1

case "$OPT" in
  nuttx)
    cd nuttx && make V=1
    ;;
  uf2)
    python3 uf2/utils/uf2conv.py -c -f 0xADA52840 -i nuttx/nuttx.hex -o nuttx.uf2
    ;;
  executorch|excutorch)
    cd executorch
    BUILD_DIR=cmake-out-nuttx-baremetal-armgnu
    PYTHON_BIN="python3"
    if [ -n "${PYTHON_EXECUTABLE:-}" ]; then
      PYTHON_BIN="${PYTHON_EXECUTABLE}"
    elif [ -n "${VIRTUAL_ENV:-}" ] && [ -x "${VIRTUAL_ENV}/bin/python" ]; then
      PYTHON_BIN="${VIRTUAL_ENV}/bin/python"
    elif [ -x "${PWD}/../.venv/bin/python" ]; then
      source "${PWD}/../.venv/bin/activate"
      PYTHON_BIN="${PWD}/../.venv/bin/python"
    fi
    PYTHON_BIN="$("${PYTHON_BIN}" -c 'import sys; print(sys.executable)')"

    "${PYTHON_BIN}" -c 'import sys; sys.exit(0 if (3, 10) <= sys.version_info[:2] < (3, 14) else 1)' || {
      echo "ExecuTorch requires Python >=3.10 and <3.14."
      echo "Selected Python is: ${PYTHON_BIN}"
      "${PYTHON_BIN}" --version
      exit 1
    }

    "${PYTHON_BIN}" -c 'import importlib.util, sys; missing = [m for m in ("yaml", "torchgen") if importlib.util.find_spec(m) is None]; print("Missing Python modules for ExecuTorch build: " + ", ".join(missing), file=sys.stderr) if missing else None; sys.exit(1 if missing else 0)' || {
      echo "Install ExecuTorch build requirements into this environment, for example:"
      echo "  (cd executorch && ${PYTHON_BIN} install_requirements.py)"
      exit 1
    }

    CMSIS_NN_DIR=${CMSIS_NN_LOCAL_PATH:-${PWD}/third-party/CMSIS-NN}
    CMSIS_NN_ARG=()
    CMSIS_CORE_DIR=${CMSIS_PATH:-${PWD}/third-party/CMSIS_5}
    CMSIS_CORE_ARG=()
    if [ -d "${CMSIS_NN_DIR}" ]; then
      CMSIS_NN_ARG=(-DCMSIS_NN_LOCAL_PATH="${CMSIS_NN_DIR}")
    fi
    if [ -d "${CMSIS_CORE_DIR}" ]; then
      CMSIS_CORE_ARG=(-DCMSIS_PATH="${CMSIS_CORE_DIR}")
    fi

    echo "Using Python: ${PYTHON_BIN}"

    cmake --preset arm-baremetal -B "${BUILD_DIR}" \
      -DCMAKE_TOOLCHAIN_FILE=cmake/toolchain-nuttx-oneboard.cmake \
      -DPYTHON_EXECUTABLE="${PYTHON_BIN}" \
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
      -DFLATCC_ALLOW_WERROR=OFF \
      "${CMSIS_NN_ARG[@]}" \
      "${CMSIS_CORE_ARG[@]}"
    
    cmake --build "${BUILD_DIR}" -j
    ;;
  *)
    echo "Usage: $0 {nuttx|uf2|executorch}"
    exit 1
    ;;
esac

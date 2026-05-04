#!/bin/zsh

OPT=$1

case "$OPT" in
  nuttx)
    cd nuttx && make V=1
    ;;
  uf2)
    python3 uf2/utils/uf2conv.py -c -f 0xADA52840 -i nuttx/nuttx.hex -o nuttx.uf2
    ;;
  *)
    echo "Usage: $0 {nuttx|uf2}"
    exit 1
    ;;
esac

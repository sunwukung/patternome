#!/bin/sh
# Build spectrum.c if needed, then run it. Started by spectrum.lua.
# The built program is kept with the mod's settings, not in this folder.
here=$(dirname "$0")
dir=${PF_BUILD_DIR:-$HOME/dust/data/patternflow}
state=/tmp/patternflow-spectrum.state
bin=$dir/pfspectrum
mkdir -p "$dir"
# compare contents, not dates: copying and git can both leave old dates
sum=$(cksum < "$here/spectrum.c")
if [ ! -x "$bin" ] || [ "$sum" != "$(cat "$bin.sum" 2>/dev/null)" ]; then
  echo "building the spectrum analyser"
  echo "building..." > "$state"
  if nice -n 15 gcc -std=gnu11 -O2 -ffast-math -o "$bin.$$" "$here/spectrum.c" -ljack -lm; then
    mv "$bin.$$" "$bin" && echo "$sum" > "$bin.sum"
  else
    rm -f "$bin.$$"
    echo "build failed" | tee "$state"
    exit 1
  fi
fi
exec nice -n 5 "$bin"

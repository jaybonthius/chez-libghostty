#!/bin/sh
# usage: leave-system-names.sh ARCHIVE SDK
# Zig's archive for Apple's systems defines names that libSystem has too, memset
# and the stack protector's guard among them. Hidden ones bind every use in a
# program linked with the archive all the same, so they are made local, and the
# program takes libSystem's. Fails if the archive still defines one.
set -eu
export LC_ALL=C
archive=$1
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"

sdk=$(xcrun --sdk "$2" --show-sdk-path)
grep -ohE '[A-Za-z0-9_$]+' "$sdk/usr/lib/libSystem.tbd" | grep '^_' | sort -u > system

globals() { nm -g "$1" | awk 'NF == 3 && $2 ~ /^[A-TV-Z]$/ {print $3}' | sort -u; }

for object in libghostty-vt-static_zcu.o compiler_rt.o; do
  ar x "$archive" $object
  chmod 644 $object
  globals $object | comm -23 - system > keep
  nmedit -s keep $object
  ar r "$archive" $object
done
ranlib "$archive"

globals "$archive" > defined
grep -qx _ghostty_terminal_new defined || { echo "$archive: its names cannot be read" >&2; exit 1; }
comm -12 defined system > left
[ ! -s left ] || { echo "$archive defines names that libSystem has:" >&2; cat left >&2; exit 1; }

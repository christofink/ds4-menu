#!/bin/sh
# Example launcher for setups 3 and 4 in docs/sandboxing.md: starts ds4-server
# as a separate user, inside the sandbox profile.
#
# Copy it to /opt/ds4/run-server.sh and edit the paths and the model list.
# It must be owned by YOU and not writable by the ds4runner user, so the
# sandboxed side can't change its own rules.
#
# It takes no arguments on purpose. Whoever may run it through sudo can then
# only start what is written here: the address, port and options are fixed,
# and the model comes from a short list.
set -eu

RUN_AS=ds4runner
ENGINE=/opt/ds4/engine          # holds ds4-server and its metal/ folder
MODELS=/opt/ds4/models
PROFILE=/opt/ds4/ds4-server.sb
SELECTED=/opt/ds4/SELECTED      # written by the menu app ("selectionFile")

if [ "$(/usr/bin/id -un)" != "$RUN_AS" ]; then
    echo "Run this as $RUN_AS: sudo -H -u $RUN_AS $0" >&2
    exit 1
fi
if [ $# -ne 0 ]; then
    echo "Usage: $0 (no arguments)" >&2
    exit 1
fi

# ds4 reads its GPU (Metal) code from ./metal, relative to where it starts.
cd "$ENGINE"

# The choice is matched against this list and never used as a path, so
# whatever the file holds, only a model named here can be loaded.
case "$(/usr/bin/head -n 1 "$SELECTED" 2>/dev/null || true)" in
    Qwen3.8-Flash-Next-Q4.gguf) MODEL=$MODELS/Qwen3.8-Flash-Next-Q4.gguf ;;
    *)                          MODEL=$MODELS/GLM-5.3-Flash-Q2.gguf ;;
esac

# env -i: start with an empty environment, so no API keys or tokens come
# along and no DS4_* variable can switch on debug output to disk.
# < /dev/null: the server gets no terminal to read from.
# No --kv-disk-dir and no --trace: those are what write prompts to disk.
exec /usr/bin/env -i \
    HOME="$HOME" USER="$USER" LOGNAME="$USER" \
    PATH=/usr/bin:/bin:/usr/sbin:/sbin \
    /usr/bin/sandbox-exec -f "$PROFILE" -D DS4_DIR="$ENGINE" -D MODEL_DIR="$MODELS" \
        "$ENGINE/ds4-server" -m "$MODEL" --host 127.0.0.1 --port 8000 < /dev/null

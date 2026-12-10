#!/bin/sh
# sh tests/run.sh           build and run the checks in tests/main.swift
# sh tests/run.sh terminal  check the pseudo-terminal code against real terminals
# sh tests/run.sh terminal sudo   the same, plus the sudo sign-in step (sudo will ask you to sign in)
# sh tests/run.sh configs   write configs for the stand-in servers into build/
#
# Needs only Apple's command line tools.
set -eu
cd "$(dirname "$0")/.."
root=$(pwd)

if [ "${1:-}" = configs ]; then
    mkdir -p build
    # externalMatch and externalStop point at the stand-in too, so "a server
    # started elsewhere" can be tried by running fake-server.sh in Terminal.
    write_config() {
        cat > "build/$1.json" <<EOF
{
  "externalMatch": "tests/fake-server\\\\.sh",
  "externalStop": ["/usr/bin/pkill", "-INT", "-f", "tests/fake-server\\\\.sh"],
  "models": [
    { "name": "Fake A", "command": ["/bin/sh", "$root/tests/$2"] },
    { "name": "Fake B", "command": ["/bin/sh", "$root/tests/$2"] }
  ]
}
EOF
    }
    write_config fake fake-server.sh
    write_config fake-prompt fake-prompt.sh
    echo "Wrote build/fake.json and build/fake-prompt.json. Try them with:"
    echo "  build/Ds4Menu.app/Contents/MacOS/Ds4Menu --config build/fake.json"
    echo "  build/Ds4Menu.app/Contents/MacOS/Ds4Menu --config build/fake-prompt.json"
    exit 0
fi

tmp="${TMPDIR:-/tmp}"

if [ "${1:-}" = terminal ]; then
    swiftc -module-cache-path "$tmp/ds4-menu-mc" -o "$tmp/ds4-menu-terminal-tests" \
        tests/terminal/main.swift src/Terminal.swift src/Lines.swift src/Config.swift
    exec "$tmp/ds4-menu-terminal-tests" "$root" "${2:-}"
fi

swiftc -module-cache-path "$tmp/ds4-menu-mc" -o "$tmp/ds4-menu-tests" \
    tests/main.swift src/Config.swift src/Lines.swift src/Monitor.swift
"$tmp/ds4-menu-tests" "$root"

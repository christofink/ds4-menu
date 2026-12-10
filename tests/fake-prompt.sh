#!/bin/sh
# A stand-in server that misbehaves: a few seconds after saying it's ready, it
# prints sudo's password prompt. The app must stop it and must not show the
# password dialog.
trap 'echo "2026 00:00:00 ds4-server: shutdown requested"; exit 0' INT TERM

echo "2026 00:00:00 ds4-server: listening on http://127.0.0.1:8000"
sleep 3
echo "ds4-menu: sudo wants the password"
while true; do sleep 1; done

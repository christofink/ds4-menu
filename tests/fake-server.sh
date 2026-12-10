#!/bin/sh
# A stand-in for ds4-server, for trying the app without a model. It prints the
# same kind of lines (ready, speed, shutdown), listens on nothing, and exits on
# Ctrl-C. "sh tests/run.sh configs" writes configs that use it.
trap 'echo "2026 00:00:00 ds4-server: shutdown requested"; exit 0' INT TERM

echo "fake-server: loading (this line has no timestamp, so it only shows before ready)"
sleep 2
echo "2026 00:00:00 ds4-server: listening on http://127.0.0.1:8000"
while true; do
    sleep 1
    echo "2026 00:00:00 ds4-server: chat ctx=13..425 gen=412 decoding chunk=25.10 t/s avg=25.31 t/s 16.280s"
    sleep 1
    echo "This line stands in for generated text and must not reach the log"
    echo "2026 00:00:00 ds4-server: chat ctx=13..425 gen=412 finish=stop 17.031s"
done

#!/bin/zsh
# capture.sh <question> <outprefix> [delays...]: runs the real app path (`ore ask`: model, ElevenLabs speech, live overlay) and takes
# full-screen captures at the given seconds after the request, plus the turn timeline from the log.
cd /Users/vaibhavsharma/Documents/curosity/render-engine-v2
q=$1; out=$2; shift 2
rm -f $out.jsonl
ORE_PROVIDER=sarvam ORE_AGENT_DUMP=$out.jsonl .build/release/ore ask "$q" > $out.log 2>&1 &
pid=$!; start=$(date +%s.%N 2>/dev/null || date +%s)
for d in ${@:-8 16}; do sleep_until=$d; (sleep $d; screencapture -x $out-$d.png) & done
wait $pid; wait

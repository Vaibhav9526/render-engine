#!/bin/zsh
# usage: run.sh <outdir> [first] [last]: asks Sarvam each query in queries.txt, renders 4 frames, tiles them.
cd /Users/vaibhavsharma/Documents/curosity/render-engine-v2
out=$1; mkdir -p $out
first=${2:-1}; last=${3:-25}
for n in $(seq $first $last); do
  q=$(sed -n "${n}p" ${ORE_QUERIES:-Samples/regress/queries.txt})
  id=$(printf "%02d" $n)
  rm -f $out/$id.jsonl
  ORE_PROVIDER=sarvam ORE_AGENT_DUMP=$out/$id.jsonl timeout 150 .build/release/ore ask "$q" > $out/$id.log 2>&1
  frames=()
  for t in ${=ORE_TIMES:-2 6 12 20}; do
    ORE_FRAMELESS=1 .build/release/ore snapshot-agent $out/$id.jsonl $t $out/$id-$t.png "#1c1c1e" > /dev/null 2>&1
    frames+=($out/$id-$t.png)
  done
  /tmp/ore-tile $out/$id.png $frames
  echo "$id done: $q"
done

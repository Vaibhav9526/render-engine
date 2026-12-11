#!/bin/zsh
# matrix.sh <outdir>: models x thinking x questions, single scene call; writes <outdir>/<model>-<level>-<n>.{jsonl,txt,png}
cd /Users/vaibhavsharma/Documents/curosity/render-engine-v2
out=$1; mkdir -p $out
qs=("Show me the Colosseum in 3D and explain how it was built" "Draw an octopus in 3D" "Show me a desk lamp in 3D and how it is built" "How does a hand coffee grinder work")
for model in ${=ORE_MODELS:-glm5.3-flash deepseekv4.1-flash-1017}; do
  for level in ${=ORE_LEVELS:-none low}; do
    ( for n in 1 2 3 4; do
        tag=$model-$level-$n
        ORE_SARVAM_MODEL=$model ORE_SARVAM_REASONING=$level ORE_GEMINI_RESEARCH=0 python3 Samples/regress/timed.py "${qs[$n]}" $out/$tag.jsonl > $out/$tag.txt 2>&1
        ORE_FRAMELESS=1 .build/release/ore snapshot-agent $out/$tag.jsonl 45 $out/$tag.png "#1c1c1e" > /dev/null 2>&1
      done ) &
  done
done
wait

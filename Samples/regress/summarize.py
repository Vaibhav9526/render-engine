#!/usr/bin/env python3
# summarize.py <outdir> [queries.txt]: one row per query from the saved dumps and logs, appended to <outdir>/results.tsv.
import json, re, sys, os, collections
out = sys.argv[1]; qs = open(sys.argv[2] if len(sys.argv) > 2 else 'Samples/regress/queries.txt').read().splitlines()
rows = []
for n, q in enumerate(qs, 1):
    i = f"{n:02d}"; dump, log = f"{out}/{i}.jsonl", f"{out}/{i}.log"
    if not os.path.exists(dump): continue
    parts, labels, beats = [], 0, 0
    for line in open(dump):
        try: b = json.loads(line)
        except Exception: continue
        beats += 1
        for m in b.get('marks', []):
            if m.get('do') == 'stage3d': parts += m.get('parts') or []
            if m.get('do') == 'label3d': labels += 1
    kinds = collections.Counter(p.get('kind') for p in parts)
    feats = [k for k in ('blob', 'extrude', 'loft', 'lathe') if kinds.get(k)] + [f for f in ('clip', 'thick', 'around') if any(f in p for p in parts)]
    text = open(log).read() if os.path.exists(log) else ''
    first = re.search(r'question to first drawn beat: (\d+) ms', text)
    research = re.search(r'sarvam: research (.*)', text)
    calls = len(re.findall(r'sarvam: asking', text)) + (1 if research else 0)
    warns = len(re.findall(r'^geometry: ', text, re.M))
    rows.append([i, q[:40], str(len(parts)), str(labels), str(beats), ','.join(feats) or '-', (research.group(1)[:30] if research else '-'),
                 str(calls), first.group(1) if first else '-', str(warns)])
head = ['id', 'question', 'parts', 'labels', 'beats', 'features', 'research', 'calls', 'first_ms', 'geo_warn']
with open(f"{out}/results.tsv", 'w') as f:
    f.write('\t'.join(head) + '\n'); [f.write('\t'.join(r) + '\n') for r in rows]
for r in [head] + rows: print('  '.join(c.ljust(w) for c, w in zip(r, [3, 40, 5, 6, 5, 22, 30, 5, 8, 4])))

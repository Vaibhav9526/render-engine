#!/usr/bin/env python3
# timed.py <question> <dump>: runs `ore ask` and prints each log line with seconds since start, plus when the first stage beat
# and the first marked beat were written to the dump (the model's own output time, before audio).
import subprocess, sys, time, json, os, threading
q, dump = sys.argv[1], sys.argv[2]
if os.path.exists(dump): os.remove(dump)
env = dict(os.environ, ORE_PROVIDER='sarvam', ORE_AGENT_DUMP=dump)
t0 = time.time(); seen = {}
def watch():
    while proc.poll() is None:
        if os.path.exists(dump):
            for line in open(dump).read().splitlines():
                try: b = json.loads(line)
                except Exception: continue
                kinds = [m.get('do') for m in b.get('marks', [])]
                if 'first_line' not in seen: seen['first_line'] = time.time() - t0
                if kinds and 'first_marks' not in seen: seen['first_marks'] = time.time() - t0
                if 'stage3d' in kinds and 'first_stage' not in seen: seen['first_stage'] = time.time() - t0
        time.sleep(0.1)
proc = subprocess.Popen(['.build/release/ore', 'ask', q], stderr=subprocess.PIPE, stdout=subprocess.DEVNULL, text=True, env=env)
threading.Thread(target=watch, daemon=True).start()
for line in proc.stderr:
    if 'turn timeline' in line: continue
    print(f"{time.time() - t0:6.1f}s  {line.rstrip()[:150]}")
proc.wait()
print('model output times (s):', {k: round(v, 1) for k, v in seen.items()}, ' total', round(time.time() - t0, 1))

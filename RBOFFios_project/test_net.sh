#!/bin/bash
# Two-device lockstep test on one Linux machine (two emulator processes talk over a loopback TCP socket).
# usage: ./test_net.sh <game folder (contains RBO_Ex3.exe and DATA/)> [frames=5000] [delay=4]
# Each process gets its own copy of DATA/SaveData (the game rewrites KeyConfig.v4 at start: sharing one folder is a race), both with the
# same canonical KeyConfig, and presses random keys as its own player (from frame KEYS_FROM, default 1400; pressing keys early skips the
# notice/logo screens, so use e.g. KEYS_FROM=4200 to let the opening movie request happen). PASS = every [hash] checkpoint is identical in both logs.
set -e
GAME=${1:?game folder}; FRAMES=${2:-5000}; DELAY=${3:-4}; PORT=${PORT:-47001}
OUT=${OUT:-/tmp/rbo_nettest}; rm -rf "$OUT"; mkdir -p "$OUT"
KEYS_FROM=${KEYS_FROM:-1400} python3 - "$GAME" "$OUT" <<'PY'
import os, random, shutil, struct, sys
game, out = sys.argv[1:3]
P1=[0xC8,0xD0,0xCB,0xCD,0x1E,0x1F,0x20,0x21,0x02]; P2=[0x17,0x25,0x24,0x26,0x2C,0x2D,0x2E,0x2F,0x03]   # = rbo_net_default_keymap
for i in (1,2):
    r=f"{out}/root{i}"; os.makedirs(r+"/DATA")
    os.symlink(os.path.abspath(game)+"/RBO_Ex3.exe", r+"/RBO_Ex3.exe")
    for n in os.listdir(game+"/DATA"):
        if n!="SaveData": os.symlink(os.path.abspath(game)+"/DATA/"+n, r+"/DATA/"+n)
    shutil.copytree(game+"/DATA/SaveData", r+"/DATA/SaveData")
    p=r+"/DATA/SaveData/KeyConfig.v4"; d=bytearray(open(p,"rb").read())
    struct.pack_into("<9I",d,0x4C,*P1); struct.pack_into("<9I",d,0xB8,*P2); struct.pack_into("<9I",d,0x124,*([0]*9)); open(p,"wb").write(d)
def script(seed,keys):
    rnd=random.Random(seed); ev=[]; f=int(os.environ.get('KEYS_FROM','1400')); end=f+3300
    while f<end and len(ev)<240:
        k=rnd.choice(keys); dur=rnd.randint(3,9); ev+= [f"{f}:{k:x}:1", f"{f+dur}:{k:x}:0"]; f+=rnd.randint(15,40)
    return ",".join(ev)
open(out+"/keys1","w").write(script(11,P1[:8])); open(out+"/keys2","w").write(script(22,P2[:8]))
PY
cd "$(dirname "$0")"
RBO_KEYS=$(cat $OUT/keys1) RBO_HASH_EVERY=100 RBO_FRAME_DIR=$OUT/fr1 ./rboemu --root $OUT/root1 --net-host $PORT --net-delay $DELAY --frames $FRAMES $OUT/root1/RBO_Ex3.exe > $OUT/1.log 2>&1 &
P1PID=$!; sleep 1
RBO_KEYS=$(cat $OUT/keys2) RBO_HASH_EVERY=100 RBO_FRAME_DIR=$OUT/fr2 ./rboemu --root $OUT/root2 --net-join $PORT --net-delay $DELAY --frames $FRAMES $OUT/root2/RBO_Ex3.exe > $OUT/2.log 2>&1
wait $P1PID || true
grep -a "^\[hash\]" $OUT/1.log > $OUT/1.h; grep -a "^\[hash\]" $OUT/2.log > $OUT/2.h
echo "checkpoints: $(wc -l < $OUT/1.h) / $(wc -l < $OUT/2.h)"
if [ -s $OUT/1.h ] && diff -q $OUT/1.h $OUT/2.h >/dev/null && ! grep -aq "달라졌" $OUT/1.log $OUT/2.log; then echo "PASS: both games stayed identical"; else echo "FAIL: games differ"; diff $OUT/1.h $OUT/2.h | head; exit 1; fi

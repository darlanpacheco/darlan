#!/bin/bash
cd ~/.cache/switch-harness/all
rm -f all_done
run_one() {
  g=$1
  mkdir -p $g; cd $g; rm -f fr_* out.txt
  SHOTEVERY=60 SHOTS=1 KEYS=/home/darlan/.local/share/eden/keys/prod.keys NSP=/home/darlan/Downloads/hd/library/roms/nintendo-switch/$g.nsp JIT=1 CHUNK=20480000 BUDGET=15000000000 timeout 240 ../../boot_mt > out.txt 2>&1
  echo "exit=$?" >> out.txt
}
export -f run_one
cat games.txt | xargs -P 4 -I{} bash -c 'run_one {}'
echo done > all_done

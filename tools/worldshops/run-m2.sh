#!/bin/bash
# Lance ou relance la lecture des magasins sur le M2 (reprend ou elle s'est arretee).
cd ~/worldshops; N=5
for i in $(seq 0 $((N-1))); do pgrep -f "crawl.py shops.json raw --part $i/$N" >/dev/null || nohup nice -n 15 python3 crawl.py shops.json raw --part $i/$N >> crawl-$i.log 2>&1 </dev/null & done; sleep 1; pgrep -fl crawl.py | wc -l

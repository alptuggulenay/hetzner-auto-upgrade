#!/usr/bin/env bash
# Betiği sahte bir Hetzner API'sine karşı dener. Gerçek sunucuya dokunmaz.
set -u
cd "$(dirname "$0")"
mkdir -p bin; printf '#!/bin/sh\necho "FAKE-GH: $*"\n' > bin/gh; chmod +x bin/gh
fails=0
# run NAME DRY AVAIL SHUTDOWN_WORKS CHANGE_FAIL EXPECT_EXIT EXPECT_GREP...
run() {
  local name=$1 dry=$2 avail=$3 sw=$4 cf=$5 want=$6; shift 6
  local port=$((20000 + RANDOM % 10000)); : > calls.log
  AVAIL=$avail SHUTDOWN_WORKS=$sw CHANGE_FAIL=$cf CALLLOG=calls.log python3 mock_api.py $port & local pid=$!
  sleep 1
  echo "===== $name ====="
  out=$(PATH="$PWD/bin:$PATH" HCLOUD_API=http://127.0.0.1:$port/v1 HCLOUD_TOKEN=x GH_TOKEN=x GITHUB_REPOSITORY=a/b \
    TELEGRAM_BOT_TOKEN= TELEGRAM_CHAT_ID= SERVER_NAME=cloudpanel TARGET_TYPE=CX33 LOCATION=hel1 \
    UPGRADE_DISK=true DRY_RUN=$dry POLL_SECONDS=1 bash ../scripts/upgrade.sh 2>&1); rc=$?
  kill $pid; wait $pid 2>/dev/null
  all="$out"$'\n'"$(cat calls.log)"
  echo "$out"; echo "--- API çağrıları:"; grep -v 'GET /v1/servers/1' calls.log
  local ok=1; [ "$rc" = "$want" ] || { echo "!! çıkış kodu $rc, beklenen $want"; ok=0; }
  for pat in "$@"; do
    if [[ $pat == !* ]]; then grep -qF -- "${pat:1}" <<<"$all" && { echo "!! olmamalıydı: ${pat:1}"; ok=0; }
    else grep -qF -- "$pat" <<<"$all" || { echo "!! bulunamadı: $pat"; ok=0; }; fi
  done
  [ $ok = 1 ] && echo ">> GEÇTİ" || { echo ">> KALDI"; fails=$((fails+1)); }
}
run "1) Deneme, müsait değil" true false true false 0 "MÜSAİT DEĞİL" "!POST" "!FAKE-GH"
run "2) Deneme, müsait" true true true false 0 "MÜSAİT!" "!POST" "!FAKE-GH"
run "3) Gerçek, müsait değil" false false true false 0 "Henüz müsait değil" "!POST" "!FAKE-GH"
run "4) Gerçek, müsait -> yükselt" false true true false 0 \
  "actions/shutdown" '"server_type":"cx33","upgrade_disk":true' "actions/poweron" "Yükseltme başarılı" "FAKE-GH: workflow disable" "!poweroff"
run "5) Gerçek, kapanmıyor -> zorla kapat" false true false false 0 "actions/poweroff" "Yükseltme başarılı"
run "6) Gerçek, tip değiştirme hata verir" false true true true 1 \
  "HATASI" "Aşama: tip değiştirme" "tekrar açma komutu" "FAKE-GH: workflow disable" "!Yükseltme başarılı"
rm -rf bin calls.log
echo; [ $fails = 0 ] && echo "TÜM TESTLER GEÇTİ" || { echo "$fails TEST KALDI"; exit 1; }

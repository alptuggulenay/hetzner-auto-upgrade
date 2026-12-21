#!/usr/bin/env bash
# Runs scripts/upgrade.sh against a mock Hetzner API. Never touches a real server.
set -u
cd "$(dirname "$0")"
mkdir -p bin; printf '#!/bin/sh\necho "FAKE-GH: $*"\n' > bin/gh; chmod +x bin/gh
fails=0
# run NAME DRY AVAIL SHUTDOWN_WORKS CHANGE_FAIL EXPECT_EXIT EXPECT_GREP...
# Extra settings go in EXTRA, e.g. EXTRA="NOTIFY_LANG=tr LOCATION=".
run() {
  local name=$1 dry=$2 avail=$3 sw=$4 cf=$5 want=$6; shift 6
  local port=$((20000 + RANDOM % 10000)); : > calls.log
  AVAIL=$avail SHUTDOWN_WORKS=$sw CHANGE_FAIL=$cf TARGET_ARCH=${TARGET_ARCH:-x86} CALLLOG=calls.log python3 mock_api.py $port & local pid=$!
  sleep 1
  echo "===== $name ====="
  # shellcheck disable=SC2086
  out=$(env PATH="$PWD/bin:$PATH" HCLOUD_API=http://127.0.0.1:$port/v1 HCLOUD_TOKEN=x GH_TOKEN=x GITHUB_REPOSITORY=a/b \
    TELEGRAM_BOT_TOKEN= TELEGRAM_CHAT_ID= SERVER_NAME=cloudpanel TARGET_TYPE=CX33 LOCATION=hel1 \
    UPGRADE_DISK=true DRY_RUN=$dry POLL_SECONDS=1 ${EXTRA:-} bash ../scripts/upgrade.sh 2>&1); rc=$?
  kill $pid; wait $pid 2>/dev/null
  all="$out"$'\n'"$(cat calls.log)"
  echo "$out"; echo "--- API calls:"; grep -v 'GET /v1/servers/1' calls.log
  local ok=1; [ "$rc" = "$want" ] || { echo "!! exit code $rc, expected $want"; ok=0; }
  for pat in "$@"; do
    if [[ $pat == !* ]]; then grep -qF -- "${pat:1}" <<<"$all" && { echo "!! should not appear: ${pat:1}"; ok=0; }
    else grep -qF -- "$pat" <<<"$all" || { echo "!! not found: $pat"; ok=0; }; fi
  done
  [ $ok = 1 ] && echo ">> PASS" || { echo ">> FAIL"; fails=$((fails+1)); }
}
run "1) Dry run, not available" true false true false 0 "NOT AVAILABLE" "!POST" "!FAKE-GH"
run "2) Dry run, available" true true true false 0 "is AVAILABLE" "!POST" "!FAKE-GH"
run "3) Live, not available" false false true false 0 "Not available yet" "!POST" "!FAKE-GH"
run "4) Live, available -> upgrade" false true true false 0 \
  "actions/shutdown" '"server_type":"cx33","upgrade_disk":true' "actions/poweron" "Upgrade successful" "FAKE-GH: workflow disable" "!poweroff"
run "5) Live, won't shut down -> force off" false true false false 0 "actions/poweroff" "Upgrade successful"
run "6) Live, change_type fails" false true true true 1 \
  "FAILED" "Stage: change type" "power-on command was sent" "FAKE-GH: workflow disable" "!Upgrade successful"
EXTRA="NOTIFY_LANG=tr" run "7) Turkish notifications" false true true false 0 "Yükseltme başarılı" "müsait!"
EXTRA="LOCATION=" run "8) No LOCATION -> uses server's own" false true true false 0 "cx33 @ hel1 available: true" "Upgrade successful"
EXTRA="LOCATION=fsn1" run "9) Wrong LOCATION" false true true false 1 "but LOCATION is set to fsn1" "!POST"
EXTRA="SERVER_NAME=" run "10) SERVER_NAME missing" true true true false 1 "SERVER_NAME variable is not set" "!POST"
TARGET_ARCH=arm run "11) Architecture mismatch" false true true false 1 "cannot rescale across architectures" "!POST"
EXTRA="UPGRADE_DISK=yes" run "12) Bad UPGRADE_DISK" false true true false 1 "UPGRADE_DISK must be true or false" "!POST"
rm -rf bin calls.log
echo; [ $fails = 0 ] && echo "ALL TESTS PASSED" || { echo "$fails TEST(S) FAILED"; exit 1; }

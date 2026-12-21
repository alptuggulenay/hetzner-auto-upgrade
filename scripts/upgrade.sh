#!/usr/bin/env bash
# Rescales a Hetzner Cloud server to a target server type as soon as that type
# is in stock at the server's location. Settings come from environment
# variables (set by the GitHub Actions workflow from repository variables).
set -euo pipefail
shopt -s inherit_errexit

API="${HCLOUD_API:-https://api.hetzner.cloud/v1}"
DRY_RUN="${DRY_RUN:-false}"
WORKFLOW_FILE="${WORKFLOW_FILE:-upgrade.yml}"
POLL="${POLL_SECONDS:-5}"

trim() { tr -d '[:space:]' <<<"${1:-}"; }
lower() { trim "$1" | tr '[:upper:]' '[:lower:]'; }

SERVER_NAME="$(trim "${SERVER_NAME:-}")"
TARGET_TYPE="$(lower "${TARGET_TYPE:-}")"
LOCATION="$(lower "${LOCATION:-}")"
UPGRADE_DISK="$(lower "${UPGRADE_DISK:-false}")"
NOTIFY_LANG="$(lower "${NOTIFY_LANG:-en}")"
# Copy-pasted secrets often carry stray spaces or newlines.
HCLOUD_TOKEN="$(trim "${HCLOUD_TOKEN:-}")"
TELEGRAM_BOT_TOKEN="$(trim "${TELEGRAM_BOT_TOKEN:-}")"
TELEGRAM_CHAT_ID="$(trim "${TELEGRAM_CHAT_ID:-}")"

STAGE="check"
FAIL_MSG=""
SERVER_ID=""

log() { echo "[$(date -u +%H:%M:%S)] $*"; }

# L "english text" "turkish text": picks the notification language.
L() { if [ "$NOTIFY_LANG" = tr ]; then printf '%s' "$2"; else printf '%s' "$1"; fi; }

stage_name() {
  case $STAGE in
    check) L "check" "kontrol" ;;
    shutdown) L "shutdown" "kapatma" ;;
    change_type) L "change type" "tip değiştirme" ;;
    poweron) L "power on" "açma" ;;
    *) printf '%s' "$STAGE" ;;
  esac
}

notify() {
  if [ -z "$TELEGRAM_BOT_TOKEN" ] || [ -z "$TELEGRAM_CHAT_ID" ]; then
    log "Telegram not configured, notification skipped: $1"
    return 0
  fi
  curl -sS -o /dev/null --max-time 20 --retry 3 \
    "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" \
    --data-urlencode "chat_id=${TELEGRAM_CHAT_ID}" \
    --data-urlencode "text=$1" || log "Telegram notification failed"
}

# api METHOD PATH [JSON]
api() {
  local method=$1 path=$2 body=${3:-} out code
  local args=(-sS --max-time 60 --retry 3 -X "$method"
    -H "Authorization: Bearer ${HCLOUD_TOKEN}" -w $'\n%{http_code}')
  [ "$method" = GET ] && args+=(--retry-all-errors)
  [ -n "$body" ] && args+=(-H "Content-Type: application/json" -d "$body")
  out=$(curl "${args[@]}" "${API}${path}")
  code=${out##*$'\n'}
  out=${out%$'\n'*}
  if [ "$code" -ge 300 ]; then
    echo "Hetzner API error: $method $path -> HTTP $code $(jq -r '.error.message? // empty' <<<"$out" 2>/dev/null || true)" >&2
    return 1
  fi
  printf '%s' "$out"
}

fail() { FAIL_MSG="$1"; echo "ERROR: $1" >&2; exit 1; }

disable_self() {
  [ "$DRY_RUN" = true ] && return 0
  if [ -n "${GH_TOKEN:-}" ] && [ -n "${GITHUB_REPOSITORY:-}" ]; then
    gh workflow disable "$WORKFLOW_FILE" -R "$GITHUB_REPOSITORY" \
      && log "Workflow disabled itself." \
      || log "Could not disable the workflow, disable it by hand."
  fi
}

server_status() { api GET "/servers/$SERVER_ID" | jq -r '.server.status'; }

# wait_action ACTION_ID TIMEOUT_SECONDS
wait_action() {
  local aid=$1 timeout=$2 waited=0 st
  while :; do
    st=$(api GET "/servers/$SERVER_ID/actions/$aid" | jq -r '.action.status')
    case $st in
      success) return 0 ;;
      error) echo "Action $aid failed" >&2; return 1 ;;
    esac
    waited=$((waited + POLL))
    [ "$waited" -ge "$timeout" ] && { echo "Action $aid timed out" >&2; return 1; }
    sleep "$POLL"
  done
}

# wait_status STATUS TIMEOUT_SECONDS
wait_status() {
  local want=$1 timeout=$2 waited=0
  while [ "$(server_status)" != "$want" ]; do
    waited=$((waited + POLL))
    [ "$waited" -ge "$timeout" ] && return 1
    sleep "$POLL"
  done
}

action_id() { jq -r '.action.id'; }

on_exit() {
  local rc=$?
  set +e
  [ "$rc" -eq 0 ] && return
  local msg
  msg="$(L "❌ Hetzner upgrade FAILED" "❌ Hetzner yükseltme HATASI")
$(L "Server" "Sunucu"): ${SERVER_NAME:-?}
$(L "Stage" "Aşama"): $(stage_name)
${FAIL_MSG:-$(L "See the GitHub Actions log for details." "Ayrıntı için GitHub Actions kaydına bakın.")}"
  if [ "$STAGE" != check ] && [ -n "$SERVER_ID" ] && [ "$(server_status)" = off ]; then
    if api POST "/servers/$SERVER_ID/actions/poweron" >/dev/null; then
      msg+=$'\n'"$(L "A power-on command was sent so the server does not stay off." "Sunucu kapalı kalmasın diye tekrar açma komutu gönderildi.")"
    else
      msg+=$'\n'"$(L "⚠️ The server may be OFF, check the Hetzner Console!" "⚠️ Sunucu KAPALI olabilir, Hetzner Console'dan kontrol edin!")"
    fi
  fi
  if [ "$DRY_RUN" = true ]; then
    msg="$(L "🔎 Dry run failed" "🔎 Deneme çalıştırması hata verdi")
$msg"
  else
    msg+=$'\n'"$(L "The workflow was disabled so it does not retry. Re-enable it on GitHub once the problem is fixed." "İş akışı tekrar denememesi için durduruldu. Sorunu çözünce GitHub'da tekrar etkinleştirin.")"
  fi
  notify "$msg"
  disable_self
}
trap on_exit EXIT

# ---------- 1) Check ----------
if [ -z "$HCLOUD_TOKEN" ]; then
  log "The HCLOUD_TOKEN secret is not set yet, nothing to do."
  trap - EXIT
  exit 0
fi
[ -n "$SERVER_NAME" ] || fail "$(L "The SERVER_NAME variable is not set." "SERVER_NAME değişkeni ayarlanmamış.")"
[ -n "$TARGET_TYPE" ] || fail "$(L "The TARGET_TYPE variable is not set." "TARGET_TYPE değişkeni ayarlanmamış.")"
case $UPGRADE_DISK in true | false) ;; *) fail "UPGRADE_DISK must be true or false (got '$UPGRADE_DISK')." ;; esac

srv=$(api GET "/servers?name=${SERVER_NAME}")
[ "$(jq '.servers | length' <<<"$srv")" -eq 1 ] \
  || fail "$(L "No server named '$SERVER_NAME' found. Does the API token belong to the right project?" "'$SERVER_NAME' adlı sunucu bulunamadı. API anahtarı doğru projeye mi ait?")"
SERVER_ID=$(jq -r '.servers[0].id' <<<"$srv")
CUR_TYPE=$(jq -r '.servers[0].server_type.name' <<<"$srv")
CUR_DISK=$(jq -r '.servers[0].server_type.disk' <<<"$srv")
STATUS=$(jq -r '.servers[0].status' <<<"$srv")
SRV_LOC=$(jq -r '.servers[0].location.name // .servers[0].datacenter.location.name' <<<"$srv")
log "Server: $SERVER_NAME (id $SERVER_ID), type $CUR_TYPE, status $STATUS, location $SRV_LOC"

if [ "$CUR_TYPE" = "$TARGET_TYPE" ]; then
  log "Server is already $TARGET_TYPE. Nothing to do."
  [ "$DRY_RUN" = true ] && notify "$(L "🔎 Dry run: '$SERVER_NAME' is already $TARGET_TYPE, no upgrade needed." "🔎 Deneme: '$SERVER_NAME' zaten $TARGET_TYPE tipinde, yükseltmeye gerek yok.")"
  disable_self
  exit 0
fi

# A server can only change type in place, so the location is the server's own.
# LOCATION is an optional safety check.
if [ -n "$LOCATION" ] && [ "$SRV_LOC" != "$LOCATION" ]; then
  fail "$(L "The server is in $SRV_LOC, but LOCATION is set to $LOCATION." "Sunucu $SRV_LOC lokasyonunda, ama LOCATION $LOCATION olarak ayarlı.")"
fi
LOCATION=$SRV_LOC

st=$(api GET "/server_types?name=${TARGET_TYPE}")
[ "$(jq '.server_types | length' <<<"$st")" -ge 1 ] \
  || fail "$(L "No server type named '$TARGET_TYPE' exists." "'$TARGET_TYPE' adlı bir sunucu tipi bulunamadı.")"
CUR_ARCH=$(jq -r '.servers[0].server_type.architecture // empty' <<<"$srv")
NEW_ARCH=$(jq -r '.server_types[0].architecture // empty' <<<"$st")
if [ -n "$CUR_ARCH" ] && [ -n "$NEW_ARCH" ] && [ "$CUR_ARCH" != "$NEW_ARCH" ]; then
  fail "$(L "$CUR_TYPE is $CUR_ARCH but $TARGET_TYPE is $NEW_ARCH; Hetzner cannot rescale across architectures." "$CUR_TYPE $CUR_ARCH, $TARGET_TYPE ise $NEW_ARCH; Hetzner farklı mimariler arasında yükseltme yapamaz.")"
fi
NEW_DISK=$(jq -r '.server_types[0].disk' <<<"$st")
if [ "$UPGRADE_DISK" = false ] && [ "$CUR_DISK" -gt "$NEW_DISK" ] 2>/dev/null; then
  fail "$(L "$TARGET_TYPE has a smaller disk (${NEW_DISK} GB) than the current one (${CUR_DISK} GB)." "$TARGET_TYPE diski (${NEW_DISK} GB) mevcut diskten (${CUR_DISK} GB) küçük.")"
fi
loc_entry=$(jq -c --arg l "$LOCATION" '[.server_types[0].locations[]? | select(.name == $l)][0] // empty' <<<"$st")
[ -n "$loc_entry" ] \
  || fail "$(L "$TARGET_TYPE is not offered in $LOCATION at all." "$TARGET_TYPE tipi $LOCATION lokasyonunda hiç sunulmuyor.")"
AVAILABLE=$(jq -r '.available' <<<"$loc_entry")
log "$TARGET_TYPE @ $LOCATION available: $AVAILABLE (disk: now ${CUR_DISK} GB, new type ${NEW_DISK} GB)"

if [ "$AVAILABLE" != true ]; then
  log "Not available yet, the next scheduled run will check again."
  [ "$DRY_RUN" = true ] && notify "$(L "🔎 Dry run OK ✅
Server: $SERVER_NAME ($CUR_TYPE, $STATUS, $SRV_LOC)
$TARGET_TYPE is currently NOT AVAILABLE in $LOCATION.
If automatic checks are on, it will be checked again on every scheduled run." "🔎 Deneme başarılı ✅
Sunucu: $SERVER_NAME ($CUR_TYPE, $STATUS, $SRV_LOC)
$TARGET_TYPE şu an $LOCATION'da MÜSAİT DEĞİL.
Otomatik kontrol açıksa her zamanlanmış çalışmada tekrar bakılacak.")"
  exit 0
fi

if [ "$DRY_RUN" = true ]; then
  notify "$(L "🔎 Dry run OK ✅
Server: $SERVER_NAME ($CUR_TYPE, $STATUS, $SRV_LOC)
$TARGET_TYPE is AVAILABLE in $LOCATION right now!
Nothing was changed because this is a dry run. The automatic run will upgrade at the first chance." "🔎 Deneme başarılı ✅
Sunucu: $SERVER_NAME ($CUR_TYPE, $STATUS, $SRV_LOC)
$TARGET_TYPE şu an $LOCATION'da MÜSAİT!
Bu bir deneme olduğu için yükseltme yapılmadı. Otomatik çalışma ilk fırsatta yükseltecek.")"
  exit 0
fi

# ---------- 2) Upgrade ----------
notify "$(L "⏳ $TARGET_TYPE is available! Upgrading '$SERVER_NAME' ($CUR_TYPE → $TARGET_TYPE). The server will be off for a few minutes." "⏳ $TARGET_TYPE müsait! '$SERVER_NAME' yükseltiliyor ($CUR_TYPE → $TARGET_TYPE). Sunucu birkaç dakika kapalı olacak.")"

STAGE="shutdown"
if [ "$(server_status)" != off ]; then
  log "Shutting the server down gracefully..."
  wait_action "$(api POST "/servers/$SERVER_ID/actions/shutdown" | action_id)" 120
  if ! wait_status off 180; then
    log "Still running after 3 minutes, forcing power off..."
    wait_action "$(api POST "/servers/$SERVER_ID/actions/poweroff" | action_id)" 120
    wait_status off 120 || fail "$(L "The server could not be powered off." "Sunucu kapatılamadı.")"
  fi
fi
log "Server is off."

STAGE="change_type"
log "Changing type to $TARGET_TYPE (upgrade disk: $UPGRADE_DISK)..."
body=$(jq -nc --arg t "$TARGET_TYPE" --argjson d "$UPGRADE_DISK" '{server_type: $t, upgrade_disk: $d}')
wait_action "$(api POST "/servers/$SERVER_ID/actions/change_type" "$body" | action_id)" 1200

STAGE="poweron"
log "Powering the server on..."
wait_action "$(api POST "/servers/$SERVER_ID/actions/poweron" | action_id)" 300
wait_status running 300 || fail "$(L "The server did not power on." "Sunucu açılmadı.")"

NEW_TYPE=$(api GET "/servers/$SERVER_ID" | jq -r '.server.server_type.name')
[ "$NEW_TYPE" = "$TARGET_TYPE" ] \
  || fail "$(L "The actions finished but the server type still shows $NEW_TYPE." "İşlem bitti ama sunucu tipi hâlâ $NEW_TYPE görünüyor.")"

STAGE="done"
log "Upgrade complete."
notify "$(L "✅ Upgrade successful!
'$SERVER_NAME' is now $TARGET_TYPE and running.
Disk upgraded: $UPGRADE_DISK
Automatic checks have been turned off." "✅ Yükseltme başarılı!
'$SERVER_NAME' artık $TARGET_TYPE ve çalışıyor.
Disk büyütüldü mü: $UPGRADE_DISK
Otomatik kontrol durduruldu.")"
disable_self

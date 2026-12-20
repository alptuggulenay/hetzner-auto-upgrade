#!/usr/bin/env bash
# Hetzner Cloud sunucusunu, hedef tip müsait olduğunda otomatik yükseltir.
# Ayarlar workflow dosyasından ortam değişkeni olarak gelir.
set -euo pipefail
shopt -s inherit_errexit

API="${HCLOUD_API:-https://api.hetzner.cloud/v1}"
DRY_RUN="${DRY_RUN:-false}"
SERVER_NAME="${SERVER_NAME:?SERVER_NAME eksik}"
TARGET_TYPE="$(tr '[:upper:]' '[:lower:]' <<<"${TARGET_TYPE:?TARGET_TYPE eksik}")"
LOCATION="$(tr '[:upper:]' '[:lower:]' <<<"${LOCATION:?LOCATION eksik}")"
WORKFLOW_FILE="${WORKFLOW_FILE:-upgrade.yml}"
POLL="${POLL_SECONDS:-5}"
UPGRADE_DISK="${UPGRADE_DISK:-false}"

# Kopyala-yapıştırda gelen boşluk/satır sonlarını temizle.
HCLOUD_TOKEN="$(tr -d '[:space:]' <<<"${HCLOUD_TOKEN:-}")"
TELEGRAM_BOT_TOKEN="$(tr -d '[:space:]' <<<"${TELEGRAM_BOT_TOKEN:-}")"
TELEGRAM_CHAT_ID="$(tr -d '[:space:]' <<<"${TELEGRAM_CHAT_ID:-}")"

STAGE="kontrol"
FAIL_MSG=""
SERVER_ID=""

log() { echo "[$(date -u +%H:%M:%S)] $*"; }

tg() {
  if [ -z "${TELEGRAM_BOT_TOKEN:-}" ] || [ -z "${TELEGRAM_CHAT_ID:-}" ]; then
    log "Telegram bilgileri eksik, mesaj gönderilmedi: $1"
    return 0
  fi
  curl -sS -o /dev/null --max-time 20 --retry 3 \
    "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" \
    --data-urlencode "chat_id=${TELEGRAM_CHAT_ID}" \
    --data-urlencode "text=$1" || log "Telegram mesajı gönderilemedi"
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
    echo "Hetzner API hatası: $method $path -> HTTP $code $(jq -r '.error.message? // empty' <<<"$out" 2>/dev/null || true)" >&2
    return 1
  fi
  printf '%s' "$out"
}

fail() { FAIL_MSG="$1"; echo "HATA: $1" >&2; exit 1; }

disable_self() {
  if [ "$DRY_RUN" = true ]; then return 0; fi
  if [ -n "${GH_TOKEN:-}" ] && [ -n "${GITHUB_REPOSITORY:-}" ]; then
    gh workflow disable "$WORKFLOW_FILE" -R "$GITHUB_REPOSITORY" \
      && log "İş akışı kendini durdurdu." \
      || log "İş akışı durdurulamadı, elle durdurun."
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
      error) echo "İşlem $aid hata verdi" >&2; return 1 ;;
    esac
    waited=$((waited + POLL))
    [ "$waited" -ge "$timeout" ] && { echo "İşlem $aid zaman aşımı" >&2; return 1; }
    sleep "$POLL"
  done
}

# wait_status DURUM TIMEOUT_SECONDS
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
  local msg="❌ Hetzner yükseltme HATASI
Sunucu: $SERVER_NAME
Aşama: $STAGE
${FAIL_MSG:-Ayrıntı için GitHub Actions kaydına bakın.}"
  if [ "$STAGE" != "kontrol" ] && [ -n "$SERVER_ID" ]; then
    if [ "$(server_status)" = "off" ]; then
      if api POST "/servers/$SERVER_ID/actions/poweron" >/dev/null; then
        msg+=$'\n'"Sunucu kapalı kalmasın diye tekrar açma komutu gönderildi."
      else
        msg+=$'\n'"⚠️ Sunucu KAPALI olabilir, Hetzner Console'dan kontrol edin!"
      fi
    fi
  fi
  if [ "$DRY_RUN" = true ]; then
    msg="🔎 DENEME çalıştırması hata verdi
$msg"
  else
    msg+=$'\n'"İş akışı tekrar denememesi için durduruldu. Sorunu çözünce GitHub'da tekrar etkinleştirin."
  fi
  tg "$msg"
  disable_self
}
trap on_exit EXIT

# ---------- 1) Kontrol ----------
if [ -z "${HCLOUD_TOKEN:-}" ]; then
  log "HCLOUD_TOKEN secret'ı henüz eklenmemiş, hiçbir şey yapılmadı."
  trap - EXIT
  exit 0
fi

srv=$(api GET "/servers?name=${SERVER_NAME}")
[ "$(jq '.servers | length' <<<"$srv")" -eq 1 ] || fail "'$SERVER_NAME' adlı sunucu bulunamadı. API anahtarı doğru projeye mi ait?"
SERVER_ID=$(jq -r '.servers[0].id' <<<"$srv")
CUR_TYPE=$(jq -r '.servers[0].server_type.name' <<<"$srv")
CUR_DISK=$(jq -r '.servers[0].server_type.disk' <<<"$srv")
STATUS=$(jq -r '.servers[0].status' <<<"$srv")
SRV_LOC=$(jq -r '.servers[0].location.name // .servers[0].datacenter.location.name' <<<"$srv")
log "Sunucu: $SERVER_NAME (id $SERVER_ID), tip $CUR_TYPE, durum $STATUS, lokasyon $SRV_LOC"

if [ "$CUR_TYPE" = "$TARGET_TYPE" ]; then
  log "Sunucu zaten $TARGET_TYPE. Yapılacak bir şey yok."
  [ "$DRY_RUN" = true ] && tg "🔎 Deneme: '$SERVER_NAME' zaten $TARGET_TYPE tipinde, yükseltmeye gerek yok."
  disable_self
  exit 0
fi

[ "$SRV_LOC" = "$LOCATION" ] || fail "Sunucu $SRV_LOC lokasyonunda, ama ayarlarda $LOCATION yazıyor."

st=$(api GET "/server_types?name=${TARGET_TYPE}")
[ "$(jq '.server_types | length' <<<"$st")" -ge 1 ] || fail "'$TARGET_TYPE' adlı bir sunucu tipi bulunamadı."
NEW_DISK=$(jq -r '.server_types[0].disk' <<<"$st")
loc_entry=$(jq -c --arg l "$LOCATION" '[.server_types[0].locations[]? | select(.name == $l)][0] // empty' <<<"$st")
[ -n "$loc_entry" ] || fail "$TARGET_TYPE tipi $LOCATION lokasyonunda hiç sunulmuyor."
AVAILABLE=$(jq -r '.available' <<<"$loc_entry")
log "$TARGET_TYPE @ $LOCATION müsait mi: $AVAILABLE (disk: şu an ${CUR_DISK} GB, yeni tip ${NEW_DISK} GB)"

if [ "$AVAILABLE" != "true" ]; then
  log "Henüz müsait değil, 5 dakika sonra tekrar bakılacak."
  [ "$DRY_RUN" = true ] && tg "🔎 Deneme başarılı ✅
Sunucu: $SERVER_NAME ($CUR_TYPE, $STATUS, $SRV_LOC)
$TARGET_TYPE şu an $LOCATION'da MÜSAİT DEĞİL.
Otomatik kontrol açıksa her 5 dakikada bir tekrar bakılacak."
  exit 0
fi

if [ "$DRY_RUN" = true ]; then
  tg "🔎 Deneme başarılı ✅
Sunucu: $SERVER_NAME ($CUR_TYPE, $STATUS, $SRV_LOC)
$TARGET_TYPE şu an $LOCATION'da MÜSAİT!
Bu bir deneme olduğu için yükseltme yapılmadı. Otomatik çalışma ilk fırsatta yükseltecek."
  exit 0
fi

# ---------- 2) Yükseltme ----------
tg "⏳ $TARGET_TYPE müsait! '$SERVER_NAME' yükseltiliyor ($CUR_TYPE → $TARGET_TYPE). Sunucu birkaç dakika kapalı olacak."

STAGE="kapatma"
if [ "$(server_status)" != "off" ]; then
  log "Sunucu düzgünce kapatılıyor..."
  wait_action "$(api POST "/servers/$SERVER_ID/actions/shutdown" | action_id)" 120
  if ! wait_status off 180; then
    log "3 dakikada kapanmadı, zorla kapatılıyor..."
    wait_action "$(api POST "/servers/$SERVER_ID/actions/poweroff" | action_id)" 120
    wait_status off 120 || fail "Sunucu kapatılamadı."
  fi
fi
log "Sunucu kapalı."

STAGE="tip değiştirme"
log "Tip değiştiriliyor: $TARGET_TYPE (disk büyütülsün mü: $UPGRADE_DISK)..."
body=$(jq -nc --arg t "$TARGET_TYPE" --argjson d "$UPGRADE_DISK" '{server_type: $t, upgrade_disk: $d}')
wait_action "$(api POST "/servers/$SERVER_ID/actions/change_type" "$body" | action_id)" 1200

STAGE="açma"
log "Sunucu açılıyor..."
wait_action "$(api POST "/servers/$SERVER_ID/actions/poweron" | action_id)" 300
wait_status running 300 || fail "Sunucu açılmadı."

NEW_TYPE=$(api GET "/servers/$SERVER_ID" | jq -r '.server.server_type.name')
[ "$NEW_TYPE" = "$TARGET_TYPE" ] || fail "İşlem bitti ama sunucu tipi hâlâ $NEW_TYPE görünüyor."

STAGE="bitti"
log "Yükseltme tamamlandı."
tg "✅ Yükseltme başarılı!
'$SERVER_NAME' artık $TARGET_TYPE ve çalışıyor.
Disk büyütüldü mü: $UPGRADE_DISK
Otomatik kontrol durduruldu."
disable_self

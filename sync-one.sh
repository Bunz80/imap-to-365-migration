#!/usr/bin/env bash
#
# sync-one.sh — migra UNA singola casella IMAP -> Microsoft 365 con imapsync.
# Viene normalmente invocato da migrate.sh, ma puoi usarlo anche a mano per test:
#
#   ./sync-one.sh mail.host.it utente@old pass utente@new apppass
#   DRY=1 ./sync-one.sh ...        # solo elenco cartelle, nessuna copia
#
set -euo pipefail

SRC_HOST="${1:?source_host mancante}"
SRC_USER="${2:?source_user mancante}"
SRC_PASS="${3:?source_password mancante}"
DST_USER="${4:?dest_user mancante}"
DST_PASS="${5:?dest_password mancante}"

# --- Parametri 365 (override via env) ---------------------------------------
DST_HOST="${DST_HOST:-outlook.office365.com}"
LOG_DIR="${LOG_DIR:-./logs}"
DRY="${DRY:-0}"

mkdir -p "$LOG_DIR"
safe="$(printf '%s' "$DST_USER" | tr -c 'A-Za-z0-9._@-' '_')"
log="$LOG_DIR/${safe}.log"

args=(
  --host1 "$SRC_HOST" --user1 "$SRC_USER" --password1 "$SRC_PASS" --ssl1
  --host2 "$DST_HOST" --user2 "$DST_USER" --password2 "$DST_PASS" --ssl2
  --authmech2 LOGIN

  # Mappa automaticamente le cartelle speciali (Sent/Trash/Drafts/Junk) ai nomi 365.
  --automap

  # Sincronizzazione incrementale: riparti dove eri rimasto, non ricopia ciò che esiste.
  --useuid --addheader

  # 365 fa throttling: rallenta e non morire al primo intoppo.
  --timeout 600 --maxsleep 8

  # Non superare le quote/limiti cartella di 365 e ignora differenze di flag minori.
  --skipsize --noabletosearch

  # Salta cartelle che 365 ricrea da sé / non vuoi importare (decommenta se serve)
  # --exclude '^(Junk|Spam|Trash|Cestino)$'
)

# Mapping cartelle tipico cPanel/Dovecot (prefisso "INBOX."): rimuovilo lato 365.
# Decommenta se vedi cartelle annidate sotto "INBOX" nella casella 365.
# args+=( --regextrans2 's,^INBOX\.,,' )

if [[ "$DRY" == "1" ]]; then
  args+=( --justfolders --dry )
fi

echo ">>> [$(date '+%F %T')] $SRC_USER -> $DST_USER (DRY=$DRY)" | tee -a "$log"

if imapsync "${args[@]}" >>"$log" 2>&1; then
  echo "<<< [$(date '+%F %T')] OK  $DST_USER" | tee -a "$log"
  exit 0
else
  rc=$?
  echo "!!! [$(date '+%F %T')] FAIL ($rc) $DST_USER — vedi $log" | tee -a "$log"
  exit "$rc"
fi

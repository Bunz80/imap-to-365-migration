#!/usr/bin/env bash
#
# restore.sh — importa la copia LOCALE (Maildir, creata da backup.sh) verso Microsoft 365.
# Carica una casella per volta da ./backup/<dest_user>/ all'account 365 corrispondente.
# Incrementale: NON cancella nulla su 365 e non ricarica ciò che è già stato caricato.
#
# USO:
#   ./restore.sh                 # importa tutte le caselle del CSV per cui esiste un backup
#   ./restore.sh --only info@    # solo le righe il cui dest_user contiene la stringa
#   CSV=altro.csv ./restore.sh
#   BACKUP_DIR=/Volumes/Disco/mail ./restore.sh
#
set -euo pipefail
cd "$(dirname "$0")"

CSV="${CSV:-mailboxes.csv}"
BACKUP_DIR="${BACKUP_DIR:-./backup}"
DST_HOST="${DST_HOST:-outlook.office365.com}"
ONLY=""
[[ "${1:-}" == "--only" ]] && { ONLY="${2:?--only richiede un valore}"; }

command -v mbsync >/dev/null || { echo "mbsync non installato. Esegui: brew install isync" >&2; exit 1; }
[[ -f "$CSV" ]] || { echo "File CSV '$CSV' non trovato." >&2; exit 1; }

ts="$(date '+%Y%m%d-%H%M%S')"
LOG_DIR="logs/restore-$ts"
mkdir -p "$LOG_DIR"

echo "== Import da $BACKUP_DIR -> Microsoft 365 ($DST_HOST) =="
echo "== Log in: $LOG_DIR =="

ok=0; ko=0; skip=0
while IFS= read -r line || [[ -n "$line" ]]; do
  line="${line%$'\r'}"
  [[ -z "${line// }" ]] && continue
  [[ "${line#\#}" != "$line" ]] && continue

  IFS=';' read -r s_host s_user s_pass d_user d_pass <<< "$line"
  d_user="$(echo "$d_user" | xargs)"
  d_pass="${d_pass# }"; d_pass="${d_pass% }"

  [[ -n "$ONLY" && "$d_user" != *"$ONLY"* ]] && continue

  safe="$(printf '%s' "$d_user" | tr -c 'A-Za-z0-9._@-' '_')"
  src="$BACKUP_DIR/$safe"
  if [[ ! -d "$src" ]]; then
    echo "--- SKIP $d_user — nessun backup in $src"; ((skip++)); continue
  fi

  cfg="$LOG_DIR/${safe}.mbsyncrc"
  log="$LOG_DIR/${safe}.log"

  cat > "$cfg" <<EOF
IMAPAccount o365
Host $DST_HOST
User $d_user
Pass "$d_pass"
SSLType IMAPS
SystemCertificates yes
PipelineDepth 1

IMAPStore o365-store
Account o365

MaildirStore local-store
Path $src/
Inbox $src/INBOX
SubFolders Verbatim

Channel restore
Far :o365-store:
Near :local-store:
Patterns *
Create Far
Expunge None
Sync Push
SyncState *
EOF
  chmod 600 "$cfg"

  echo ">>> [$(date '+%F %T')] importo $src -> $d_user"
  if mbsync -c "$cfg" restore >>"$log" 2>&1; then
    echo "<<< OK  $d_user"; ((ok++))
  else
    echo "!!! FAIL $d_user — vedi $log"; ((ko++))
  fi
done < "$CSV"

echo
echo "== Import completato. OK: $ok  FAIL: $ko  SKIP: $skip =="
[[ "$ko" -gt 0 ]] && exit 1 || exit 0

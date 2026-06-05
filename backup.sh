#!/usr/bin/env bash
#
# backup.sh — scarica le caselle IMAP sorgente in una copia LOCALE (Maildir) con mbsync.
# Una cartella per casella sotto ./backup/<dest_user>/  (un file per email, formato Maildir).
# Incrementale: rilancialo quando vuoi, scarica solo la posta nuova.
#
# USO:
#   ./backup.sh                 # scarica tutte le caselle del CSV
#   ./backup.sh --only info@    # solo le righe il cui dest_user contiene la stringa
#   CSV=altro.csv ./backup.sh
#   BACKUP_DIR=/Volumes/Disco/mail ./backup.sh
#
set -euo pipefail
cd "$(dirname "$0")"

CSV="${CSV:-mailboxes.csv}"
BACKUP_DIR="${BACKUP_DIR:-./backup}"
ONLY=""
[[ "${1:-}" == "--only" ]] && { ONLY="${2:?--only richiede un valore}"; }

command -v mbsync >/dev/null || { echo "mbsync non installato. Esegui: brew install isync" >&2; exit 1; }
[[ -f "$CSV" ]] || { echo "File CSV '$CSV' non trovato." >&2; exit 1; }

ts="$(date '+%Y%m%d-%H%M%S')"
LOG_DIR="logs/backup-$ts"
mkdir -p "$LOG_DIR" "$BACKUP_DIR"

echo "== Backup locale ($CSV) -> $BACKUP_DIR =="
echo "== Log in: $LOG_DIR =="

ok=0; ko=0
while IFS= read -r line || [[ -n "$line" ]]; do
  line="${line%$'\r'}"
  [[ -z "${line// }" ]] && continue
  [[ "${line#\#}" != "$line" ]] && continue

  IFS=';' read -r s_host s_user s_pass d_user d_pass <<< "$line"
  s_host="$(echo "$s_host" | xargs)"; s_user="$(echo "$s_user" | xargs)"
  d_user="$(echo "$d_user" | xargs)"
  s_pass="${s_pass# }"; s_pass="${s_pass% }"

  [[ -n "$ONLY" && "$d_user" != *"$ONLY"* ]] && continue

  safe="$(printf '%s' "$d_user" | tr -c 'A-Za-z0-9._@-' '_')"
  dest="$BACKUP_DIR/$safe"
  cfg="$LOG_DIR/${safe}.mbsyncrc"
  log="$LOG_DIR/${safe}.log"
  mkdir -p "$dest"

  cat > "$cfg" <<EOF
IMAPAccount remote
Host $s_host
User $s_user
Pass "$s_pass"
SSLType IMAPS
SystemCertificates yes

IMAPStore remote-store
Account remote

MaildirStore local-store
Path $dest/
Inbox $dest/INBOX
SubFolders Verbatim

Channel backup
Far :remote-store:
Near :local-store:
Patterns *
Create Near
Expunge None
Sync Pull
SyncState *
EOF
  chmod 600 "$cfg"

  echo ">>> [$(date '+%F %T')] scarico $s_user -> $dest"
  if mbsync -c "$cfg" backup >>"$log" 2>&1; then
    echo "<<< OK  $s_user"; ((ok++))
  else
    echo "!!! FAIL $s_user — vedi $log"; ((ko++))
  fi
done < "$CSV"

echo
echo "== Backup completato. OK: $ok  FAIL: $ko  —  copia in: $BACKUP_DIR =="
[[ "$ko" -gt 0 ]] && exit 1 || exit 0

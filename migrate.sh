#!/usr/bin/env bash
#
# migrate.sh — migrazione batch IMAP (cPanel) -> Microsoft 365 con imapsync.
#
# USO:
#   ./migrate.sh --dry                  # prova a connettersi e lista cartelle, NON copia nulla
#   ./migrate.sh --test                 # migra SOLO la prima casella del CSV (pre-flight reale)
#   ./migrate.sh                        # migrazione completa di tutte le caselle
#   ./migrate.sh --only info@new.it     # migra solo le caselle il cui dest_user contiene la stringa
#
# OPZIONI ENV:
#   CSV=mailboxes.csv     file di input (default: mailboxes.csv)
#   PARALLEL=4            caselle in parallelo (365 throttla: tieni 3-6, NON di più)
#   RETRIES=2            tentativi per casella in caso di errore
#
# NOTE:
#   - Esegui più volte: imapsync è incrementale (--useuid). Il primo giro è lungo,
#     i successivi copiano solo la posta nuova. Fai l'ultimo giro al cut-over.
#   - IMAP deve essere ABILITATO sulle caselle 365 (Microsoft 365 admin / Exchange).
#
set -euo pipefail
cd "$(dirname "$0")"

CSV="${CSV:-mailboxes.csv}"
PARALLEL="${PARALLEL:-4}"
RETRIES="${RETRIES:-2}"
MODE="full"
ONLY=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry)  MODE="dry" ;;
    --test) MODE="test" ;;
    --only) ONLY="${2:?--only richiede un valore}"; shift ;;
    -h|--help) grep '^#' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Opzione sconosciuta: $1" >&2; exit 2 ;;
  esac
  shift
done

command -v imapsync >/dev/null || { echo "imapsync non installato. Esegui: brew install imapsync" >&2; exit 1; }
[[ -f "$CSV" ]] || { echo "File CSV '$CSV' non trovato. Copia mailboxes.csv.example -> $CSV" >&2; exit 1; }

ts="$(date '+%Y%m%d-%H%M%S')"
export LOG_DIR="logs/$ts"
mkdir -p "$LOG_DIR"
summary="$LOG_DIR/_summary.tsv"
: > "$summary"

[[ "$MODE" == "dry" ]] && export DRY=1 || export DRY=0

echo "== Migrazione ($MODE) — CSV=$CSV  PARALLEL=$PARALLEL  RETRIES=$RETRIES =="
echo "== Log in: $LOG_DIR =="

# Legge il CSV (separatore ;), salta commenti e righe vuote, taglia gli spazi.
rows=()
while IFS= read -r line || [[ -n "$line" ]]; do
  line="${line%$'\r'}"                       # CRLF safety
  [[ -z "${line// }" ]] && continue
  [[ "${line#\#}" != "$line" ]] && continue  # commento
  rows+=("$line")
done < "$CSV"

[[ "$MODE" == "test" ]] && rows=("${rows[0]}")

run_row() {
  local line="$1"
  IFS=';' read -r s_host s_user s_pass d_user d_pass <<< "$line"
  s_host="$(echo "$s_host" | xargs)"; s_user="$(echo "$s_user" | xargs)"
  d_user="$(echo "$d_user" | xargs)"
  # le password NON le trimmiamo (potrebbero avere spazi); togliamo solo il bordo del campo
  s_pass="${s_pass# }"; s_pass="${s_pass% }"
  d_pass="${d_pass# }"; d_pass="${d_pass% }"

  if [[ -n "$ONLY" && "$d_user" != *"$ONLY"* ]]; then
    return 0
  fi

  local try=1 rc=1
  while (( try <= RETRIES + 1 )); do
    if ./sync-one.sh "$s_host" "$s_user" "$s_pass" "$d_user" "$d_pass"; then
      rc=0; break
    fi
    rc=$?
    echo "   retry $try/$RETRIES per $d_user..." >&2
    sleep $(( try * 15 ))
    ((try++))
  done

  if (( rc == 0 )); then printf '%s\t%s\n' "OK"   "$d_user" >> "$summary"
  else                   printf '%s\t%s\n' "FAIL" "$d_user" >> "$summary"; fi
}
export -f run_row
export ONLY RETRIES summary

# Esegue le righe con al massimo $PARALLEL job concorrenti.
printf '%s\n' "${rows[@]}" | xargs -I{} -P "$PARALLEL" bash -c 'run_row "$@"' _ {}

echo
echo "===================== RIEPILOGO ====================="
ok=$(grep -c '^OK'   "$summary" 2>/dev/null || true)
ko=$(grep -c '^FAIL' "$summary" 2>/dev/null || true)
sort "$summary" | column -t
echo "-----------------------------------------------------"
echo "OK: ${ok:-0}   FAIL: ${ko:-0}   (dettagli per casella in $LOG_DIR/)"
[[ "${ko:-0}" -gt 0 ]] && exit 1 || exit 0

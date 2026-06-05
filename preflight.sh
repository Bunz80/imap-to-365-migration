#!/usr/bin/env bash
#
# preflight.sh — verifica COMPLETA prima di qualsiasi migrazione/backup.
# Non copia e non sposta nulla. Controlla, in un colpo solo:
#
#   1. TOOL    -> imapsync e mbsync installati? (dice quali strade sono possibili)
#   2. CSV     -> ogni riga ha 5 campi non vuoti? dest_user è un'email? duplicati?
#   3. SRC     -> login IMAP sulla casella SORGENTE (serve per backup.sh e migrate.sh)
#   4. DST     -> login IMAP sulla casella 365   (serve per restore.sh e migrate.sh)
#   5. STATS   -> (opzionale) n. cartelle e messaggi in INBOX di ogni lato
#
# USO:
#   ./preflight.sh                 # controllo completo (login src+dst) di tutte le righe
#   ./preflight.sh --stats         # in più: conta cartelle e messaggi (più lento)
#   ./preflight.sh --src-only      # verifica solo la sorgente (pre-backup)
#   ./preflight.sh --dst-only      # verifica solo 365 (pre-restore)
#   ./preflight.sh --only info@    # solo le righe il cui dest_user contiene la stringa
#   CSV=altro.csv PARALLEL=8 ./preflight.sh
#
set -euo pipefail
cd "$(dirname "$0")"

CSV="${CSV:-mailboxes.csv}"
PARALLEL="${PARALLEL:-6}"
DST_HOST="${DST_HOST:-outlook.office365.com}"
STATS=0; CHECK_SRC=1; CHECK_DST=1; ONLY=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --stats)    STATS=1 ;;
    --src-only) CHECK_DST=0 ;;
    --dst-only) CHECK_SRC=0 ;;
    --only)     ONLY="${2:?--only richiede un valore}"; shift ;;
    -h|--help)  grep '^#' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Opzione sconosciuta: $1" >&2; exit 2 ;;
  esac
  shift
done

command -v curl >/dev/null || { echo "curl non trovato." >&2; exit 1; }
curl --version | grep -qi imaps || { echo "Il tuo curl non supporta IMAPS." >&2; exit 1; }
[[ -f "$CSV" ]] || { echo "File CSV '$CSV' non trovato. Copia mailboxes.csv.example -> $CSV" >&2; exit 1; }

ts="$(date '+%Y%m%d-%H%M%S')"
LOG_DIR="logs/preflight-$ts"
mkdir -p "$LOG_DIR"
summary="$LOG_DIR/_summary.tsv"
: > "$summary"
export LOG_DIR DST_HOST STATS CHECK_SRC CHECK_DST summary

# ---------------------------------------------------------------------------
# 1) TOOL CHECK
# ---------------------------------------------------------------------------
echo "===================== 1. TOOL ======================="
have_imapsync=0; have_mbsync=0
if command -v imapsync >/dev/null; then have_imapsync=1; echo "  [OK]   imapsync presente  -> strada DIRETTA (migrate.sh) disponibile"
else echo "  [--]   imapsync assente    -> per la strada diretta: brew install imapsync"; fi
if command -v mbsync   >/dev/null; then have_mbsync=1;   echo "  [OK]   mbsync presente    -> strada BACKUP LOCALE (backup.sh/restore.sh) disponibile"
else echo "  [--]   mbsync assente      -> per il backup locale: brew install isync"; fi

# ---------------------------------------------------------------------------
# 2) CSV CHECK (struttura, campi, email, duplicati) — fatto in sequenza
# ---------------------------------------------------------------------------
echo
echo "===================== 2. CSV ========================"
seen_dest=""   # lista compatibile bash 3.2 (macOS): "<a@x><b@y>"
csv_errors=0
rows=()
lineno=0
while IFS= read -r line || [[ -n "$line" ]]; do
  ((lineno++))
  line="${line%$'\r'}"
  [[ -z "${line// }" ]] && continue
  [[ "${line#\#}" != "$line" ]] && continue

  # conta i campi
  nfields=$(awk -F';' '{print NF}' <<< "$line")
  IFS=';' read -r s_host s_user s_pass d_user d_pass <<< "$line"
  s_host="$(echo "$s_host" | xargs)"; s_user="$(echo "$s_user" | xargs)"
  d_user="$(echo "$d_user" | xargs)"

  err=""
  [[ "$nfields" -ne 5 ]] && err+="campi=$nfields(att.5) "
  [[ -z "$s_host" ]] && err+="src_host-vuoto "
  [[ -z "$s_user" ]] && err+="src_user-vuoto "
  [[ -z "${s_pass// }" ]] && err+="src_pass-vuota "
  [[ -z "$d_user" ]] && err+="dst_user-vuoto "
  [[ -z "${d_pass// }" ]] && err+="dst_pass-vuota "
  [[ "$d_user" != *@*.* ]] && err+="dst_user-non-email "
  if [[ -n "$d_user" ]]; then
    case "$seen_dest" in
      *"<$d_user>"*) err+="dst_user-DUPLICATO " ;;
      *) seen_dest="$seen_dest<$d_user>" ;;
    esac
  fi

  if [[ -n "$err" ]]; then
    echo "  [ERR]  riga $lineno: $err"
    ((csv_errors++))
  fi
  rows+=("$line")
done < "$CSV"

if [[ "$csv_errors" -eq 0 ]]; then
  echo "  [OK]   ${#rows[@]} righe, struttura valida, nessun duplicato"
else
  echo "  --> $csv_errors riga/e con problemi: correggi $CSV prima di procedere."
fi

# ---------------------------------------------------------------------------
# 3+4+5) LOGIN + STATS per casella (in parallelo)
# ---------------------------------------------------------------------------
echo
echo "============== 3-5. LOGIN / STATISTICHE =============="
echo "  (src=sorgente  dst=365  fld=cartelle  msg=messaggi INBOX)"

# test login + opz. statistiche su un lato. Stampa: "STATO|FLD|MSG"
probe_side() {
  local host="$1" user="$2" pass="$3" tag="$4" log="$5"
  local out rc folders="-" msgs="-"
  out="$(curl -sS --max-time 40 --url "imaps://$host:993/" --user "$user:$pass" 2>>"$log")"; rc=$?
  if [[ $rc -ne 0 ]]; then
    case $rc in
      67) echo "FAIL:auth|-|-" ;;
      28) echo "FAIL:timeout|-|-" ;;
      6)  echo "FAIL:dns|-|-" ;;
      7)  echo "FAIL:connect|-|-" ;;
      35|60|58|59|77) echo "FAIL:tls|-|-" ;;
      *)  echo "FAIL:rc$rc|-|-" ;;
    esac
    return
  fi
  if [[ "$STATS" == "1" ]]; then
    folders="$(grep -c '^\* LIST' <<< "$out" 2>/dev/null || echo '?')"
    local st
    st="$(curl -sS --max-time 40 --url "imaps://$host:993" --user "$user:$pass" \
          -X "STATUS INBOX (MESSAGES)" 2>>"$log" || true)"
    msgs="$(grep -oE 'MESSAGES [0-9]+' <<< "$st" | grep -oE '[0-9]+' | head -1)"
    [[ -z "$msgs" ]] && msgs="?"
  fi
  echo "OK|$folders|$msgs"
}
export -f probe_side

check_row() {
  local line="$1"
  IFS=';' read -r s_host s_user s_pass d_user d_pass <<< "$line"
  s_host="$(echo "$s_host" | xargs)"; s_user="$(echo "$s_user" | xargs)"
  d_user="$(echo "$d_user" | xargs)"
  s_pass="${s_pass# }"; s_pass="${s_pass% }"
  d_pass="${d_pass# }"; d_pass="${d_pass% }"

  [[ -z "$d_user" ]] && return 0
  [[ -n "$ONLY" && "$d_user" != *"$ONLY"* ]] && return 0

  local safe; safe="$(printf '%s' "$d_user" | tr -c 'A-Za-z0-9._@-' '_')"
  local log="$LOG_DIR/${safe}.log"

  local s_stat="skip" s_fld="-" s_msg="-" d_stat="skip" d_fld="-" d_msg="-" r
  if [[ "$CHECK_SRC" == "1" ]]; then
    r="$(probe_side "$s_host" "$s_user" "$s_pass" src "$log")"
    s_stat="${r%%|*}"; r="${r#*|}"; s_fld="${r%%|*}"; s_msg="${r#*|}"
  fi
  if [[ "$CHECK_DST" == "1" ]]; then
    r="$(probe_side "$DST_HOST" "$d_user" "$d_pass" dst "$log")"
    d_stat="${r%%|*}"; r="${r#*|}"; d_fld="${r%%|*}"; d_msg="${r#*|}"
  fi

  local verdict="OK"
  [[ "$s_stat" == FAIL* || "$d_stat" == FAIL* ]] && verdict="FAIL"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$verdict" "$d_user" "$s_stat" "$s_fld" "$s_msg" "$d_stat" "$d_fld" "$d_msg" >> "$summary"
}
export -f check_row
export ONLY

printf '%s\n' "${rows[@]}" | xargs -I{} -P "$PARALLEL" bash -c 'check_row "$@"' _ {}

# ---------------------------------------------------------------------------
# RIEPILOGO
# ---------------------------------------------------------------------------
echo
{
  printf 'ESITO\tCASELLA\tSRC\ts_fld\ts_msg\tDST\td_fld\td_msg\n'
  sort "$summary"
} | column -t -s $'\t'

echo "------------------------------------------------------"
ok=$(grep -c '^OK'   "$summary" 2>/dev/null || true)
ko=$(grep -c '^FAIL' "$summary" 2>/dev/null || true)
src_fail=$(awk -F'\t' '$3 ~ /^FAIL/' "$summary" | wc -l | xargs)
dst_fail=$(awk -F'\t' '$6 ~ /^FAIL/' "$summary" | wc -l | xargs)

echo "Caselle OK: ${ok:-0}   FAIL: ${ko:-0}    (login falliti  src: $src_fail  /  365: $dst_fail)"
echo "Tool: imapsync=$([[ $have_imapsync == 1 ]] && echo si || echo NO)  mbsync=$([[ $have_mbsync == 1 ]] && echo si || echo NO)"
echo "Dettaglio errori per casella: $LOG_DIR/<casella>.log"
echo
if [[ "$csv_errors" -gt 0 || "${ko:-0}" -gt 0 ]]; then
  echo ">> Ci sono problemi da risolvere prima di lanciare la migrazione."
  exit 1
else
  echo ">> Tutto verde. Strade disponibili:"
  [[ $have_imapsync == 1 ]] && echo "     diretta:        ./migrate.sh"
  [[ $have_mbsync   == 1 ]] && echo "     backup+import:  ./backup.sh  poi  ./restore.sh"
  exit 0
fi

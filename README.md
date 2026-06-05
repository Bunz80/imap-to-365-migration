# imap-to-365-migration

Toolkit bash per migrare la posta da un server **IMAP** (cPanel, Plesk, Aruba, Dovecot…) verso **Microsoft 365**.

Scegli **una** delle due strade qui sotto: ogni blocco è completo e autosufficiente, dall'inizio alla fine.

| Strada | Quando usarla | Vai a |
|---|---|---|
| 🟦 **A — Diretta** | Sorgente e 365 raggiungibili insieme. Più veloce, meno passaggi. | [↓ Strada A](#-strada-a--migrazione-diretta-imapsync) |
| 🟩 **B — Backup + import** | Vuoi una copia di sicurezza locale e importare con calma, anche dopo aver spento la sorgente. | [↓ Strada B](#-strada-b--backup-locale--import-mbsync) |

> Entrambe sono **incrementali** (rilanciabili: copiano solo le novità) e **non cancellano mai** nulla.

---

## 🟦 Strada A — Migrazione diretta (imapsync)

Tutto ciò che serve per la migrazione diretta sorgente → 365.

<details open>
<summary><b>1. Installa lo strumento</b></summary>

```bash
brew install imapsync
# curl con IMAPS (per il preflight) è già presente su macOS
```
</details>

<details open>
<summary><b>2. Prepara Microsoft 365</b> (una volta, nel tenant)</summary>

1. **IMAP abilitato** sulle caselle:
   ```powershell
   Set-CASMailbox -Identity utente@dominio -ImapEnabled $true
   ```
2. **App password** per ogni casella (o auth basic IMAP consentita / eccezione Conditional Access).
3. Caselle 365 **già create** con licenza e quota sufficienti.
</details>

<details open>
<summary><b>3. Compila il CSV</b></summary>

```bash
cp mailboxes.csv.example mailboxes.csv
```
Una riga per casella, separatore `;` (le password possono contenere virgole):
```
# source_host ; source_user ; source_password ; dest_user(365) ; dest_password(365)
mail.vecchio.it ; mario@vecchio.it ; PassVecchia ; mario@nuovo.it ; AppPassword365
```
`mailboxes.csv` è in `.gitignore`: le password non finiscono mai nel repository.
</details>

<details open>
<summary><b>4. Verifica (pre-volo)</b></summary>

```bash
./preflight.sh            # tool, CSV valido, login sorgente + 365
./preflight.sh --stats    # + conteggio cartelle e messaggi per lato
```
Risolvi eventuali `FAIL` (ti dice il lato e il motivo: `auth`, `dns`, `connect`, `tls`, `timeout`) prima di procedere.
</details>

<details open>
<summary><b>5. Migra</b></summary>

```bash
./migrate.sh --dry        # connessione + elenco cartelle, NON copia nulla
./migrate.sh --test       # migra solo la PRIMA casella (prova reale)
./migrate.sh              # migrazione completa di tutte le caselle
./migrate.sh --only info@ # solo le caselle il cui dest_user contiene la stringa
```
Opzioni: `PARALLEL=4` (caselle in parallelo, tieni basso — 365 fa throttling), `RETRIES=2`, `CSV=altro.csv`.
</details>

<details open>
<summary><b>6. Cut-over</b></summary>

1. Rilancia `./migrate.sh` per recuperare il delta finale (è incrementale).
2. Aggiorna i record **MX** del dominio verso Microsoft 365.
3. Riconfigura i client sui nuovi account 365.
</details>

---

## 🟩 Strada B — Backup locale + import (mbsync)

Tutto ciò che serve per scaricare in locale e importare quando vuoi.

<details open>
<summary><b>1. Installa lo strumento</b></summary>

```bash
brew install isync   # fornisce il comando 'mbsync'
# curl con IMAPS (per il preflight) è già presente su macOS
```
</details>

<details open>
<summary><b>2. Prepara Microsoft 365</b> (una volta, nel tenant)</summary>

1. **IMAP abilitato** sulle caselle:
   ```powershell
   Set-CASMailbox -Identity utente@dominio -ImapEnabled $true
   ```
2. **App password** per ogni casella (o auth basic IMAP consentita / eccezione Conditional Access).
3. Caselle 365 **già create** con licenza e quota sufficienti.
</details>

<details open>
<summary><b>3. Compila il CSV</b></summary>

```bash
cp mailboxes.csv.example mailboxes.csv
```
Una riga per casella, separatore `;` (le password possono contenere virgole):
```
# source_host ; source_user ; source_password ; dest_user(365) ; dest_password(365)
mail.vecchio.it ; mario@vecchio.it ; PassVecchia ; mario@nuovo.it ; AppPassword365
```
`mailboxes.csv` è in `.gitignore`: le password non finiscono mai nel repository.
</details>

<details open>
<summary><b>4. Verifica (pre-volo)</b></summary>

```bash
./preflight.sh --src-only   # prima del backup: verifica solo la sorgente
./preflight.sh --dst-only   # prima del restore: verifica solo 365
```
Risolvi eventuali `FAIL` (ti dice il lato e il motivo) prima di procedere.
</details>

<details open>
<summary><b>5. Backup locale</b></summary>

```bash
./backup.sh               # sorgente -> ./backup/<utente>/ (Maildir, incrementale)
./backup.sh --only info@  # solo alcune caselle
```
Ora hai una copia di sicurezza locale: la sorgente può anche essere spenta.
Su disco esterno: `BACKUP_DIR=/Volumes/Disco/mail ./backup.sh`.
</details>

<details open>
<summary><b>6. Import su 365</b></summary>

```bash
./restore.sh              # ./backup/<utente>/ -> Microsoft 365 (incrementale)
./restore.sh --only info@ # solo alcune caselle
```
Usa lo stesso `BACKUP_DIR` del backup se l'hai cambiato.
</details>

<details open>
<summary><b>7. Cut-over</b></summary>

1. Ultimo `./backup.sh` (delta finale) seguito da `./restore.sh`.
2. Aggiorna i record **MX** del dominio verso Microsoft 365.
3. Riconfigura i client sui nuovi account 365.
</details>

---

## Riferimento

<details>
<summary><b>Variabili d'ambiente</b></summary>

| Variabile | Default | Dove | Significato |
|---|---|---|---|
| `CSV` | `mailboxes.csv` | tutti | File di input |
| `PARALLEL` | `4` (migrate) / `6` (preflight) | migrate, preflight | Caselle in parallelo. **Tieni basso**: 365 fa throttling |
| `RETRIES` | `2` | migrate | Tentativi per casella |
| `BACKUP_DIR` | `./backup` | backup, restore | Cartella della copia locale |
| `DST_HOST` | `outlook.office365.com` | tutti | Host IMAP di destinazione |
</details>

<details>
<summary><b>File del toolkit</b></summary>

| File | Ruolo |
|---|---|
| `preflight.sh` | Verifica completa: tool, CSV, login src+365, statistiche |
| `migrate.sh` | Runner batch della migrazione diretta (parallelismo, retry, log) |
| `sync-one.sh` | Migrazione di una singola casella (usabile anche a mano) |
| `backup.sh` | Scarica le caselle in copia locale Maildir |
| `restore.sh` | Importa la copia locale su Microsoft 365 |
| `mailboxes.csv.example` | Formato del file di input |

I log di ogni esecuzione finiscono in `logs/<tipo>-<timestamp>/`, un file per casella.
</details>

<details>
<summary><b>Sicurezza</b></summary>

- `mailboxes.csv`, `logs/`, `backup/` e i file `*.mbsyncrc` sono **esclusi dal repository** (`.gitignore`).
- Nessuno script cancella posta: `imapsync` non usa `--delete*`, `mbsync` usa `Expunge None`.
- Tratta `mailboxes.csv` come un file di credenziali: permessi ristretti e niente condivisione.
</details>

# imap-to-365-migration

Toolkit bash per migrare la posta da un server **IMAP** (cPanel, Plesk, Aruba, Dovecot…) verso **Microsoft 365**.

Due strade, lo stesso file di input:

- **Diretta** — sorgente → 365 in un colpo (`imapsync`).
- **Backup locale + import differito** — sorgente → copia locale Maildir → 365 (`mbsync`). Ti lascia una copia di sicurezza indipendente e ti permette di importare con calma anche dopo che la sorgente è stata spenta.

Tutti gli script sono **incrementali** (puoi rilanciarli: copiano solo le novità) e **non cancellano mai** nulla.

---

## Prerequisiti

```bash
brew install imapsync   # per la strada diretta
brew install isync      # per il backup locale (fornisce 'mbsync')
# curl con IMAPS è già presente su macOS — serve per preflight.sh
```

### Lato Microsoft 365 (da fare nel tenant, una volta)
1. **IMAP abilitato** sulle caselle: `Set-CASMailbox -Identity utente@dominio -ImapEnabled $true`.
2. **App password** per ogni casella (o auth basic IMAP consentita dal tenant / eccezione di Conditional Access).
3. Caselle 365 **già create** con licenza e quota sufficienti.

---

## Configurazione

Copia l'esempio e compilalo (una riga per casella, separatore `;`):

```bash
cp mailboxes.csv.example mailboxes.csv
```

```
# source_host ; source_user ; source_password ; dest_user(365) ; dest_password(365)
mail.vecchio.it ; mario@vecchio.it ; PassVecchia ; mario@nuovo.it ; AppPassword365
```

> `mailboxes.csv` è in `.gitignore`: le password **non** finiscono mai nel repository.

---

## Uso

### 1. Verifica pre-volo (sempre, prima di tutto)

```bash
./preflight.sh            # tool installati, CSV valido, login sorgente + 365
./preflight.sh --stats    # + conteggio cartelle e messaggi per lato
./preflight.sh --src-only # solo sorgente (prima del backup)
./preflight.sh --dst-only # solo 365 (prima del restore)
```

Controlla: tool presenti, struttura CSV (5 campi, email valide, nessun duplicato), login IMAP **lato per lato** (così sai esattamente chi fallisce: `auth`, `dns`, `connect`, `tls`, `timeout`).

### 2A. Strada diretta (imapsync)

```bash
./migrate.sh --dry        # connessione + elenco cartelle, NON copia nulla
./migrate.sh --test       # migra solo la PRIMA casella (prova reale)
./migrate.sh              # migrazione completa di tutte le caselle
./migrate.sh --only info@ # solo le caselle il cui dest_user contiene la stringa
```

### 2B. Strada backup locale + import (mbsync)

```bash
./backup.sh               # sorgente -> ./backup/<utente>/ (Maildir, incrementale)
                          # ora hai una copia locale: la sorgente può spegnersi
./restore.sh              # ./backup/<utente>/ -> Microsoft 365 (incrementale)
```

Backup su disco esterno: `BACKUP_DIR=/Volumes/Disco/mail ./backup.sh` (e idem per `restore.sh`).

---

## Cut-over (passaggio definitivo)

Essendo tutto incrementale, il giorno del passaggio:

1. Fai un ultimo giro per recuperare il delta (`./migrate.sh` oppure `./backup.sh` + `./restore.sh`).
2. Aggiorna i record **MX** del dominio verso Microsoft 365.
3. Riconfigura i client dei clienti sui nuovi account 365.

---

## Opzioni utili (variabili d'ambiente)

| Variabile | Default | Dove | Significato |
|---|---|---|---|
| `CSV` | `mailboxes.csv` | tutti | File di input |
| `PARALLEL` | `4` (migrate) / `6` (preflight) | migrate, preflight | Caselle in parallelo. **Tieni basso**: 365 fa throttling |
| `RETRIES` | `2` | migrate | Tentativi per casella |
| `BACKUP_DIR` | `./backup` | backup, restore | Cartella della copia locale |
| `DST_HOST` | `outlook.office365.com` | tutti | Host IMAP di destinazione |

---

## File del toolkit

| File | Ruolo |
|---|---|
| `preflight.sh` | Verifica completa: tool, CSV, login src+365, statistiche |
| `migrate.sh` | Runner batch della migrazione diretta (parallelismo, retry, log) |
| `sync-one.sh` | Migrazione di una singola casella (usabile anche a mano) |
| `backup.sh` | Scarica le caselle in copia locale Maildir |
| `restore.sh` | Importa la copia locale su Microsoft 365 |
| `mailboxes.csv.example` | Formato del file di input |

I log di ogni esecuzione finiscono in `logs/<tipo>-<timestamp>/`, con un file per casella.

---

## Note di sicurezza

- `mailboxes.csv`, `logs/`, `backup/` e i file `*.mbsyncrc` sono **esclusi dal repository** (`.gitignore`).
- Nessuno script cancella posta: `imapsync` non usa `--delete*`, `mbsync` usa `Expunge None`.
- Tratta `mailboxes.csv` come un file di credenziali: permessi ristretti e niente condivisione.

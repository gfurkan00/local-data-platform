# Piattaforma dati locale — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

> **Metodo già deciso:** superpowers:executing-plans in questa chat, senza subagenti e
> senza worktree (lo state di Terraform è locale alla cartella). Branch di lavoro:
> `feature/local-data-platform`. L'unica review è quella prima del push prevista dal
> `CLAUDE.md` del progetto.

**Goal:** con `make up` distribuire in locale MinIO e PostgreSQL via Terraform, con dati
persistenti, e dimostrarlo con `make verify` e `make test-persistence`.

**Architecture:** due state Terraform applicati in sequenza. `infra/` crea rete, volumi e
container con il provider Docker; `config/` legge gli output di `infra/` con
`terraform_remote_state` e crea bucket, utenti e database con i provider MinIO e
PostgreSQL. Un Makefile è l'unica interfaccia, usata allo stesso modo da una persona e
dalla pipeline.

**Tech Stack:** Terraform, Docker, GNU Make, bash, curl, GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-11-24-local-data-platform-design.md`

## Global Constraints

- Terraform `>= 1.15.0` nel codice; la CI usa esattamente `1.15.7`.
- Provider a versione esatta: `kreuzwerker/docker = 4.7.0`, `aminueza/minio = 3.47.0`,
  `cyrilgdn/postgresql = 1.27.0`, `hashicorp/random = 3.9.1`.
- Lock file committati per `linux_amd64`, `linux_arm64`, `darwin_amd64`, `darwin_arm64`;
  ogni `init` usa `-lockfile=readonly`.
- Immagine MinIO: `cgr.dev/chainguard/minio@sha256:f2e56aceb4d38ad9b05c901270946e2353b19f86ba4396f25cf75b15b455b38c`
  (MinIO `RELEASE.2026-11-23T00-10-37Z`).
- Immagine PostgreSQL: `postgres:17.12@sha256:87c8b42f423b45d5247e6aa8fdb2e7762fec164c68a50fe3eb07e7bfcaf4dbcf`.
- Porte 9000, 9001 e 5432 pubblicate solo su `127.0.0.1`.
- Bucket: `data-bucket`.
- Nessun segreto nel repository: nessuna password scritta in un file tracciato;
  `*.tfstate*` e `*.tfvars` ignorati da git.
- Nessun segreto sulla riga di comando: curl li riceve con `--config -`, psql con la
  variabile d'ambiente `PGPASSWORD`.
- Dipendenze sull'host per usare lo stack: `docker`, `terraform`, `make`, `bash`, `curl`.
  Niente `jq`, `psql`, `mc`, `aws`.
- Codice, commenti e commit in inglese (Conventional Commits, nessun trailer AI);
  README e documenti in italiano.
- Ogni scelta non ovvia ha un commento di una riga con il motivo nel codice e una voce
  nel README.
- Mai commit su `main`; un commit per task.

## Review Focus

Condizioni che il design implica ma non nomina, dalla più probabile:

1. **Porta già occupata sull'host** (5432 è il caso tipico): `make up` deve fallire con un
   errore che nomina la porta, e un override in `infra/terraform.tfvars` deve bastare a
   ripartire. Test nel Task 2.
2. **`make up` eseguito due volte:** la seconda volta non cambia nulla. Test nel Task 4
   (`make plan`).
3. **`make verify` a stack assente o spento:** esce con codice 1 in pochi secondi, con un
   messaggio leggibile e senza restare appeso. Test nei Task 1 e 4.
4. **`make destroy` dopo `make down`,** cioè senza container in esecuzione, e poi
   `make up` da zero. Test nel Task 4.
5. **Digest MinIO non più scaricabile:** l'immagine di ripiego deve funzionare cambiando
   solo la variabile. Test nel Task 7.

## File Structure

```
.gitignore                      state, tfvars e cartelle .terraform fuori da git
Makefile                        unica interfaccia: up, verify, down, destroy, ...
infra/
  versions.tf                   versione di Terraform e dei provider
  variables.tf                  immagini, porte, nomi, containers_enabled
  main.tf                       provider docker, rete
  minio.tf                      immagine, volume, password root, container
  postgres.tf                   immagine, volume, password superuser, container
  outputs.tf                    ciò che config/ e gli script leggono
  .terraform.lock.hcl
config/
  versions.tf
  variables.tf                  nome del bucket, dell'utente applicativo, dei database
  main.tf                       remote state di infra/, provider minio e postgresql
  minio.tf                      bucket, utente applicativo, policy
  postgres.tf                   ruoli, database, revoca di CONNECT a PUBLIC
  outputs.tf
  .terraform.lock.hcl
scripts/
  lib.sh                        funzioni condivise: output, check, s3, pg
  verify.sh                     controlli sullo stack in esecuzione
  test-persistence.sh           marcatore, down, up, rilettura
.tflint.hcl
.github/workflows/ci.yml
README.md
```

Nomi delle risorse Docker, con prefisso dalla variabile `project` (default `ldp`):
rete `ldp-net`; volumi `ldp-minio-data`, `ldp-postgres-data`; container `ldp-minio`,
`ldp-postgres`, con alias di rete `minio` e `postgres`.

---

### Task 1: Verifica che fallisce in modo leggibile

Il test prima dell'infrastruttura: `make verify` esiste e dice chiaramente che lo stack
non c'è.

**Files:**
- Create: `.gitignore`, `Makefile`, `scripts/lib.sh`, `scripts/verify.sh`

**Interfaces:**
- Consumes (contratto che i Task 2 e 3 devono rispettare), output di `infra/`:
  `network_name`, `minio_endpoint` (`host:porta`), `minio_console_url`,
  `postgres_image`, `minio_container_name`, `postgres_container_name`.
  Output di `config/`: `bucket_name`, `minio_app_access_key`, `minio_app_secret_key`,
  `orchestrator_db_name`, `orchestrator_db_password`, `warehouse_db_name`,
  `warehouse_db_password`. Il nome del ruolo coincide con il nome del database.
- Produces, target Make: `help` (default), `up`, `verify`, `down`, `destroy`, `status`,
  `credentials`.
- Produces, funzioni di `scripts/lib.sh`:

```
tf_out <infra|config> <output>   stampa il valore; se manca: "stack not deployed: run 'make up' first", exit 1
check <descrizione> <comando...> esegue; stampa "ok    <descrizione>" oppure "FAIL  <descrizione>" e lo stderr; conta i fallimenti
refute <descrizione> <comando...> come check, ma passa solo se il comando fallisce
s3 <GET|PUT|DELETE> <chiave> [corpo]  richiesta firmata come utente applicativo; fallisce con HTTP >= 400; GET stampa il corpo
s3_anon_status <chiave>          stampa lo stato HTTP di una GET non firmata
pg <orchestrator|warehouse> <orchestrator|warehouse> <sql>   psql come primo ruolo sul database del secondo
finish                           stampa "<n> checks, <m> failed"; exit 1 se m > 0
```

- [ ] **Step 1: `.gitignore`** con `.terraform/`, `*.tfstate`, `*.tfstate.*`, `*.tfvars`,
  `crash.log`.

- [ ] **Step 2: `scripts/lib.sh`** con le funzioni sopra. `s3` usa
  `curl --aws-sigv4 "aws:amz:us-east-1:s3"` con le credenziali passate su `--config -` e
  `--max-time 5`. `pg` esegue `psql -h postgres -v ON_ERROR_STOP=1 -At` con
  `docker run --rm --network <network_name> -e PGPASSWORD -e PGCONNECT_TIMEOUT=5 <postgres_image>`.
  Motivo da commentare: un `docker exec` passerebbe dal socket locale, che l'immagine
  ufficiale lascia senza password.

- [ ] **Step 3: `scripts/verify.sh`**, otto controlli in quest'ordine:

```
MinIO API answers on <minio_endpoint>            GET /minio/health/live -> 200
MinIO console answers on <minio_console_url>     GET / -> 200
<utente> writes, reads back and deletes an object in data-bucket
                                                 PUT verify/<epoch>-<pid>.txt, GET uguale al contenuto, DELETE
anonymous read of data-bucket is denied          s3_anon_status -> 403
orchestrator logs in to its own database         select current_user = orchestrator; create e drop di una tabella
orchestrator is refused by database warehouse    refute
warehouse logs in to its own database
warehouse is refused by database orchestrator    refute
```

  Tutti gli output si leggono all'inizio; tutti i controlli vengono eseguiti anche se
  uno fallisce.

- [ ] **Step 4: `Makefile`**
  - `up`: `init -input=false -lockfile=readonly` e `apply -auto-approve` su `infra/`, poi
    su `config/`.
  - `down`: `terraform -chdir=infra apply -auto-approve -var containers_enabled=false`.
  - `destroy`: `terraform -chdir=infra destroy -auto-approve`, poi rimozione di
    `config/terraform.tfstate*`. Commento con il motivo: gli oggetti di `config/` vivono
    nei volumi appena cancellati.
  - `status`: container e volumi con prefisso del progetto.
  - `credentials`: output sensibili dei due livelli, solo su richiesta esplicita.
  - `help`: elenco dei target con una riga di descrizione.

- [ ] **Step 5: verifica che fallisca**

Run: `time make verify; echo "exit=$?"`
Expected: `stack not deployed: run 'make up' first`, `exit=2` da make (codice 1 dallo
script), in meno di 5 secondi.

- [ ] **Step 6: commit** `feat: add make targets and verification script`

---

### Task 2: Livello infra

**Files:**
- Create: `infra/versions.tf`, `infra/variables.tf`, `infra/main.tf`, `infra/minio.tf`,
  `infra/postgres.tf`, `infra/outputs.tf`, `infra/.terraform.lock.hcl`

**Interfaces:**
- Produces, variabili (tutte con `type` e `description`):

| Variabile | Default |
|---|---|
| `project` | `"ldp"` |
| `containers_enabled` | `true` |
| `bind_address` | `"127.0.0.1"` |
| `minio_image` | digest Chainguard dai Global Constraints |
| `postgres_image` | riferimento PostgreSQL dai Global Constraints |
| `minio_api_port`, `minio_console_port`, `postgres_port` | `9000`, `9001`, `5432` |
| `minio_root_user` | `"ldpadmin"` |
| `postgres_superuser` | `"postgres"` |

- Produces, output: quelli elencati nel Task 1, più `minio_root_user`,
  `minio_root_password` (sensitive), `postgres_host`, `postgres_port`,
  `postgres_superuser`, `postgres_superuser_password` (sensitive).
- Produces, risorse: `docker_network.this`, `docker_volume.minio`,
  `docker_volume.postgres`, `docker_image.minio`, `docker_image.postgres`,
  `random_password.minio_root`, `random_password.postgres_superuser`,
  `docker_container.minio`, `docker_container.postgres` (entrambi con
  `count = var.containers_enabled ? 1 : 0`).

- [ ] **Step 1: scrivi il test** come comandi da eseguire dopo l'apply:

```bash
docker inspect -f '{{.Name}} {{.State.Health.Status}}' ldp-minio ldp-postgres
# /ldp-minio healthy
# /ldp-postgres healthy
docker port ldp-minio; docker port ldp-postgres
# solo 127.0.0.1:9000, 127.0.0.1:9001, 127.0.0.1:5432
docker inspect -f '{{range .Mounts}}{{.Name}}:{{.Destination}}{{end}}' ldp-minio ldp-postgres
# ldp-minio-data:/data
# ldp-postgres-data:/var/lib/postgresql/data
curl -fsS -o /dev/null -w '%{http_code}\n' http://127.0.0.1:9000/minio/health/live   # 200
curl -fsS -o /dev/null -w '%{http_code}\n' http://127.0.0.1:9001/                    # 200
```

- [ ] **Step 2: eseguilo ora.** Expected: `No such object: ldp-minio`.

- [ ] **Step 3: `versions.tf`, `variables.tf`, `main.tf`, `outputs.tf`.** Rete bridge
  senza `internal`. Password con `random_password` di 32 caratteri, `special = false`:
  niente caratteri da proteggere in shell o URL.

- [ ] **Step 4: `minio.tf` e `postgres.tf`.** Valori fissati dal design:
  - immagini con `keep_locally = true`;
  - MinIO: `command = ["server", "/data", "--console-address", ":9001"]`, volume su
    `/data`, healthcheck `["CMD", "mc", "ready", "local"]`;
  - PostgreSQL: volume su `/var/lib/postgresql/data`, healthcheck
    `["CMD-SHELL", "pg_isready -h 127.0.0.1 -U <superuser> -d postgres"]`, con il motivo
    del TCP in un commento;
  - entrambi: `wait = true`, `wait_timeout = 120`, healthcheck con intervallo `2s`,
    `restart = "unless-stopped"`, porte con `ip = var.bind_address`.

- [ ] **Step 5: lock file multipiattaforma**

Run: `terraform -chdir=infra providers lock -platform=linux_amd64 -platform=linux_arm64 -platform=darwin_amd64 -platform=darwin_arm64`

- [ ] **Step 6: apply e test**

Run: `terraform -chdir=infra init -input=false -lockfile=readonly && terraform -chdir=infra apply -input=false -auto-approve`, poi i comandi dello Step 1.
Expected: gli output indicati nei commenti dello Step 1.

- [ ] **Step 7: porta occupata (Review Focus 1)**

```bash
terraform -chdir=infra destroy -input=false -auto-approve
python3 -m http.server 5432 --bind 127.0.0.1 &   # occupa la porta
terraform -chdir=infra apply -input=false -auto-approve; echo "exit=$?"
# atteso: exit=1 e un errore che contiene "5432"
echo 'postgres_port = 55432' > infra/terraform.tfvars
terraform -chdir=infra apply -input=false -auto-approve
docker port ldp-postgres        # atteso: 5432/tcp -> 127.0.0.1:55432
kill %1; rm infra/terraform.tfvars
terraform -chdir=infra apply -input=false -auto-approve   # torna a 5432
```

  Se l'errore di Docker non nomina la porta, aggiungi il caso ai limiti noti del README
  invece di mascherarlo.

- [ ] **Step 8: commit** `feat: add infra layer for network, volumes and containers`

---

### Task 3: Livello config

**Files:**
- Create: `config/versions.tf`, `config/variables.tf`, `config/main.tf`,
  `config/minio.tf`, `config/postgres.tf`, `config/outputs.tf`,
  `config/.terraform.lock.hcl`

**Interfaces:**
- Consumes: output di `infra/` tramite
  `data.terraform_remote_state.infra` (backend `local`, path `../infra/terraform.tfstate`).
- Produces, variabili: `bucket_name` (`"data-bucket"`), `minio_app_user` (`"pipeline"`),
  `orchestrator_db_name` (`"orchestrator"`), `warehouse_db_name` (`"warehouse"`).
- Produces, output: quelli di `config/` elencati nel Task 1.
- Produces, risorse: `minio_s3_bucket.data`, `random_password.minio_app`,
  `minio_iam_user.app`, `minio_iam_policy.app`, `minio_iam_user_policy_attachment.app`;
  con `for_each` su `local.databases = { orchestrator = ..., warehouse = ... }`:
  `random_password.db`, `postgresql_role.db`, `postgresql_database.db`,
  `postgresql_grant.revoke_public`.

- [ ] **Step 1: il test è `make verify`** (Task 1). Eseguilo ora.
  Expected: `stack not deployed: run 'make up' first`.

- [ ] **Step 2: `versions.tf`, `variables.tf`, `main.tf`.** Provider `minio` con
  `minio_ssl = false`; provider `postgresql` con `sslmode = "disable"`,
  `superuser = true`, `connect_timeout = 15`. Motivo da commentare: traffico solo su
  loopback, TLS tra i limiti noti.

- [ ] **Step 3: `minio.tf`.** Bucket privato, `force_destroy = false`. Policy
  dell'utente applicativo, e nient'altro:

| Risorsa | Azioni |
|---|---|
| `arn:aws:s3:::data-bucket` | `s3:ListBucket`, `s3:GetBucketLocation` |
| `arn:aws:s3:::data-bucket/*` | `s3:GetObject`, `s3:PutObject`, `s3:DeleteObject` |

- [ ] **Step 4: `postgres.tf`.** Ruolo con `login = true`; database con il ruolo come
  `owner`; `postgresql_grant` con `role = "public"`, `object_type = "database"`,
  `privileges = []`. Motivo da commentare: di default `PUBLIC` ha `CONNECT` su ogni
  database.

- [ ] **Step 5: `outputs.tf` e lock file** (stesso comando del Task 2, con
  `-chdir=config`).

- [ ] **Step 6: verifica**

Run: `make up && make verify; echo "exit=$?"`
Expected: otto righe `ok`, `8 checks, 0 failed`, `exit=0`.

- [ ] **Step 7: commit** `feat: add config layer for bucket, users and databases`

---

### Task 4: Ciclo di vita e persistenza

**Files:**
- Create: `scripts/test-persistence.sh`
- Modify: `Makefile` (target `plan` e `test-persistence`; correzioni a `down` e `destroy`
  se i test le richiedono)

**Interfaces:**
- Consumes: funzioni di `scripts/lib.sh`, target `up` e `down`.
- Produces: `make plan` (`terraform plan -detailed-exitcode` sui due livelli, fallisce se
  c'è qualcosa da cambiare) e `make test-persistence`.

- [ ] **Step 1: `scripts/test-persistence.sh`**, in quest'ordine:
  1. genera un token casuale; lo scrive nell'oggetto `persistence/marker.txt` e in una
     riga della tabella `persistence_marker` del database `warehouse`;
  2. salva gli ID dei due container;
  3. `make down`; controlla che i container non esistano e che i due volumi esistano;
  4. `make up`;
  5. controlla che oggetto e riga contengano il token e che gli ID dei container siano
     cambiati;
  6. rimuove oggetto e tabella.

  Una riga `ok`/`FAIL` per controllo, con `check` e `finish`.

- [ ] **Step 2: eseguilo prima di toccare il Makefile.**
  Expected: `make: *** No rule to make target 'test-persistence'`.

- [ ] **Step 3: aggiungi `plan` e `test-persistence` al Makefile.**

- [ ] **Step 4: idempotenza (Review Focus 2)**

Run: `make up && make plan; echo "exit=$?"`
Expected: `No changes` per entrambi i livelli, `exit=0`.

- [ ] **Step 5: persistenza**

Run: `make test-persistence; echo "exit=$?"`
Expected: tutte le righe `ok`, `0 failed`, `exit=0`.

- [ ] **Step 6: stack spento (Review Focus 3)**

Run: `make down && time make verify; echo "exit=$?"`
Expected: righe `FAIL`, uscita diversa da zero in meno di 60 secondi;
`docker ps -a --filter name=ldp- -q` vuoto; `docker volume ls -q --filter name=ldp-`
elenca due volumi.

- [ ] **Step 7: destroy senza container, poi da zero (Review Focus 4)**

Run: `make destroy; echo "exit=$?"`
Expected: `exit=0`; nessun volume o rete `ldp-`; `config/terraform.tfstate` assente.
Run: `make up && make verify`
Expected: `8 checks, 0 failed`.

- [ ] **Step 8: commit** `feat: add lifecycle targets and persistence test`

---

### Task 5: Controlli statici e pipeline

**Files:**
- Create: `.tflint.hcl`, `.github/workflows/ci.yml`
- Modify: `Makefile` (target `fmt` e `lint`)

**Interfaces:**
- Produces: `make fmt` (riscrive) e `make lint` (solo controlla). `make lint` esegue, in
  ordine: `terraform fmt -check -recursive`, `terraform validate` sui due livelli, tflint,
  trivy, shellcheck, actionlint. Gli ultimi quattro girano da immagini Docker, così in
  locale e in CI il controllo è lo stesso e non serve installare nulla.

Versioni da fissare, come `tag@digest` (digest letto con
`docker buildx imagetools inspect`):

| Strumento | Versione |
|---|---|
| `ghcr.io/terraform-linters/tflint` | `v0.66.0` |
| `aquasec/trivy` | `0.76.2` |
| `koalaman/shellcheck` | `v0.11.0` |
| `rhysd/actionlint` | `1.7.12` |
| `actions/checkout` | `v7.0.1`, commit `3d3c42e5aac5ba805825da76410c181273ba90b1` |
| `hashicorp/setup-terraform` | `v4.0.1`, commit `dfe3c3f87815947d99a8997f908cb6525fc44e9e` |

- [ ] **Step 1: esegui `make lint`.** Expected: `No rule to make target 'lint'`.

- [ ] **Step 2: `.tflint.hcl`** con il plugin `terraform`, `preset = "all"`.

- [ ] **Step 3: target `fmt` e `lint`.** trivy:
  `fs --scanners misconfig,secret --exit-code 1`, escludendo `.terraform/` e i file di
  state. Lo scanner dei segreti è il controllo che sostiene "nessun segreto nel
  repository".

- [ ] **Step 4: `make lint` deve passare.** Correggi ciò che segnala; non disattivare
  regole senza un commento con il motivo.

- [ ] **Step 5: il lint deve saper fallire.** Aggiungi una variabile inutilizzata a
  `infra/variables.tf`, esegui `make lint`, attendi un errore di tflint, poi annulla la
  modifica.

- [ ] **Step 6: `.github/workflows/ci.yml`**
  - trigger: `pull_request`, `push` su `main`, `workflow_dispatch`;
  - `permissions: contents: read`; `concurrency` per ref;
  - runner `ubuntu-24.04`; action fissate per commit, con la versione in commento;
  - job `static`: checkout, setup-terraform `1.15.7` con `terraform_wrapper: false`,
    `make lint`;
  - job `integration`, dopo `static`: `make up`, `make verify`, `make plan`,
    `make test-persistence`, `make verify`; in caso di errore `make status` e i log dei
    due container; sempre, alla fine, `make destroy`.

- [ ] **Step 7: `make lint`** di nuovo, ora con actionlint sul workflow. Expected: exit 0.

- [ ] **Step 8: commit** `ci: add static checks and integration pipeline`

La pipeline gira solo dopo il push: il remote `origin` esiste
(`gfurkan00/local-data-platform`, privato) ma il branch di lavoro è ancora locale. Fino
alla prima PR il workflow è validato solo da actionlint: va detto all'utente, e il README
va aggiornato con l'esito della prima esecuzione.

---

### Task 6: README

**Files:**
- Create: `README.md`

- [ ] **Step 1: `README.md`** in italiano, con queste sezioni in quest'ordine:
  1. Cosa fa
  2. Avvio rapido: prerequisiti, `make up`, `make verify`, `make credentials`, indirizzi
  3. Architettura, con lo schema del design
  4. Comandi
  5. Scelte e motivazioni, dalla tabella del design
  6. Assunzioni: tabella "assunzione | frase del testo che la giustifica"
  7. Immagine MinIO: cosa è stato verificato, alternative, come cambiarla
  8. Verifica e persistenza, con l'output reale dei Task 3 e 4
  9. Pipeline
  10. Limiti noti
  11. Uso dell'IA
  12. Prossimi passi: monitoraggio

  Assunzioni da includere, ognuna con la citazione letterale:

| Assunzione | Frase del testo |
|---|---|
| L'orchestratore non viene installato | «un'istanza di PostgreSQL che servirà sia per archiviare i metadati di un orchestratore, sia per fungere da database di destinazione» |
| Terraform gestisce anche i container, senza docker-compose | «Il tuo codice dovrà gestire il ciclo di vita dei container, le reti interne e i volumi necessari» |
| Il comando unico è `make up` | «assicurando che il deployment sia riproducibile con un unico comando» |
| Porte pubblicate solo su localhost | «Sebbene l'esecuzione sia locale» |
| Un'istanza, due database | «Distribuisci un'istanza di PostgreSQL» |
| Il bucket lo crea Terraform | «Dovrai assicurare l'esistenza di un bucket chiamato data-bucket» |
| Volumi con nome | «le informazioni del database e i file sopravvivano alla distruzione e ricreazione dei container» |
| "Reti interne" è una rete bridge dedicata | «le reti interne» |

  Limiti noti da includere: password in chiaro nello state locale e nell'ambiente dei
  container; nessun TLS; nodo singolo, nessun backup; disponibilità futura del digest
  Chainguard non garantita da contratto; pipeline non ancora eseguita su GitHub (voce da
  togliere dopo la prima PR); `make destroy` non rimuove le immagini.

- [ ] **Step 2: controllo.** Ogni comando citato nel README è stato eseguito nei task
  precedenti; ogni percorso citato esiste (`ls`); `make lint` passa.

- [ ] **Step 3: commit** `docs: add README`

---

### Task 7: Prova finale da zero

**Files:** nessuno, salvo correzioni emerse dai test.

- [ ] **Step 1: immagine di ripiego (Review Focus 5)**

```bash
make destroy
echo 'minio_image = "pgsty/silo:RELEASE.2026-11-12T00-00-00Z"' > infra/terraform.tfvars
make up && make verify        # atteso: 8 checks, 0 failed
make destroy && rm infra/terraform.tfvars
```

  Se fallisce, il README non deve dire che il ripiego funziona senza modifiche.

- [ ] **Step 2: da zero**

Run: `docker ps -a --filter name=ldp- -q; docker volume ls -q --filter name=ldp-; docker network ls -q --filter name=ldp-`
Expected: nessuna riga.

- [ ] **Step 3: i criteri di completamento**

Run: `make up && make verify && make test-persistence && make plan && make lint`
Expected: `8 checks, 0 failed`; persistenza con `0 failed`; `No changes`; lint a exit 0.

- [ ] **Step 4: mostra all'utente** l'output integrale dello Step 3 e lo stato del
  branch (`git log --oneline main..HEAD`, `git status -sb`). Lo stack resta in
  esecuzione; `make down` lo spegne.

- [ ] **Step 5: commit** di eventuali correzioni, con messaggio specifico.

Dopo questo task: superpowers:finishing-a-development-branch e la review prima del
push prevista dal `CLAUDE.md`. Il push richiede la conferma esplicita dell'utente.

---

## Deviazioni in esecuzione

Il piano sopra è quello approvato. Durante l'esecuzione queste cose sono andate
diversamente; ognuna è stata decisa sul momento e riportata all'utente.

| Task | Deviazione | Motivo |
|---|---|---|
| 1 | `refute` richiede anche l'errore atteso: `refute <descrizione> <errore> <comando...>` | Un fallimento qualunque passerebbe anche a stack spento |
| 1 | `scripts/lib.sh` ha in più `load_outputs`, `db_name`, `db_password` e non usa array associativi | Evitare ripetizioni; compatibilità con bash 3.2 di macOS |
| 1 | `make destroy` cancella anche lo state di `infra/` | Il design dice che `destroy` rimuove lo state; sparisce l'ultima copia delle password |
| 2 | `infra/` ha in più l'output `project` | Serve a `make status` e `make logs` |
| 3 | `make verify` ha nove controlli, non otto: aggiunto "pipeline cannot create a bucket of its own", con l'helper `s3_raw` | Nessun controllo previsto provava la policy limitata al bucket |
| 5 | `destroy_grace_seconds = 30` sui due container e un controllo in più in `make test-persistence`, che ne ha undici | Su `make down` PostgreSQL veniva ucciso e al riavvio faceva crash recovery: trovato nei log |
| 5 | Il workflow è stato scritto prima del primo `make lint` verde | actionlint fallisce se non esiste alcun workflow: i passi erano nell'ordine sbagliato |
| 5 | Target `make logs` in più | Il passo di diagnostica della pipeline non contiene nomi di container scritti a mano |
| 5 | shellcheck SC2034 disattivata sulla sola `load_outputs`, con il motivo in un commento | Le variabili sono lette dagli script che includono il file |
| 7 | La prova con l'immagine di ripiego è stata fatta prima del README | Il README riporta solo fatti verificati |
| 7 | In più: l'intera sequenza della pipeline eseguita in un clone pulito del branch | È la prova più vicina al runner che si può fare prima del push |

Dove il piano dice "8 checks" va letto 9; `make test-persistence` ne ha 11.

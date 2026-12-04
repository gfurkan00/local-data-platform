# Piattaforma dati locale

MinIO e PostgreSQL in locale, distribuiti e configurati interamente da Terraform con un
solo comando. È la consegna di una prova tecnica di architettura e infrastruttura: ogni
scelta è motivata qui sotto.

## 1. Cosa fa

- **MinIO**, archiviazione compatibile S3: API sulla porta 9000, console web sulla 9001,
  bucket `data-bucket` già creato e un utente applicativo che può usare solo quel bucket.
- **PostgreSQL 17**, un'istanza con due database: `orchestrator` per i metadati di un
  orchestratore e `warehouse` come destinazione dei dati. Ognuno ha il proprio utente, che
  non può entrare nell'altro.
- **Dati persistenti** su volumi Docker con nome: sopravvivono alla distruzione e
  ricreazione dei container.
- **Monitoraggio** con Prometheus, che raccoglie le metriche di MinIO e di PostgreSQL:
  interfaccia web sulla porta 9090.
- **Verifica automatica** dello stack e una **pipeline GitHub Actions** che ripete tutto
  il ciclo su un runner pulito.

## 2. Avvio rapido

Prerequisiti: Docker, Terraform 1.15 o successivo, GNU Make, bash e curl. Su Windows si
lavora dentro WSL2. Non serve altro: né `psql`, né `mc`, né `jq`.

```bash
make up            # crea tutto; circa 20 secondi con le immagini già scaricate
make verify        # controlla che tutto risponda e che i permessi siano quelli attesi
make credentials   # stampa indirizzi, utenti e password generate
```

| Servizio | Indirizzo |
|---|---|
| MinIO, API S3 | `http://127.0.0.1:9000` |
| MinIO, console web | `http://127.0.0.1:9001` |
| PostgreSQL | `127.0.0.1:5432` |
| Prometheus | `http://127.0.0.1:9090` |

Se una porta è già occupata, `make up` fallisce con l'errore di Docker che la nomina
(`failed to bind host port 127.0.0.1:5432/tcp: address already in use`). Basta creare
`infra/terraform.tfvars` con la porta alternativa, per esempio `postgres_port = 55432`, e
rilanciare `make up`. Il file è ignorato da git e vale per tutti i comandi. La porta di
Prometheus si cambia allo stesso modo, con `prometheus_port` in
`monitoring/terraform.tfvars`.

## 3. Architettura

```
                               host, solo su 127.0.0.1
      :9000 API S3  :9001 console          :5432                  :9090
           │             │                   │                      │
    ┌──────┴─────────────┴─────┐   ┌─────────┴────────┐   ┌─────────┴────────┐
    │ ldp-minio                │   │ ldp-postgres     │   │ ldp-prometheus   │
    │ nome sulla rete: minio   │   │ nome sulla rete: │   │ nome sulla rete: │
    │                          │   │ postgres         │   │ prometheus       │
    └────────────┬─────────────┘   └─────────┬────────┘   └─────────┬────────┘
                 └─────────────── rete bridge ldp-net ──────────────┘
      volume ldp-minio-data     volume ldp-postgres-data   volume ldp-prometheus-data
```

Sulla stessa rete c'è un quarto container senza porte pubblicate, `ldp-postgres-exporter`:
legge le statistiche di PostgreSQL e le espone come metriche. Prometheus raccoglie ogni
15 secondi le metriche da `minio:9000` e da `postgres-exporter:9187`.

Terraform lavora su tre livelli, ognuno con il proprio state, applicati in sequenza da
`make up`:

| Livello | Provider | Cosa crea |
|---|---|---|
| `infra/` | `kreuzwerker/docker` | rete, volumi, immagini, container, password di amministrazione |
| `config/` | `aminueza/minio`, `cyrilgdn/postgresql` | bucket, utente applicativo e policy; ruoli, database e permessi |
| `monitoring/` | `kreuzwerker/docker` | Prometheus, exporter di PostgreSQL, volume delle metriche |

`config/` legge indirizzi e credenziali di amministrazione dallo state di `infra/` con
`terraform_remote_state`. `monitoring/` legge allo stesso modo la rete da `infra/` e le
credenziali del ruolo di monitoraggio da `config/`.

```
Makefile                 unica interfaccia, per le persone e per la pipeline
infra/                   primo livello Terraform
config/                  secondo livello Terraform
monitoring/              terzo livello Terraform, con la configurazione di Prometheus
scripts/verify.sh        controlli sullo stack in esecuzione
scripts/test-persistence.sh   prova che i dati sopravvivono ai container
.github/workflows/ci.yml pipeline
docs/                    design e piano di implementazione
```

## 4. Comandi

| Comando | Effetto |
|---|---|
| `make up` | Crea o aggiorna lo stack: prima i container, poi bucket, utenti e database, poi il monitoraggio |
| `make verify` | Dodici controlli su porte, bucket, accessi ai database, isolamento e monitoraggio |
| `make plan` | Fallisce se c'è qualcosa da cambiare: dopo `make up` non deve esserci nulla |
| `make test-persistence` | Scrive un marcatore, esegue `down` e `up`, controlla che il marcatore ci sia ancora |
| `make down` | Rimuove i container; volumi, dati e password restano |
| `make destroy` | Rimuove container, rete, volumi e state: i dati sono persi |
| `make status` | Container e volumi dello stack |
| `make logs` | Ultime righe di log dei quattro container |
| `make credentials` | Indirizzi, utenti e password in chiaro |
| `make lint` | Controlli statici, gli stessi della pipeline |
| `make fmt` | Riformatta i file Terraform |

## 5. Scelte e motivazioni

| Scelta | Motivo |
|---|---|
| Terraform gestisce anche i container, con il provider Docker; niente docker-compose | Il testo chiede che il codice Terraform gestisca il ciclo di vita dei container, le reti e i volumi. Con compose una parte dell'infrastruttura resterebbe fuori dallo state. |
| Due state, `infra/` e `config/` | Terraform configura i provider prima di creare qualunque risorsa, e i provider MinIO e PostgreSQL vogliono un server già in ascolto. In un solo state il primo apply fallirebbe, oppure servirebbe `-target`, che Terraform riserva ai casi eccezionali. |
| `config/` legge `infra/` con `terraform_remote_state` | Ogni livello si può pianificare da solo e il Makefile non deve passare valori. |
| Password generate da `random_password` | Nessun passo manuale prima di `make up`, nemmeno in CI, e nessun segreto nel repository. |
| Password di 32 caratteri alfanumerici | Circa 190 bit di entropia, senza caratteri da proteggere in shell, URL e stringhe di connessione. |
| `make down` è un apply con `containers_enabled=false`, non un `destroy` | PostgreSQL fissa la password del superuser quando il volume viene inizializzato e poi la ignora: se `down` distruggesse le password, al nuovo `up` quella generata non coinciderebbe più con quella nel volume. |
| `make destroy` distrugge `monitoring/` e `infra/` e cancella i file di state | Bucket, ruoli e database vivono nei volumi: cancellati quelli, lo state di `config/` descriverebbe oggetti che non esistono. Con i file di state sparisce anche l'ultima copia delle password. |
| Le immagini non vengono rimosse da `make destroy` | Sono cache condivisa con altri progetti sulla stessa macchina, non dati dello stack. |
| Healthcheck nei container e `wait = true` | L'apply di `infra/` termina solo quando i servizi rispondono: `config/` si collega subito, senza attese arbitrarie. |
| Healthcheck di PostgreSQL via TCP (`pg_isready -h 127.0.0.1`) | Al primo avvio l'immagine lancia un server temporaneo, in ascolto solo sul socket Unix, mentre inizializza i dati. Un controllo sul socket lo darebbe per pronto prima del server vero. |
| `destroy_grace_seconds = 30` sui container | Senza, il provider elimina il container senza fermarlo e PostgreSQL al riavvio deve fare crash recovery. Il difetto è emerso dai log durante i test; ora lo controlla `make test-persistence`. |
| Rete bridge dedicata, senza il flag `internal` | I container si trovano per nome (`minio`, `postgres`) e un orchestratore futuro si aggancia alla stessa rete. Il flag `internal` di Docker impedirebbe di pubblicare le porte che il testo richiede. |
| Porte pubblicate solo su `127.0.0.1` | Lo stack è locale: non c'è motivo di esporlo sulla rete della macchina. |
| PostgreSQL 17.12 | La 19.0 è appena uscita; dalla 18 l'immagine ufficiale ha spostato i dati in `/var/lib/postgresql`. La 17 è la scelta prudente per un orchestratore non specificato. |
| Un database per ruolo e `CONNECT` revocato a `PUBLIC` | Di default PostgreSQL lascia entrare ogni ruolo in ogni database. La revoca sui due database applicativi tiene ogni utente fuori da quello dell'altro. `postgres` e `template1` restano con il default di PostgreSQL. |
| Utente MinIO applicativo con policy sul solo `data-bucket` | Chi carica i dati non usa le credenziali root e non può toccare altro. |
| `make verify` usa `curl --aws-sigv4` e `psql` dall'immagine PostgreSQL | Nessuno strumento da installare. `psql` gira in un container sulla rete del progetto e si autentica con password: un `docker exec` passerebbe dal socket locale, che l'immagine accetta senza password. |
| I controlli negativi pretendono l'errore giusto | "Accesso rifiutato" passa solo con `permission denied` o HTTP 403. Un fallimento qualunque passerebbe anche a stack spento e non proverebbe nulla. |
| Immagini fissate per digest, provider a versione esatta, lock file committati | Stesso risultato oggi e fra un mese. I lock file coprono Linux e macOS, su amd64 e arm64. |
| Strumenti di lint eseguiti da immagini Docker fissate | Niente da installare, e controlli identici in locale e nella pipeline. |
| Monitoraggio in un terzo state, `monitoring/` | L'exporter di PostgreSQL entra con un ruolo creato da `config/`, che a sua volta ha bisogno dei container di `infra/`: è lo stesso motivo che separa i primi due livelli. |
| Prometheus, senza Grafana | Raccoglie e conserva le metriche e ha già un'interfaccia per interrogarle. Le dashboard di Grafana sono il passo successivo. |
| Metriche di MinIO leggibili senza token (`MINIO_PROMETHEUS_AUTH_TYPE=public`) | Di default MinIO vuole un token generato con le credenziali di amministrazione e da passare a Prometheus. Le metriche non contengono i dati degli oggetti e la porta è pubblicata solo su `127.0.0.1`. |
| Ruolo PostgreSQL `monitoring`, membro di `pg_monitor` | L'exporter non usa il superutente. `pg_monitor` è il ruolo predefinito di PostgreSQL che legge le statistiche del server e non dà accesso alle tabelle applicative. L'exporter si collega al database `postgres` e da lì vede attività, dimensione e lock di ogni database; le statistiche delle singole tabelle applicative non vengono raccolte, perché il ruolo non può entrare in quei database. |
| L'exporter non pubblica porte e riceve utente e password come file | Lo legge solo Prometheus, sulla rete del progetto. La versione usata dichiara deprecata la configurazione tramite variabili d'ambiente, e un file non compare in `docker inspect`. |
| La password del ruolo di monitoraggio è marcata di nuovo `sensitive` in `monitoring/` | Un valore letto dallo state di un altro livello perde il marchio, e Terraform lo stamperebbe nel piano e quindi nei log della pipeline. Il difetto è emerso cercando le password generate nell'output di `make up`. |
| I controlli sul monitoraggio aspettano fino a 40 secondi e contano solo i campioni degli ultimi 20 | Prometheus raccoglie ogni 15 secondi: subito dopo `make up` il primo campione può non esserci ancora. Se Prometheus non risponde, il controllo fallisce subito. Il limite dei 20 secondi serve perché Prometheus conserva i dati tra un riavvio e l'altro: un valore raccolto prima del riavvio non deve far passare il controllo. |

## 6. Assunzioni

Dove il testo lasciava spazio ho scelto così, partendo da queste frasi.

| Assunzione | Frase del testo |
|---|---|
| L'orchestratore non viene installato: preparo il suo database | «Distribuisci un'istanza di PostgreSQL che servirà sia per archiviare i metadati di un orchestratore, sia per fungere da database di destinazione.» |
| Una sola istanza PostgreSQL, con due database separati | La stessa frase: «un'istanza». |
| Terraform gestisce container, rete e volumi, senza docker-compose | «Il tuo codice dovrà gestire il ciclo di vita dei container, le reti interne e i volumi necessari» |
| Il comando unico è `make up` | «assicurando che il deployment sia riproducibile con un unico comando» |
| "Reti interne" è una rete bridge dedicata allo stack | «le reti interne» |
| Le porte sono pubblicate solo su localhost | «Dovrà essere accessibile via API tramite la porta 9000 e via Console Web tramite la porta 9001» e «Sebbene l'esecuzione sia locale» |
| Il bucket lo crea Terraform, non un passo manuale | «Dovrai assicurare l'esistenza di un bucket chiamato data-bucket in MinIO affinché il processo si concluda correttamente.» |
| Chi carica i dati ha un utente proprio, diverso da root | «Il sistema deve essere pronto a ricevere dati in un ambiente persistente.» |
| Persistenza con volumi Docker con nome | «le informazioni del database e i file sopravvivano alla distruzione e ricreazione dei container» |
| La pipeline esegue davvero deploy e distruzione su un runner | «una pipeline di deployment che automatizzi il ciclo di vita di Terraform» |
| Monitorare la piattaforma vuol dire raccogliere le metriche dei due servizi | «Monitoraggio della piattaforma.» |

## 7. Immagine MinIO

Il 24 novembre 2026 le immagini ufficiali non sono più scaricabili: `minio/minio` su
Docker Hub risponde 404 e `quay.io/minio/minio` richiede autenticazione. Ho scaricato e
avviato le alternative pubbliche, tutte disponibili senza login per amd64 e arm64.

| Immagine | È MinIO? | Manutenzione | Versione fissabile |
|---|---|---|---|
| `cgr.dev/chainguard/minio` (scelta) | sì | ricostruita dal sorgente; build del 23 novembre 2026 | solo per digest: il livello gratuito offre solo `latest` |
| `pgsty/silo:RELEASE.2026-11-12T00-00-00Z` | fork rinominato "Silo" | fork attivo con correzioni di sicurezza | tag e digest |
| `coollabsio/minio:RELEASE.2025-10-15T17-29-55Z` | sì | ferma all'ultimo rilascio della community, ottobre 2025 | tag e digest |

Ho scelto Chainguard perché il testo chiede MinIO e questa è l'unica che è insieme MinIO
e mantenuta. Il digest è immutabile, quindi la versione è fissata.

L'immagine è la variabile `minio_image`. Come ripiego ho provato Silo cambiando solo
quella variabile, su volumi nuovi: `make up`, `make verify`, `make test-persistence` e
`make plan` passano tutti. Non ho provato a cambiare immagine su un volume già scritto da
un'altra.

```bash
echo 'minio_image = "pgsty/silo:RELEASE.2026-11-12T00-00-00Z"' > infra/terraform.tfvars
make up
```

Fonti: [Chainguard sulle immagini MinIO](https://www.chainguard.dev/unchained/secure-and-free-minio-chainguard-containers),
[Chainguard su tag e digest](https://support.chainguard.dev/hc/en-us/articles/49563564450075-How-Chainguard-Image-Tags-Versions-and-EOL-Work),
[fork Silo](https://github.com/pgsty/minio).

## 8. Verifica e persistenza

`make verify`, output reale:

```
ok    MinIO API answers on 127.0.0.1:9000
ok    MinIO console answers on http://127.0.0.1:9001
ok    pipeline writes, reads back and deletes an object in data-bucket
ok    anonymous read of data-bucket is denied
ok    pipeline cannot create a bucket of its own
ok    orchestrator logs in to its own database
ok    orchestrator is refused by database warehouse
ok    warehouse logs in to its own database
ok    warehouse is refused by database orchestrator
ok    Prometheus answers on http://127.0.0.1:9090
ok    Prometheus reads the metrics of MinIO
ok    Prometheus reads the metrics of PostgreSQL
12 checks, 0 failed
```

`make test-persistence`, output reale:

```
ok    marker written to bucket data-bucket
ok    marker written to database warehouse
ok    make down succeeds
ok    all containers are gone
ok    volumes are still there: ldp-minio-data ldp-postgres-data
ok    make up succeeds
ok    both containers were recreated with new IDs
ok    MinIO still holds the marker
ok    PostgreSQL still holds the marker
ok    PostgreSQL was stopped cleanly, with no crash recovery
ok    marker removed
11 checks, 0 failed
```

Ho controllato che i test sappiano fallire, rompendo lo stack apposta:

| Cosa ho rotto | Cosa è successo |
|---|---|
| Ridato `CONNECT` a `PUBLIC` sul database `warehouse` | `make verify` fallisce sull'isolamento, `terraform plan` vede la deriva, `make up` la corregge |
| Assegnata la policy `readwrite` all'utente applicativo | `make verify` fallisce: l'utente riesce a creare un bucket |
| Montato il volume PostgreSQL in `/var/lib/postgresql` | `make test-persistence` fallisce: il marcatore è perso |
| Spento lo stack con `make down` | `make verify` fallisce su tutti e dodici i controlli in circa 3 secondi |
| Occupata la porta 5432 | `make up` fallisce nominando la porta; con l'override riparte |
| Fermato il container dell'exporter | `make verify` fallisce sul solo controllo delle metriche di PostgreSQL |
| Fermato il container di Prometheus | `make verify` fallisce sui tre controlli del monitoraggio, subito |
| Riavviato Prometheus con l'exporter fermo | `make verify` fallisce sulle metriche di PostgreSQL: il campione raccolto prima del riavvio non conta |
| Lasciato `make down` senza il livello `monitoring/` | `make test-persistence` fallisce: i due container del monitoraggio sono ancora presenti |

## 9. Pipeline

`.github/workflows/ci.yml` parte su ogni pull request e su ogni push a `main`.

1. **Controlli statici** (`make lint`): `terraform fmt`, `terraform validate`, tflint con
   tutte le regole, trivy, shellcheck, actionlint.
2. **Integrazione** su un runner pulito: `make up`, `make verify`, `make plan`,
   `make test-persistence`, di nuovo `make verify`, e alla fine sempre `make destroy`.
   Se qualcosa fallisce, stampa stato e log dei container.

La pipeline chiama gli stessi target Make che usa una persona, quindi quello che passa in
locale è quello che viene provato in CI. Le action sono fissate per commit, il runner e
Terraform per versione, e il job ha solo permesso di lettura sul repository.

La pipeline ha girato per la prima volta su GitHub con la pull request #1 (commit
`b431d2a`): entrambi i job sono passati, con 9 controlli su 9 in `make verify` e 11 su 11
in `make test-persistence`.

Di trivy conta soprattutto la scansione dei segreti, che è il controllo dietro "nessun
segreto nel repository". La scansione delle configurazioni errate gira, ma trivy non ha
regole per il provider Docker.

## 10. Limiti noti

- **Password in chiaro in locale.** Stanno nei file di state, ignorati da git, e
  nell'ambiente dei container, visibile con `docker inspect`. In un ambiente condiviso
  servirebbero uno state remoto cifrato e un gestore di segreti.
- **Nessun TLS.** Il traffico resta sull'interfaccia di loopback.
- **Nodo singolo, nessun backup.** I volumi proteggono dalla ricreazione dei container,
  non dalla perdita del disco né da `make destroy`.
- **Disponibilità futura del digest MinIO.** Chainguard dichiara di non cancellare i
  digest pubblicati, ma non è un impegno contrattuale. La variabile `minio_image` e il
  ripiego provato coprono il rischio.
- **Superutente di PostgreSQL legato al volume.** L'immagine legge nome e password del
  superutente solo quando inizializza i dati. Cambiare `postgres_superuser` dopo il
  primo avvio non rinomina il ruolo: `config/` prova a entrare con il nome nuovo e
  `make up` fallisce con un errore di autenticazione. Per cambiarlo serve `make destroy`.
- **Metriche senza autenticazione.** Prometheus e l'endpoint delle metriche di MinIO non
  chiedono credenziali. È accettabile solo perché le porte sono pubblicate su `127.0.0.1`.
- **Nessun allarme e nessuna dashboard.** Prometheus raccoglie le metriche e le conserva
  per 15 giorni, il suo valore predefinito, ma nessuno viene avvisato se un servizio cade.
- **`make destroy` non rimuove le immagini** scaricate.

## 11. Prossimi passi

Il monitoraggio oggi raccoglie le metriche ma non le mostra in una dashboard e non
avvisa nessuno. I passi successivi naturali, nello stesso livello `monitoring/`:

- **Grafana** con Prometheus come sorgente dati e una dashboard per servizio.
- **Regole di allarme** in Prometheus, per esempio su `pg_up == 0` o sullo spazio libero
  di MinIO, con Alertmanager per le notifiche.

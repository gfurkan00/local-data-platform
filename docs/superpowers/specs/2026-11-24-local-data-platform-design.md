# Piattaforma dati locale: design

Data: 2026-11-24 · Stato: approvato

## Scopo

Un repository che con un solo comando (`make up`) distribuisce in locale MinIO e
PostgreSQL tramite Terraform, con dati persistenti e una verifica automatica.
È la consegna di una prova tecnica che verrà presentata a voce: ogni scelta deve
avere una motivazione esplicita.

## Obiettivi

- `make up` da una macchina pulita porta lo stack a uno stato funzionante, senza
  passi manuali.
- MinIO raggiungibile su 9000 (API) e 9001 (console), con il bucket `data-bucket`.
- PostgreSQL con un database per i metadati di un orchestratore e uno di
  destinazione, ognuno con il proprio utente.
- I dati sopravvivono alla distruzione e ricreazione dei container.
- `make verify` dimostra tutto questo; una pipeline GitHub Actions lo ripete su
  un runner pulito.

## Fuori perimetro

- L'orchestratore: il testo non chiede di installarlo.
- Monitoraggio: fase successiva, quando la base funziona.
- TLS, backup, alta disponibilità, state remoto.

## Da evitare

- Segreti nel repository.
- Porte esposte oltre `127.0.0.1`.
- Versioni non fissate di immagini e provider.
- Passi manuali nascosti dietro "un solo comando".

## Approcci considerati

1. **Due state Terraform, `infra/` e `config/` (scelto).** `infra/` crea rete,
   volumi e container con il provider Docker; `config/` crea bucket, utenti e
   database con i provider MinIO e PostgreSQL. I provider di `config/` hanno
   bisogno di un server già in ascolto, e Terraform configura i provider prima
   di creare qualunque risorsa: due apply in sequenza risolvono il problema
   senza trucchi.
2. **Un solo state.** Scartato: il primo apply fallirebbe perché i provider
   MinIO e PostgreSQL non trovano il server, oppure richiederebbe `-target`, che
   Terraform riserva ai casi eccezionali.
3. **docker-compose per i container, Terraform solo per la configurazione.**
   Scartato: il testo chiede che Terraform gestisca il ciclo di vita dei
   container, le reti e i volumi.

## Architettura

```
make up
 ├─ infra/   provider kreuzwerker/docker 4.7.0
 │    rete bridge dedicata
 │    volumi minio-data, postgres-data
 │    immagini fissate per digest
 │    container minio e postgres, con healthcheck
 │    password generate (root MinIO, superuser PostgreSQL)
 └─ config/  provider aminueza/minio 3.47.0, cyrilgdn/postgresql 1.27.0
      legge gli output di infra/ con terraform_remote_state
      MinIO: bucket data-bucket, utente applicativo, policy sul solo bucket
      PostgreSQL: database orchestrator e warehouse, un ruolo ciascuno
```

## Scelte e motivazioni

| Scelta | Motivo |
|---|---|
| `config/` legge gli output di `infra/` con `terraform_remote_state` | Ogni livello si può pianificare da solo, senza che il Makefile passi valori. |
| Password generate da `random_password` | Nessun passo manuale prima di `make up`, anche in CI, e niente nel repository. Restano in chiaro nello state locale, ignorato da git: limite dichiarato. |
| `make down` è un apply con una variabile che azzera i container | La password del superuser PostgreSQL si fissa quando nasce il volume: se `down` distruggesse le password, al nuovo `up` non coinciderebbero più. |
| `make destroy` distrugge `infra/` e azzera lo state di `config/` | Bucket, ruoli e database vivono nei volumi appena cancellati: lo state di `config/` descriverebbe oggetti che non esistono più. |
| Le immagini non vengono rimosse da `make destroy` | Sono cache condivisa con altri progetti, non dati dello stack. |
| Healthcheck nei container e `wait = true` | L'apply di `infra/` termina solo a servizi pronti: `config/` non ha bisogno di attese. |
| Healthcheck di PostgreSQL via TCP | Al primo avvio l'immagine lancia un server temporaneo in ascolto solo su socket: un controllo su socket lo scambierebbe per pronto. |
| Rete bridge dedicata, senza flag `internal` | I container si trovano per nome e un orchestratore futuro si aggancia lì. Il flag `internal` impedirebbe di pubblicare le porte richieste dal testo. |
| Porte pubblicate solo su `127.0.0.1` | Lo stack è locale: nessun motivo di esporlo sulla rete della macchina. |
| MinIO: `cgr.dev/chainguard/minio` fissata per digest, in una variabile | Vedi sotto. |
| PostgreSQL 17.12 fissata per digest | La 19.0 è appena uscita e la 18 ha cambiato il percorso dei dati nell'immagine ufficiale; la 17 è la scelta prudente per un orchestratore non specificato. |
| Un database per ruolo, `CONNECT` revocato a `PUBLIC` | Di default ogni ruolo entra in ogni database: senza la revoca "ognuno nel proprio" non sarebbe vero. |
| Utente MinIO applicativo con policy sul solo `data-bucket` | Chi carica i dati non usa le credenziali root. |
| `make verify` richiede solo `docker` e `curl` | S3 dall'host con `curl --aws-sigv4` sulle porte pubblicate; `psql` dall'immagine PostgreSQL sulla rete del progetto, con password. |
| Terraform `>= 1.15`, CI sulla 1.15.7 | La CI prova la stessa versione usata in locale; chi valuta può usarne una più recente. |

## Immagine MinIO

Verificato il 2026-11-24: `minio/minio` su Docker Hub risponde 404 e
`quay.io/minio/minio` richiede autenticazione. Alternative scaricate e avviate,
tutte senza login, su amd64 e arm64, con health e console funzionanti:

| Immagine | È MinIO? | Manutenzione | Versione fissabile |
|---|---|---|---|
| `cgr.dev/chainguard/minio` (scelta) | sì | build del 2026-11-23, ricostruita dal sorgente | solo per digest: gratis c'è solo `latest` |
| `pgsty/silo:RELEASE.2026-11-12T00-00-00Z` | fork rinominato "Silo" | fork attivo con fix di sicurezza | tag e digest |
| `coollabsio/minio:RELEASE.2025-10-15T17-29-55Z` | sì | ferma a ottobre 2025 | tag e digest |

Chainguard è l'unica che è insieme MinIO e mantenuta. Che il digest resti
scaricabile nel tempo lo dichiara solo Chainguard: la variabile `minio_image` e
Silo come ripiego documentato coprono quel rischio.

## Comandi

| Comando | Effetto |
|---|---|
| `make up` | init e apply di `infra/`, poi di `config/` |
| `make verify` | controlla porte, bucket, accessi ai database e isolamento |
| `make down` | rimuove i container, conserva volumi e password |
| `make destroy` | cancella container, rete, volumi e state |
| `make lint` | gli stessi controlli statici della CI |

## Verifica

`make verify` controlla: API MinIO su 9000, console su 9001, scrittura e lettura
di un oggetto in `data-bucket` con l'utente applicativo, accesso di ogni ruolo al
proprio database, rifiuto dell'accesso al database dell'altro.

La persistenza si prova con un marcatore (un oggetto e una riga) scritto prima di
`make down` e riletto dopo un nuovo `make up`.

## Pipeline

GitHub Actions, su pull request e su push a `main`:

1. Controlli statici: `terraform fmt -check`, `terraform validate`, tflint,
   trivy, shellcheck.
2. Integrazione su runner pulito: up → verify → down → up → verify → destroy.
   Il secondo giro prova la persistenza anche in CI.

Action e strumenti sono fissati per versione.

## Documentazione

- `README.md` in italiano: architettura, scelte, assunzioni (ognuna con la frase
  del testo che la giustifica), limiti noti, uso dell'IA.
- Codice e commit in inglese.

## Lasciato a chi implementa

- Il comando esatto dell'healthcheck di MinIO (l'immagine include `mc` e `bash`,
  non `curl`).
- Se lo state di `config/` va cancellato in `make destroy` o se basta il refresh
  dei provider.
- I nomi di rete, volumi e container.

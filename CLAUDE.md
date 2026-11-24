## Branch e PR

- Mai modificare file su `main`, `master` o `develop`: crea prima un branch (`feature/`, `fix/`, `chore/`, `docs/`). L'hook `.claude/hooks/check-branch.js` blocca le modifiche su quei branch.
- Ogni cambiamento passa da una PR. Claude apre le PR ma non le approva né le completa.
- Nessun trailer AI nei commit.

## Pre-push — obbligatorio

Prima di OGNI `git push` (il primo e i successivi sulla stessa PR):

1. Esegui format, lint e test del progetto e riporta l'output.
2. Lancia `pr-review-toolkit:code-reviewer` sul diff del branch e correggi i rilievi.
3. Gestione errori non banale ⇒ anche `pr-review-toolkit:silent-failure-hunter`.
4. Push solo con conferma esplicita, comando per comando.

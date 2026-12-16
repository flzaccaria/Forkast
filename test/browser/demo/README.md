# GIF del README

`readme-gif.demo.ts` registra il flusso piano → lista → spesa che il README
mostra in `docs/screenshots/demo.gif`. Per rifarla (dopo un cambio di UI):

```bash
cd test/browser
npm ci && npx playwright install chromium
FORKAST_URL=<URL di STAGING> npx playwright test -c demo/playwright.demo.config.ts
demo/make-gif.sh            # ffmpeg: taglia e converte in docs/screenshots/demo.gif
```

- **Solo staging** (o un'istanza tua): ogni run crea un household nuovo
  sull'istanza puntata, come lo smoke set. Mai produzione.
- L'app gira in inglese (la lingua del README) in un viewport da telefono,
  con i piatti di famiglia seminati; «Sorprendimi» riempie la settimana.
- Il video e `marks.json` finiscono in `demo/out/` (ignorata da git).

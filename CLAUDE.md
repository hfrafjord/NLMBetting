# NLM spill

Statisk nettside på GitHub Pages (branch `main`, rot). Ingen byggesteg.

- Skriv til Håv på norsk.
- Når Håv ber om en endring i et spill: gjør endringen her i repoet, commit og push til `main`. Det er det som oppdaterer nettsiden. Repoet er hovedkilden; artifacts på claude.ai er bare gamle utkast.
- Nye spill: legg i `spill/<navn-med-bindestrek>/index.html`, inkluder `../../nlm/config.js`, `../../nlm/nlm.js` og `../../nlm/bar.js` (tilbakeknapp; Sambanditt og Sjøørret bruker i stedet Esc-pausemeny med «Tilbake til forsiden»), kall `NLM.submitScore('<navn>', poeng)` når et spill er ferdig hvis `NLM.user()`, og legg til en plakat i `index.html`.
- Mobil: spill som bruker tastatur skal også ha `../../nlm/touch.js` (styrespak/knapper som sender tastetrykk, `NLMTouch.pauseButton()` for Esc-pause, `NLMTouch.rotateHint()` for spill som trenger liggende skjerm). Test med Playwright-enhet «iPhone 13 landscape».
- Utseende: «Fjordplakat» (valgt av Håv). Big Shoulders Display 900 til titler + Work Sans til tekst, fjordblå `#0e3a5b`, oransje `#f2823a`, hvit bakgrunn; undersider har blå topp med oransje fjellrygg. Maskoten Linkus (`nlm/linkus.webp`) er vert på forsiden: pensjonert fra Superblink, driver NLM Betting som attåtnæring.
- Brukere, highscore og NLM Betting ligger i Supabase. Skjemaet er `supabase/schema.sql`. Endringer i databasen må Håv kjøre i Supabase SQL Editor; legg dem som en ny fil i `supabase/` og si fra.
- `nlm/config.js` har bare den offentlige anon/publishable-nøkkelen. Legg aldri service_role/secret-nøkler i repoet.
- Ingen ekte penger: bare fiktive poeng.
- Ingen tredjeparts-ressurser (personvern): skrifter ligger i `nlm/fonts/` (lokale kopier av Google Fonts, inkluder `nlm/fonts/<navn>.css`), three.js i `nlm/vendor/`. Ikke lenk til fonts.googleapis.com eller CDN-er. Supabase ligger i Irland.
- Besøksstatistikk: `nlm/nlm.js` logger én sidevisning per sidelasting (`nlm_track`). Ingenting lagres i nettleseren (ekomloven § 3-15: ellers kreves samtykkebanner); serveren lager en daglig hash av IP + nettleser + dagssalt, IP lagres aldri. Den måler også bytes lastet fra GitHub Pages og Supabase per visning (`nlm_visit_bytes`), vist som «Kapasitet» på admin/ mot gratisgrensene (Pages 100 GB/mnd og 1 GB; Supabase 500 MB DB og 5 GB egress). Se `personvern/`. Besøk kobles aldri til brukere, og brukerlisten viser ikke sist sett/besøk (Håvs ønske: ingen personspesifikk besøksinfo). Juryen (= admin) ser statistikk og brukerliste på `admin/`; tilgangen sjekkes i databasen (`nlm_admin_stats`, `nlm_admin_players`), ikke bare i nettsiden. Nye sider får sporing automatisk når de inkluderer `nlm.js`; legg gjerne til et pent navn i `PAGES` i `admin/index.html`.

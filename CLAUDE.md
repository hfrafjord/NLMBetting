# NLM spill

Statisk nettside på GitHub Pages (branch `main`, rot). Ingen byggesteg.

- Skriv til Håv på norsk.
- Når Håv ber om en endring i et spill: gjør endringen her i repoet, commit og push til `main`. Det er det som oppdaterer nettsiden. Repoet er hovedkilden; artifacts på claude.ai er bare gamle utkast.
- Nye spill: legg i `spill/<navn-med-bindestrek>/index.html`, inkluder `../../nlm/config.js`, `../../nlm/nlm.js` og `../../nlm/bar.js` (tilbakeknapp; Sambanditt og Sjøørret bruker i stedet Esc-pausemeny med «Tilbake til forsiden»), kall `NLM.submitScore('<navn>', poeng)` når et spill er ferdig hvis `NLM.user()`, og legg til en plakat i `index.html`.
- Brukere, highscore og NLM Betting ligger i Supabase. Skjemaet er `supabase/schema.sql`. Endringer i databasen må Håv kjøre i Supabase SQL Editor; legg dem som en ny fil i `supabase/` og si fra.
- `nlm/config.js` har bare den offentlige anon/publishable-nøkkelen. Legg aldri service_role/secret-nøkler i repoet.
- Ingen ekte penger: bare fiktive poeng.

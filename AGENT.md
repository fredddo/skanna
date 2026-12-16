# Skanna (Beta) – protokoll för en AI-agent

Skanna Beta (`~/Applications/Skanna Beta.app`, källkod `app/*.swift`, hem `~/git/worldforge/local/skanna-v2/`) gör
skanning → mesh i mm, och visar/redigerar CAD-delar. Agenten (Claude) ritar delarna och pratar med användaren via filer
som appen visar och skriver. Allt UI och all text till användaren är på svenska.

## Projekt
Ett projekt är en mapp. Två slags projekt, samma struktur:

```
<projekt>/
  projekt.json            {"namn", "typ": "modell" | "skanning", "skapad", "kalla": "video|guidad|foton|mall", "beskrivning", "plan"}
                          (saknas i äldre video-skanningar – de känns igen på namnet *.modell*)
  bilder/                 (skanning) bildrutor ur video, eller stillbilder från guidad skanning: o<omgång>_h<höjd>_v<vinkel>.heic
  modell/modell-mm.obj    (skanning) mesh i mm, X = längsta, Z = kortaste axeln, centrerad på omslutande låda
  cad/
    skript/NN-<id>.py     del-skript (build123d) – körs i namnordning av bygg_projekt.sh
    delar.json            delarna i objektträdet (skrivs av skripten). "foralder": "<id>" visar delen under en annan
                          (eget öga; sätt den med `prj.del_(…, foralder="<id>")` – fält du lagt in för hand behålls vid bygget); ett barn som skrivs ut ihop med föräldern har "export": null, och
                          <förälder>-enhet.step (om den finns) är den hopsmälta utskriftsenheten
    <id>-ytor.json        varje dels ytor (appens 3D-vy, val av yta)
    <id>.step / .3mf / .stl   CAD resp. utskriftsfiler (3mf i utskriftsläge: z ≥ 0, platt sida ner)
    geometri.json         status, beskrivning, mått (parametrar) och frågor
    parametrar-anvandare.json  användarens egna värden {"Grupp: namn": värde} – går alltid före
    utskrift.json         utskriftsinställningar per del (plast, vägglager, infill …) – går före skriptets bambu={…}
    svar.json             användarens meddelanden/svar till agenten
    parameterlogg.json    mått du ändrat i skripten (appen jämför byggena) – visas under "Ändrade mått" som (Claude);
                          lägg gärna till "varfor" på dina rader
    claude.json           agentens status och svar (cad/meddela.py)
    stangda-fragor.json, bilagor/, foton.json, poser.json …
```

- **Modellprojekt** (utan skanning) skapas i appen (⌘N) i `~/Documents/Skanna/<namn>/`, tomma eller från en mall.
- **Video-skanningar** hamnar bredvid klippet som `<klipp>.modell/`; **guidade skanningar** och importerade foton i `~/Documents/Skanna/<namn>/`.
- Ram: mm. I modellprojekt är Z upp och delen står på z = 0 (som i Bambu Studio). I skanningar gäller skanningens ram.

## Del-skript (så ritar du en del)
Lägg ett skript i `<projekt>/cad/skript/NN-<id>.py` (NN = ordning: referensdelar 10–40, konstruktionsdelar 50–90).
Mallar att utgå från: `mallar/*.py` (låda med lock, distans, vinkelfäste, vridskiva). Skelett:

```python
# mall: Fäste för X          ← bara i mallar/ (headern gör den valbar i appen)
import os, sys
sys.path.insert(0, os.path.join(os.environ.get("SKANNA_HEM", os.path.expanduser("~/git/worldforge/local/skanna-v2")), "cad"))
from projekt import Projekt
from build123d import *

prj = Projekt(sys.argv[1])
P = prj.parametrar("Fäste", {                 # grupp → "Fäste: bredd" i appens måttlista
    "bredd": (30.0, "mm"),                    # källa "mall"
    "hål": (4.5, "mm", "standard"),           # (värde, enhet, källa[, osäkerhet]); källor: uppmätt|skanning|standard|antagande|mall
    "antal hål": (2, "st"),                   # heltal → int(round(P["antal hål"]))
})
d = prj.matt("Nederskal: längd ytter", 140.0) # mått som ett annat skript skrivit (t.ex. en referensdel ur skanningen)
solid = ...
prj.del_("faste", "Fäste", solid, roll="design", farg="#2E7DD7", beskrivning="…", utskrift_solid=solid.rotate(Axis.X, 180))
prj.mattlinje("bredd", (-W / 2, 0, 0), (W / 2, 0, 0), "faste", faktor=2)   # handtag i appen (se nedan)
prj.spara(beskrivning="…", fragor=[{"id": "faste-hal", "text": "…", "markering": [...]}])
```

- Bygg allt: `bygg_projekt.sh <projekt>` (sätter `SKANNA_HEM`, kör skripten med `.venv/bin/python`). Appen kör samma skript
  när användaren ändrar ett mått eller trycker ⌘B, och visar felutskriften om bygget misslyckas.
- Alla mått användaren ska kunna ändra ska ligga i `prj.parametrar(...)`. Appen skriver ändringar till
  `parametrar-anvandare.json` (källa blir `användare`) och skickar ett svar med `fraga_id: "parameter"`.
- **Märk var måtten sitter** med `prj.mattlinje(namn, från, till, del, faktor=1)` (mm, delen på sin plats, före
  `prj.spara`). Appen ritar en måttlinje med ett handtag i till-änden när delen är vald: användaren drar handtaget längs
  linjen eller klickar och skriver ett värde. faktor = ändring av måttet per mm handtaget flyttas: 2 för symmetriska mått
  (delen växer åt båda håll men handtaget sitter på ena sidan), 1 när ena änden står still. Märk de mått användaren
  rimligen vill dra i (yttermått, höjder, tjocklekar); hoppa över spel och små detaljer. Omärkta mått får ett automatiskt
  handtag där delen ändras mest.
- Efter varje bygge räknar appen i bakgrunden ut vad varje mått påverkar (`cad/kanslighet.py`: bygger om med måttet +1
  i en tillfällig mapp och jämför ytorna) → `cad/visningar/kanslighet.json`. Det visas som orange färg på allt som ändras
  när användaren håller musen på ett handtag eller ett mått i listan. Du behöver inte göra något för det, men skriv
  skript där mått som hör ihop verkligen räknas ur varandra (då syns relationen).
- **Skriv ut med snitt på:** appen skär de synliga delarna vid snittplanet (`cad/snitt_utskrift.py`: kamerans sida bort,
  snittytan nedåt mot plattan; källa `<id>-enhet.step`, annars `<id>.step` + barnens, annars ytfilen) och gör
  Bambu-projektet av dem (`bambu.py --stl-mapp`). Menyn Skriv ut har kvar "Hela delarna".
- **Patentfigurer:** `.venv/bin/python cad/patent.py <projekt> [--delar id,id] [--ut fil.pdf]` → `cad/patentfigurer.pdf`:
  svarta linjer på vit A4 (EPO/PRV-marginaler), dolda kanter borta, Fig. 1 vy, ett snitt per sparat snitt med
  snedstreckade snittytor, sist en detaljförstoring. Inga mått eller text – bara hänvisningssiffror ur
  `cad/patent.json` (`siffror`: del-id → "10", "30a" …; `benamningar`: del-id → ordet i beskrivningen; `detalj`: [x, y, r] i första snittets 2D-ram). Ändra siffrorna
  där när användaren vill att de ska stämma med beskrivningen; nya delar får nästa lediga jämna tal. Bara STEP-delar
  ritas (skannade nät har inga riktiga kanter). Hur numreringen hänger ihop med byråns text: `PATENTFIGURER.md`.
- `prj.spara` skriver bara den egna gruppens mått och frågor (fältet `grupp`) – flera skript samsas om `geometri.json`.
- Äldre skanningar med `modell-cad.step` byggs först med `bygg_alla.sh` (HiKOKI-projektet), därefter körs ev. del-skript i
  `cad/skript/` (t.ex. en mall eller import som användaren lagt till).
  Flytta gärna sådana skript in i `cad/skript/` när du ändå arbetar med dem.

### Importerade delar (`cad/import/`, `cad/skript/50-import-<id>.py`)
Användaren kan importera STEP/STL/3MF/OBJ i appen. Filen kopieras till `cad/import/` och appen skriver ett del-skript
som anropar `importera(prj, id, namn, "import/<fil>", roll=…)` ur `cad/importera.py`. Placeringen ligger som mått i
gruppen `<namn>` (flytta x/y/z, vrid x/y/z, skala).
- **STEP** blir en B-rep-del (ytor, kanter, kantbehandling). Bygg vidare i ett eget skript med
  `from importera import las_step; s = las_step(prj, "import/<fil>")` (utan placering). Använd inte importdelens id.
- **Mesh** (STL/3MF/OBJ) blir `ytor.json` med `"kalla": "mesh"`. Stora plana partier blir `plan`-ytor, och resten blir en
  `nät`-yta per kropp. Den har inga kanter och ingen kantbehandling. Läs filen med trimesh om du behöver geometrin.
- Ändra inte originalfilen. Vill användaren ha redigerbara mått: skriv en ny del som skript (mät STEP-delen) och fråga
  om importdelen ska tas bort.

## geometri.json
```json
{"status": "utkast | väntar på svar | klar",
 "beskrivning": "…",
 "avvikelse": "median 0.51 mm, 90 % < 2.8 mm",
 "last_svar": "<tid för senaste svar i svar.json som agenten har läst>",
 "parametrar": [{"namn": "Fäste: bredd", "varde": 30, "enhet": "mm", "kalla": "mall", "osakerhet": null, "grupp": "Fäste"}],
 "fragor": [{"id": "faste-hal", "text": "Mät …", "besvarad": false,
             "markering": [{"typ": "matt", "fran": [x,y,z], "till": [x,y,z], "text": "3,8 mm?"},
                           {"typ": "punkt", "pos": [x,y,z], "text": "…"},
                           {"typ": "omrade", "min": [x,y,z], "max": [x,y,z], "text": "…"}]}]}
```
Appen laddar om automatiskt när filerna ändras. När användaren väljer en fråga ritas dess `markering` i 3D-vyn – ge
alltid varje fråga en markering som visar exakt vad som ska mätas.

## Skrivregler (appen, byggskripten och du delar filerna)
- Appen ändrar `svar.json`, `parametrar-anvandare.json`, `kantbehandling.json` och `utskrift.json` via Skanna-motorn
  (`motor/`, se `PLAN-motor.md`); allt skrivs atomiskt under projektets lås `<projekt>/.skanna/skriv.las`.
- Gör likadant: använd `meddela.py`, `utskrift.py`, `prj.del_`/`prj.spara` – eller `cad/lagring.py`
  (`lagring.uppdatera_json(fil, funktion, standard)`) om du ändrar en JSON-fil själv. Skriv aldrig om en hel fil som du
  läst tidigare (appen kan ha lagt till något under tiden), och skriv aldrig över en fil som inte gick att läsa.
- `bygg_projekt.sh` tar projektets bygglås: bygger appen samtidigt väntar ditt bygge ("== väntar på ett annat bygge").
- Tider (`tid`) har millisekunder och är unika; jämför dem som tidpunkter, inte som text.

## claude.json (via `cad/meddela.py`)
```json
{"status": "arbetar", "status_text": "…", "mottaget": "<tid>",
 "meddelanden": [{"tid": "…", "text": "…", "svar_pa": "<tid för ett meddelande i tråden>"}],
 "tradar": {"<rot-tid | fråge-id>": {"status": "arbetar | fraga | klar", "titel": "Hål i locket"}}}
```
Kvittera med `.venv/bin/python cad/meddela.py <projekt> --mottaget` så fort du vaknar; svara med `--svar "…" --svar-pa TID`;
sätt trådens läge med `--trad TID --status arbetar|fraga|klar [--titel "…"]` (se "Chatt och trådar"); avsluta med `--klar "…"`. Meddelanden utan `svar_pa` (t.ex. en första hälsning) visas fristående i appen.

## Chatt och trådar
Chattpanelen i appen är uppdelad i **trådar**. Flera kan vara aktiva samtidigt; behandla dem som parallella uppdrag.

- **Läsa.** I `cad/svar.json` startar varje användarmeddelande utan `trad` en tråd: rotens id är meddelandets `tid`. Svar i
  samma tråd har `trad` = rotens `tid`. Frågor i `geometri.json → fragor` är också trådar (id = fråge-id; användarens svar
  har `fraga_id` = fråge-id). Poster med `fraga_id: "parameter"` är mått som ändrats i appen, inte en tråd; `"historik"`
  betyder att användaren gått tillbaka till en äldre version i appens historik – läs om skripten innan du fortsätter. Ett meddelande
  med `plats`/`yta`/`kant`/`foto` hör till en plats i modellen – titta där. Användaren kan stänga en tråd (lokalt, i
  `cad/stangda-tradar.json`); en stängd tråd kräver ingen åtgärd tills den öppnas igen med ett nytt meddelande.
- **Kvittera direkt.** För varje ny tråd, som allra första åtgärd:
  `.venv/bin/python cad/meddela.py <projekt> --mottaget` och
  `.venv/bin/python cad/meddela.py <projekt> --trad <ROT-TID> --status arbetar --titel "Hål i locket"`
  (titel = 2–4 ord som beskriver uppdraget). Titeln visas på trådkortet.
- **Svara i tråden.** `meddela.py <projekt> --svar "…" --svar-pa TID`, där TID är rotens `tid` eller `tid` för ett valfritt
  meddelande i tråden (användarens eller ditt eget). Svaret hamnar då i rätt tråd i appen. Utan `--svar-pa` blir det ett
  fristående meddelande utan tråd.
- **Fråga i en tråd.** Behöver du ett svar: ställ frågan som ett meddelande i tråden och sätt
  `--trad TID --status fraga`, eller lägg en fråga med markering i `geometri.json` (då är frågan en egen tråd) och sätt
  `besvarad: true` när du fått svar. Tråden visas för användaren som "fråga till dig" och är orange.
- **Avsluta.** När uppdraget är klart och verifierat: `--trad TID --status klar` (gärna med en kort sammanfattning via
  `--svar`). Klara trådar fälls ihop under "Avslutade". Kommer ett nytt användarmeddelande i tråden är den aktiv igen.
- **Status utan `--trad`** (`--status arbetar "text"`, `--klar "text"`) är den övergripande raden överst i chatten. Sätt
  den efter att alla trådar är hanterade, inte per tråd. **Ställ aldrig en fråga bara i den övergripande raden**
  (`--status fraga "Väntar på …"`): användaren kan inte svara på den. Ställ frågan i tråden den hör till
  (`--svar "…" --svar-pa <tid>` + `--trad TID --status fraga`).
- **Svara på varje meddelande och fortsätt bevaka.** Läs alla nya meddelanden i `svar.json` innan du avslutar och svara i
  varje tråd. Bevaka sedan projektet (`bevaka.sh`) – annars ser du inte nästa meddelande. Har du inte svarat inom några
  minuter och inte står som `arbetar`, visar appen "Inget svar på N meddelanden – lyssnar Claude?" och användaren får
  klistra in en påminnelse till dig.
- **Flera trådar samtidigt.** Hantera alla tråd för tråd; sätt `arbetar` på dem du tagit tag i och låt övriga vara.
  Börja med trådar i status "fråga till dig" som nyss fått svar. Glöm inte att avsluta varje tråd för sig.

## Användaren skriver `cad/svar.json`
```json
{"svar": [{"fraga_id": "faste-hal | meddelande | plats | parameter", "fraga": "…", "svar": "2,1 mm", "trad": "<rot-tid>",
           "bilaga": "bilagor/IMG_1234.HEIC", "tid": "2026-11-17T13:40:00+01:00",
           "plats": [12.3, -4.0, -9.8], "pa": "skanning | <delnamn>", "yta": 17, "ytatyp": "plan", "del": "faste",
           "foto": "bilder/klipp1_0056.jpg", "foto_px": [812, 455]}]}
```
- `pa` är namnet på det användaren pekade på. Har delen flera kroppar är det kroppens eget namn ("Tallrik 3", eller
  "Tallrik 3 – fjäderpaket:2" när namnet finns i flera grupper); `del` är alltid del-id:t och `yta`/`kant` gäller
  `<del>-ytor.json`.
- Nytt modellprojekt med beskrivning: första posten är ett `meddelande` med vad användaren vill bygga – rita det.
- Klick i modellen → `fraga_id: "plats"` med `plats` (och `del`/`yta`/`ytatyp` om en CAD-yta valdes).
- Ritning i vyn → `fraga_id: "ritning"` med `ritning: "ritningar/<id>.json"`, bilden i `bilaga` och `plats` = där strecket
  började (se "Ritningar" nedan).
- Byggfel som användaren skickar vidare kommer som `meddelande` med loggen.

- `fler`: när användaren pekat på flera ställen (Peka, A/B/C …) ligger den första punkten i `plats`/`pa`/`yta`/… och resten i
  `fler: [{plats, pa, yta, ytatyp, del, foto, foto_px}]`, i samma ordning (B, C …). Behandla dem som en grupp i samma tråd.

## Skanningar: foton i kamerans perspektiv
`skanna poser <projekt>/bilder <projekt>/cad/poser.json` (≈1,5 min), sedan `.venv/bin/python cad/foton.py <projekt>`
→ `cad/foton.json`. Appens Foto-läge (⌘K) ritar delarna ovanpå bilderna i exakt kamerans perspektiv. Klickar användaren
där kommer svaret med `foto` och `foto_px`; titta på samma vy med `.venv/bin/python cad/visa.py <projekt> <foto> <u> <v>`.

## Ritningar (`cad/ritningar/<id>.json` + `.png`)
Användaren ritar streck i 3D-vyn som på en utskrift och beskriver i tråden vad de ska bli ("ett avlångt hål längs
kurvan", "fas längs den här linjen"). Ett streck har ingen riktig 3D-form – det gäller från just den kamerapunkten.
Titta först på **bilden** (vyn med strecken, magenta), läs sedan JSON:en:
- `kamera` (4×4, kolumnvis), `kamera_pos`/`kamera_fram`/`kamera_upp`/`kamera_hoger`, `fov` (lodrätt, grader), `vy`
  (vyns storlek i punkter), `bild_skala` (bildpixlar per punkt), `foto` om det ritades ovanpå ett foto.
- `streck[]`: `rak` (ritat med ⇧), `start` (fäste mot en kant/ett hörn: `del`, `kant`-id i `<del>-ytor.json`, exakt
  `punkt` i mm) och `prov[]` var ~6:e punkt: `px` (vyn, origo uppe till vänster), `strale` (riktning från `kamera_pos`),
  `plan` (skärning med ritplanet `plan_punkt`/`plan_normal`, genom kamerans mål) och `traff` (första synliga yta:
  `del`, `yta`, `punkt` i mm, `normal`) eller `null` om strålen går ut i tomrummet.
- Så tolkar du: ligger strecket på en yta (träffar på samma `yta`) är `traff.punkt` den verkliga kurvan på ytan – projicera
  på ytans plan. Går det ut i luften: utgå från `start`/sista träffen och strålarna, och bestäm djupet utifrån
  beskrivningen eller fråga. `visning` säger om delar var dolda, flyttade (mm) eller isärdragna när bilden togs – då
  ligger träffpunkterna ändå i modellens ram (flytten är borträknad).
- Svara kort hur du tolkade strecket (t.ex. "spår 3 mm brett längs kurvan på yta 4, 2 mm djupt") så att användaren kan
  rätta. Användaren kan klicka på miniatyren i tråden för att se ritningen från samma kamera igen.

## MCP: chatt och byggen via motorn (alternativ till meddela.py/bevaka.sh)
`mcp.sh` är en MCP-server (stdio) ovanpå Skanna-motorn (`motor/mcp.py` → motorns HTTP-API → `cad/chatt.py`,
`cad/lagring.py`, `bygg_projekt.sh`). Varje verktyg tar `projekt` = projektmappens absoluta sökväg, så en session per
modell och en server för alla projekt. Filprotokollet fungerar parallellt och skriver samma filer under samma lås.

Koppla in (en gång, gäller alla sessioner; befintliga sessioner måste startas om för att se verktygen):
```
claude mcp add -s user skanna -- ~/git/worldforge/local/skanna-v2/mcp.sh
```
Servern startar en egen motor i samma process (slumpad port och nyckel på 127.0.0.1); den samsas med appens motor via
projektets låsfiler. `SKANNA_MOTOR_URL` + `SKANNA_MOTOR_NYCKEL` = använd en redan startad motor i stället.

| Verktyg | Motsvarar |
|---|---|
| `vanta_pa_meddelanden(projekt, sek=240)` | `bevaka.sh <projekt>` + `--mottaget`: blockerar tills användaren skriver (long-poll, högst 3400 s), returnerar och kvitterar meddelandena; `timeout: true` = inget kom, anropa igen |
| `las_meddelanden(projekt)` | okvitterade meddelanden direkt, kvitterade; varje post har `trad_id` |
| `svara(projekt, text, svar_pa?, trad_status?, titel?)` | `--svar … --svar-pa TID` (+ `--trad <rot> --status`; roten slås upp ur `svar_pa`) |
| `satt_trad(projekt, trad, status, titel?)` | `--trad TID --status arbetar/fraga/klar` (trad får vara valfri tid i tråden) |
| `satt_status(projekt, arbetar/klar, text)` | `--status arbetar "…"` / `--klar "…"` |
| `lagg_fraga(projekt, id, text, markering, titel?)` | fråga i `geometri.json` (grupp `claude`) med markering, tråden i läget fraga |
| `fraga_besvarad(projekt, id)` | `besvarad: true` |
| `las_projekt(projekt)` | geometri.json (mått, frågor), delar.json, användarens mått, Claudes status/trådar, antal okvitterade |
| `bygg(projekt)` / `byggstatus(projekt)` | `bygg_projekt.sh` i motorns kö; kod och slutet av loggen |

Arbetsgången är densamma som nedan: `vanta_pa_meddelanden` i stället för `bevaka.sh`, svara i varje tråd, `bygg`, och
vänta igen. Del-skripten skriver och läser du fortfarande som filer.

## Arbetsgång
1. Bevaka i bakgrunden (eller `vanta_pa_meddelanden` via MCP, se ovan): `bevaka.sh` (alla projekt) eller `bevaka.sh <projekt>` (Bash `run_in_background`); starta om efteråt.
   Bevakningen avslutar direkt om det finns meddelanden som du inte kvitterat (`tid` > `mottaget` i claude.json), också
   sådana som kom medan du arbetade – kvittera därför alltid med `meddela.py … --mottaget` när du läst dem.
2. Läs nya svar (`tid` > `mottaget`), titta på bilagor, uppdatera parametrar (källa → `uppmätt`), sätt `besvarad: true`.
   (`last_svar` i geometri.json används bara av äldre skanningar; trådens läge styrs av `--trad … --status`.)
3. Skriv/ändra del-skripten och kör `bygg_projekt.sh <projekt>`. I skanningar: räkna avvikelse mot `modell-mm.obj`.
4. Ställ nya frågor bara när svaret ändrar geometrin. Mät hellre i skanningen än att fråga.

Verktyg: `.venv` i hemmappen har build123d, trimesh, numpy, scipy, shapely, matplotlib, opencv, pillow(-heif).
CLI: `skanna` (video/fotomapp → modell; `--ordning sekventiell` för vridskiva, `--beskar off` om bordsplanet inte ska tas bort).

## Det användaren kan göra i appen (och vad som når dig)
- **Välj/Mät/Rita/Flytta/Peka** och **explode** är bara visning – ändrar aldrig skript, mått eller modell. Mätningar kan skickas
  som meddelande ("Jag mätte 43,70 mm …") med plats.
- **Ytor, kanter, kroppar:** `ytor.export_faces` (via `prj.del_`) skriver `kanter` (id = index i `solid.edges()`, `mitt`,
  polylinje `p`, `typ`, `radie`) och `kropp` per yta + `kroppar`. Appen låter användaren välja kanter och visar varje
  sammanhängande kropp som eget objekt. Använd alltid `prj.del_` (eller `export_faces`) så att detta följer med.
- **Fillet/fas på en kant:** appen skriver `cad/kantbehandling.json` (`del`, `kant`, `mitt`, `typ` fillet|fas, `matt`)
  och skickar samtidigt ett meddelande. Har delen ett del-skript gör `Projekt.del_()` behandlingen själv vid bygget och
  skriver `status` (ok | fel: …) – svara bara kort. Står det `fel` eller saknas del-skript: gör ändringen i skriptet själv.
- **Snittvyer:** `cad/snittvyer.json` – sparade snitt (`axel` 0/1/2 = X/Y/Z, `lage` mm, `tecken`, kamera). Hänvisar
  användaren till ett snitt ("se snittet Y = −2,2") finns planet där.
- **Sparade vyer:** `cad/vyer.json` – lista med `id`, `namn`, `kamera` (4×4, kolumnvis), `mal`, `dolda`, `flyttade`
  (`{"del-id": [x, y, z]}` i mm, eller `"del#kropp"` för en enskild kropp), `explode`, `opacitet`, `fargschema`, `tid`.
  Appen läser om filen inom ett par sekunder. Skriv hela filen på en gång (tillfällig fil + byt namn).
- **Animationer mellan sparade vyer:** `cad/animationer.json`. Vill användaren se en rörelse (borra ner, öppna ett lock):
  gör en vy per läge med rätt `flyttade` och `explode: 0`, och en animation som går mellan dem. Använd inte `spelar` +
  sprängvyn till det; den räknar om lägena efter vad som är dolt och utfällt.
  ```json
  [{"id": "anim-borrning", "namn": "Borrning", "paus": 0.5, "lage": "fram-tillbaka",
    "steg": [{"vy": "vy-borr-uppe", "sek": 2}, {"vy": "vy-borr-nere", "sek": 2}]}]
  ```
  `vy` är vyns `id`. `sek` är tiden till nästa steg (0,1–60; sista stegets tid används bara när `lage` är `"runt"`, för
  vägen tillbaka till första vyn). `paus` (0–30 s) är vilan i ändlägena, för `"runt"` i första vyn. Mjuk start och stopp
  gäller mellan ändlägena, mellanliggande vyer passeras utan stopp. Bara `flyttade` och kameran animeras (en del som
  saknas i en vy har flytten noll där); första vyns lager, färger, opacitet och snitt gäller hela tiden. Är kameran lika i
  alla vyer rörs den inte. Rotation av delar stöds inte.
  **Raderade vyer:** ett steg kan ha en egen `kopia` av vyn (samma fält som i `vyer.json`). Appen skriver den när
  animationen sparas och igen precis innan en vy raderas, så animationen spelar fast vyn är borta ur raden. Du behöver
  inte skriva `kopia` själv. Vad som gäller, i appen och webbvisaren:
  - Finns en vy med stegets `vy`-id i `vyer.json` gäller **alltid vyn**; `kopia` läses inte (den kan vara äldre).
  - Finns vyn inte gäller `kopia`. Ett steg utan båda hoppas över, och färre än två steg går inte att spela.
  - Ett skript som räknar om `flyttade` vid bygget ska alltså uppdatera vyn om den finns, annars `kopia.flyttade` i
    varje steg med det id:t. Återskapa inte en vy som användaren raderat, och ta inte bort `kopia` när du skriver filen.

  Lägg till din post utan att ändra de andra.
- **Utskrift:** *Skriv ut* kör `cad/bambu.py <projekt> --delar id,…` → Bambu Studio-projekt (X2D, 0,4 mm) med
  inställningar per objekt och plasten i objektnamnet. Se "Utskriftsinställningar per del" nedan. Ge varje
  konstruktionsdel en utskriftsorientering (`utskrift_solid`, gärna som funktion `lambda s: s.rotate(Axis.X, 180)`).

## Utskriftsinställningar per del (`cad/utskrift.json`)
Varje konstruktionsdel har egna utskriftsinställningar som användaren ändrar i appen (pilen vid Skriv ut) och
som du ändrar när användaren ber om det ("gör locket i PETG-CF med 4 väggar"):

```json
{"delar": {"lock": {"plast": "PETG-CF", "wall_loops": "4", "sparse_infill_density": "25%",
                    "top_shell_layers": "6", "bottom_shell_layers": "5",
                    "enable_support": "1", "support_type": "tree(auto)", "brim_type": "no_brim"}}}
```
- Nycklarna är Bambu Studios egna processnycklar plus `plast`; värden är strängar (som Bambu skriver dem). De här går
  alltid att redigera i appen: `plast`, `wall_loops` (vägglager), `sparse_infill_density` (infill, med %),
  `top_shell_layers`, `bottom_shell_layers`, `enable_support` (`"0"`/`"1"`) och `support_type`
  (`tree(auto)` | `normal(auto)` | `tree(manual)` | `normal(manual)`). Du får lägga till fler nycklar (t.ex. `brim_type`,
  `sparse_infill_pattern`, `layer_height`); appen visar dem under "Fler inställningar" och användaren kan ta bort dem.
- **Gällande värde:** processprofilen ("0.20mm Standard @BBL X2D") < delens `bambu` i `delar.json` (från
  `prj.del_(…, bambu={…})`, även `"plast"`) < `utskrift.json`. Skriptets värden är alltså utgångsläget; det användaren och
  du ändrar i efterhand ligger i `utskrift.json`. Ändra hellre `utskrift.json` än skriptet när användaren ber om en
  inställning – då syns det i appen och kan ångras. Ingen ombyggnad behövs.
- **Ändra:** `.venv/bin/python cad/utskrift.py <projekt> <del> plast=PETG-CF wall_loops=4 sparse_infill_density=25`
  (normaliserar värdena), `… <del> --ta-bort wall_loops` (tillbaka till skriptets värde), `cad/utskrift.py <projekt>`
  (visar alla delars gällande värden, varifrån de kommer och vilken filamentprofil plasten ger) och
  `cad/utskrift.py --plaster` (plaster med installerad X2D 0.4-profil). Redigera gärna JSON direkt, men behåll andra
  delars poster.
- **Filament (temperatur, retraktion …):** filamentnycklar per del i en nästlad `"filament"`-dict, t.ex. mot trådar i PETG:
  `{"delar": {"lock": {"plast": "PETG", "filament": {"nozzle_temperature": "240", "nozzle_temperature_initial_layer": "245",
  "filament_retraction_length": "0.8"}}}}` eller `cad/utskrift.py <projekt> lock filament.nozzle_temperature=240`
  (`--ta-bort filament.nozzle_temperature`). Nycklarna är Bambu Studios filamentnycklar (som i filamentprofilen:
  `nozzle_temperature`, `nozzle_temperature_initial_layer`, `filament_retraction_length`, `filament_max_volumetric_speed`,
  `fan_min_speed` …); värdet sätts i plastens filamentplats för alla munstycksvarianter som profilen inte lämnar `nil`.
  **Delar med samma plast delar filamentplats**, så sätt samma värden på dem; vid olika värden vinner första delen i
  ordningen och exporten varnar. Nycklar som inte är filamentinställningar ignoreras med en varning. Appen visar dem som
  `filament.<nyckel>` under "Fler inställningar". Skriptet kan sätta detsamma i `bambu={"filament": {…}}`.
- **Stödplast (X2D:s hjälpmunstycke):** `"stodplast": "PLA"` per del (eller `cad/utskrift.py <projekt> <del>
  stodplast=PLA`; `ingen` = av). Stödets kontaktyta (interface) skrivs då i den plasten på hjälpmunstycket (Bowden,
  extruder 2) – t.ex. PLA mot PETG-CF, som släpper lätt. Kräver `enable_support` `"1"` (annars varnar exporten och
  hoppar över det). Exporten lägger till en filamentplats för stödplasten, sätter objektets
  `support_interface_filament` till den och mappar platsen till hjälpmunstycket (`filament_map` "2",
  `filament_map_mode` "Manual"). Kombinera gärna med `support_top_z_distance 0` och `support_interface_spacing 0`.
  Mappningen är härledd ur en riktig X2D-export (extruder_type ["Direct Drive", "Bowden"]); att Bambu Studio läser den
  så är inte provat härifrån – be användaren kontrollera i Studio att stödplatsen står på hjälpmunstycket.
- **Plast:** `PLA`, `PLA Matte`, `PETG`, `PETG HF`, `PETG-CF`, `ABS`, `ASA`, `PC`, `PA6-CF`, `TPU 95A` … slås upp som
  "Bambu <plast>[ Basic] @BBL X2D 0.4 nozzle" (annars "Generic <plast>"). Saknas en installerad profil används
  basplasten (`PETG-CF2` → PETG) eller PLA, och exporten skriver en varning som appen visar. Plasten står alltid i
  objektnamnet: "Lock (PETG-CF)". Delar med olika plast får varsin filamentplats i projektet (mallar per plast byggs i
  `bambu/x2d-<plast>-project_settings.json` första gången). Utan plast: PLA.
- **När användaren ändrar** något i appen kommer ett svar med `fraga_id: "parameter"`, `fraga: "Utskrift: <delnamn>"`
  och t.ex. `"Utskrift för Lock (lock): Plast (plast) = PETG-CF, Vägglager (wall_loops) = 4 (ändrat i appen, …)"`.
  Det är ingen tråd; ta hänsyn till det (t.ex. väggtjocklek i PETG-CF, toleranser) och svara bara om det påverkar
  konstruktionen.
- **Byt namn på projekt:** användaren kan byta namn på ett projekt i projektlistan. Då byter projektmappen namn (och
  `projekt.json` → `namn`), så projektets sökväg ändras. Arbetar du med ett projekt vars mapp plötsligt saknas: leta upp
  det nya namnet i samma mapp (skanningar behåller `.modell`) och fortsätt där.
- **Radera:** användaren kan radera en del i objektträdet. Delen hamnar i `cad/objekt.json` → `"borttagna"` (visas inte,
  skrivs inte ut), och gör delens del-skript (fältet `skript` i delar.json, som `prj.del_` skriver) bara den delen tas
  skriptet bort. Du får ett meddelande; ligger skriptet kvar (det gör fler delar) – ta bort delen ur skriptet om användaren
  vill, och låt `borttagna` vara. Ta inte tillbaka en raderad del utan att användaren ber om det.
- **Objektträdet:** `cad/objekt.json` (`dolda`, `ordning`, `namn`, `beskrivningar`, `foraldrar`) är användarens: släckta
  lager, ordning, egna namn och beskrivningar på delar, och var en del ligger i trädet (`foraldrar`: del → förälder, `""` =
  översta nivån; går före `foralder` i delar.json). Appen visar och exporterar delarna med de namnen (också i Bambu
  Studio). Byter användaren namn kommer en rad i loggen ("Bytte namn på delen …") – använd det namnet när du pratar om
  delen. Flyttar användaren en del i trädet får du ett meddelande; skriv gärna om `foralder=` i skriptet så att det
  stämmer, men ändra inte objekt.json själv.
- **Färger** sätts av appen (färgschema per projekt); `farg` i `delar.json` används bara med schemat "Delarnas egna färger".

## Historik i git (appen committar, inte du)
Om projektet ligger i ett git-repo gör appen automatiskt en commit av projektets `cad/` och `projekt.json` när en ändring
har satt sig (efter att du satt `status` till något annat än `arbetar`, när användaren ändrat något, vid projektbyte och när appen stängs).
Projektets `.gitignore` håller bilder, video och mesh utanför (och i projekt med del-skript även byggresultat: STEP/STL/3MF/`-ytor.json`).
Commit-rubriken tas från första raden i ditt senaste meddelande i `claude.json` – skriv den som en kort sammanfattning av ändringen.
Committa, pusha eller skriv om historiken inte själv. Går användaren tillbaka till en tidigare version får du ett `svar.json`-meddelande
("Historik"): filerna i `cad/` (utom samtalet) är då som i den versionen – läs om skripten innan du fortsätter.

## Tester (`tester/testa.sh`)
Hela testsviten: skripten, kompilering av appen, testprojektet `tester/fixtur/Testlåda` (byggs ur sina del-skript),
Python-tester för `cad/` (`tester/python`) och UI-scenarier där appen körs osynligt (`tester/ui/scenarier.swift`).
`bygg-beta.sh` bygger bara om Skanna Beta när allt går igenom. Ändrar du något i `cad/*.py` (utskrift, export, ytor,
projekt): kör `tester/testa.sh` och lägg gärna till ett test i `tester/python`.


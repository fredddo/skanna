# Patentfigurer – hur numreringen fungerar

Menyn **Projekt ▸ Patentfigurer …** öppnar en ruta som visar senaste ritningen och listan med siffror och
benämningar. Att öppna rutan ritar ingenting. Knappen **Rita figurerna** ritar de synliga delarna som patentritning
till `cad/patentfigurer.pdf`; samma sak gör `.venv/bin/python cad/patent.py <projekt>` från terminalen. Ritningen följer de formella kraven för ritningar hos EPO och PRV:

- svarta linjer på vit botten, utan färg, skuggning eller dolda kanter;
- A4 med fasta marginaler;
- inga mått och ingen text utom figurnummer och hänvisningssiffror.

Den här filen beskriver vad som bestämmer numreringen, och var man ändrar när byrån vill numrera på sitt eget sätt.

## Två sorters nummer

| | Exempel | Vem bestämmer | Var det ändras |
|---|---|---|---|
| **Figurnummer** | Fig. 1, Fig. 2 … | Ritningen, i ordningen nedan | Ordningen av sparade snitt i appen |
| **Hänvisningssiffror** | 10, 12, 30a … | Beskrivningen och kraven, dvs. byrån | Rutan, eller `cad/patent.json` |

### Figurnummer

Figurerna numreras i den ordning de ritas. Beskrivningen hänvisar sedan till dem, till exempel "Fig. 2 visar ett tvärsnitt …".

1. **Fig. 1:** vy av delarna, från första sparade vyn i `cad/vyer.json`. Finns ingen sparad vy blir det en isometrisk vy.
2. **Fig. 2 …:** ett tvärsnitt per sparat snitt i `cad/snittvyer.json`, i samma ordning som i appens lista. Snittytorna
   är snedstreckade, och riktningen på strecken växlar mellan delar.
3. **Sista figuren:** en detaljförstoring av en del av första snittet. Cirkeln i snittet är märkt med detaljfigurens nummer.

Om byrån vill ha figurerna i en annan ordning sorterar man om eller lägger till sparade snitt i appen och ritar om.
Beskrivningens figurförteckning måste då följa med.

### Hänvisningssiffror – `cad/patent.json` är listan som gäller

En hänvisningssiffra är ett namn på en komponent. Samma lista måste gälla i ritningen, i beskrivningen och i kraven,
där siffran ofta står inom parentes, till exempel "en distansring (12)". Det är texten som avgör vilka komponenter som
ska ha en siffra. Därför är det byråns numrering som gäller, och ritningen anpassas efter den genom `cad/patent.json`:

```json
{
  "siffror": {
    "cellbadd": "10",
    "distansring": "12"
  },
  "benamningar": {
    "cellbadd": "cellbädd",
    "distansring": "distansring"
  },
  "detalj": [64.27, -2.43, 33.73]
}
```

- **`siffror`:** en del i appen (dess id, som i `cad/delar.json`) mappas till siffran som visas. Siffran är text, så
  "30a" och "12'" fungerar också.
- **`benamningar`:** del-id → ordet som står i beskrivningen bredvid siffran, till exempel "distansring". Det här är
  texten till siffrorna. Ritningen visar bara siffran, så benämningen finns bara här och i förteckningen.
- **`detalj`:** detaljcirkelns mitt och radie, `[x, y, r]` i mm i första snittets 2D-ram. Ändra värdena för att flytta
  eller förstora den.

**Så fungerar det:**

1. Första gången rutan öppnas föreslås siffror: 10, 12, 14 … i den ordning delarna ritas. Benämningen föreslås ur
   delens namn i appen, utan numrering och mått: "7.1 Bussning borrplatta (×2)" blir "bussning borrplatta" och
   "9 Borr Ø108" blir "borr". Båda sparas i `patent.json`.
2. Siffror som redan står i filen skrivs aldrig över. Bara nya delar får en siffra, nämligen nästa lediga jämna tal.
3. Varje ritning skriver också förteckningen över hänvisningsbeteckningar bredvid PDF:en, som
   `cad/patentfigurer-hanvisningar.txt`: en rad per siffra, i nummerordning, med benämningen. Samma text kopieras med
   **Kopiera förteckningen** i rutan och kan klistras in i beskrivningen eller skickas till byrån.
4. Får flera delar samma siffra blir de en rad i förteckningen. Det är så man märker likadana element, till exempel
   sex styrstift.

**Arbetsgången med byrån:**

1. Rita figurerna och skicka PDF:en, med siffrorna som föreslagits.
2. Byrån skriver beskrivningen och numrerar som de vill.
3. Ändra siffror och benämningar i rutan så att de stämmer med texten. Ändringarna sparas direkt. Det går också att ändra
   i `cad/patent.json` för hand, eller att be Claude i chatten, till exempel "distansringen ska vara 30 och cellbädden 32".
4. Tryck **Rita om figurerna**. Figurerna, siffrorna och förteckningen följer med.
5. Ta bort en del ur `siffror` för att den inte ska ha någon siffra. Den får då nästa lediga tal vid nästa ritning. För
   att den inte ska ritas alls döljer man den i appen.

## Begränsningar (prototyp)

- **Bara hela delar har siffror.** Byråer numrerar ofta också detaljer på en del, till exempel en fläns som 12a eller ett
  hål som 14. Det stöds inte än. Det kräver att en siffra kan pekas mot en yta eller punkt på delen. Då blir det en ny
  nyckel i `patent.json` bredvid `siffror`, och den här filen ska uppdateras.
- **Bara delar med STEP-fil ritas.** Skannade nät har inga riktiga kanter.
- **Siffrorna placeras automatiskt** i en kolumn till vänster eller höger om figuren. I trånga vyer kan en siffra behöva
  flyttas för hand.
- **En figur per sida.**

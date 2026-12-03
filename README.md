# Sambro City (titolo provvisorio)

Open world 3D low-poly ambientato a San Benedetto Val di Sambro (BO), fatto con Godot 4.7.

## Come aprirlo
1. Avvia `Godot_v4.7.2-stable_win64.exe`
2. **Importa** → seleziona `project.godot` in questa cartella
3. Premi **F5** (o il tasto ▶ in alto a destra)

## Comandi
| Tasto | Azione |
|---|---|
| WASD / frecce | muoversi / guidare |
| Mouse | ruotare la telecamera |
| Shift | correre |
| Spazio | saltare / freno a mano |
| E (o F) | salire / scendere dall'auto |
| R | raddrizzare l'auto |
| Esc | liberare il mouse (clic per ricatturarlo) |
| F1 | nascondere l'aiuto |

## Struttura
- `scripts/game.gd` – scena principale: input, ambiente, auto, salire/scendere
- `scripts/map_builder.gd` – genera terreno con le quote reali, strade adagiate sui pendii, case in stile locale, boschi e acqua
- `scripts/terrain_dem.gd` – legge le tessere altimetriche
- `scripts/road_builder.gd` – strade: marciapiedi con cordolo, mezzeria, strisce pedonali, lampioni, guardrail, scarpate, targhe con i nomi delle vie, collisione dell'asfalto
- `scripts/player.gd` – personaggio a piedi
- `scripts/car.gd` – auto (VehicleBody3D, muso verso +Z)
- `scripts/camera_rig.gd` – telecamera in terza persona
- `scripts/hud.gd` – interfaccia
- `data/osm_raw.json` – dati OpenStreetMap del capoluogo (bbox 44.205,11.215 → 44.228,11.255)
- `data/osm_extra.json` – piazze (place=square), parcheggi, campi sportivi e parchi
- `data/terrain/` – tessere altimetriche Terrarium zoom 14 (x 8701–8704, y 5942–5944)

## Dati mappa
© OpenStreetMap contributors, licenza ODbL. Per riscaricarli o allargare la zona si usa
l'Overpass API con una query su `highway`, `building`, `landuse`, `natural`, `waterway`, `railway`.

## Altimetria
Fonte principale: **DTM 5x5 m della Regione Emilia-Romagna** (WCS `servizigis.regione.emilia-romagna.it/wcs/dtm5x5`, EPSG:7791, CC-BY 4.0),
scaricato e ricampionato sulla griglia del gioco con `python tools/fetch_dtm.py 4` in `data/dtm/`.
Verificato con 23 quote di Street View (`data/elevation_control.json`): errore locale ±0.5 m (prima ±3.5 m).
Fuori dalla copertura si usa il modello sotto, corretto dello scarto medio.

Quote da AWS Terrain Tiles (formato Terrarium, `https://s3.amazonaws.com/elevation-tiles-prod/terrarium/14/{x}/{y}.png`),
derivate da SRTM/EU-DEM e altre fonti aperte. Altezza = R·256 + G + B/256 − 32768.
Il centro della mappa è a ~585 m s.l.m. (y = 0 nel gioco).

## Stile degli edifici
Ripreso da un giro su Street View in piazza / Via Risorgimento: intonaci ocra, arancio e salmone,
persiane marroni (qualcuna verde), zoccolo in pietra grigia, palazzine 3–4 piani con balconi in ferro,
negozi con vetrine e tende al piano terra, campanile in arenaria.
Secondo giro (Via Roma, Via Marconi, SP60, Via della Collina, Via Caduti del Lavoro, Via della Chiesa,
Provinciale S. Andrea): condomini anni '70 chiari, villette in mattoni, case in sasso, marciapiedi in porfido
in centro, lampioni a braccio, strade di campagna strette senza segnaletica.
## Dati aggiuntivi e strumenti
- `data/building_overrides.json` – schede edifici da Street View (colore, piani, persiane, balconi, negozi, portici, basamento in pietra, tetto...)
- `data/buildings_extra.json` – edifici mancanti in OSM, ricalcati dall'ortofoto
- `data/elevation_control.json` – quote di controllo dalle panoramiche di Street View
- `tools/fetch_dtm.py`, `tools/wcs_tiff.py` – download del DTM regionale
- `data/pois.json` – bar, negozi, banche... (Google Maps) → insegne sulle facciate
- `data/osm_detail.json` – barriere, POI e arredi OSM (scarsi in questa zona)
- `shaders/terrain.gdshader` – dettaglio procedurale del terreno (erba, terra, roccia, micro-rilievo)
- `tools/sv_plan.py`, `tools/sv_views.py` – pianificano il giro su Street View e associano le facciate agli id OSM
- `tools/ortho_overlay.py` – disegna edifici/strade/POI OSM sopra l'ortofoto AGEA 2020 della Regione
  (WMS `https://servizigis.regione.emilia-romagna.it/wms/agea2020_rgb`, layer `Agea2020_RGB`)

Gli edifici con `level`/`layer` negativo (es. il parcheggio interrato sotto la piazza) non vengono costruiti.
Nelle schede edifici: `portico_street` / `front_street` indicano su quale via stanno portici e vetrine. Ogni facciata parte dalla quota della propria strada.

## Server MCP per Claude (godot-mcp)
- Server: `C:\Users\Black\Desktop\Tool\godot-mcp` (github.com/alexmeckes/godot-mcp, MIT, compilato dai sorgenti con `npm ci --ignore-scripts` + `npm run build`)
- Registrato per questo progetto in `.mcp.json`; plugin editor in `addons/godot_ai_bridge` (attivo in `project.godot`, autoload `GodotAIBridgeRuntime`)
- Per usarlo: aprire il progetto nell'editor di Godot (il plugin avvia un server su 127.0.0.1:6550) e avviare Claude Code in questa cartella.
- Il codice di accoppiamento e' in `.godot/godot-ai-bridge.json`: e' privato, non va condiviso (escluso da `.gitignore`).
## Secondo giro Street View (dicembre 2026)

- 71 nuove schede in `data/building_overrides.json` per le vie fuori dal centro (Via Marconi, Via Belvedere, Via delle Rose, Via Bologna, Via dell'Amarolo...), prese da 80 inquadrature calcolate con `tools/sv_views.py tools/panos2.txt`. Circa 20 edifici restano senza scheda perche' coperti dalla vegetazione.
- Chiesa e campanile rifatti dalle foto di Wikimedia Commons: facciata giallo paglia, campanile con cella ad arco, orologio bianco e cuspide in pietra grigia.
- Alberi nei giardini del paese (fino a 1800), fuori da strade, cortili pavimentati, piazze e scarpate.
- Crediti HUD: aggiunto il DTM 5 m della Regione Emilia-Romagna.

## Insegne dei locali (dicembre 2026)

- `data/pois.json` accetta per ogni locale: `sign` (testo dell'insegna vera), `bg`/`fg` (colori del pannello e del testo), `cross` (croce a bandiera). Valori presi da Street View per Bar Sport, Tabaccheria Lambro, Bayon's, Coop, Farmacia Speghini, Parafarmacia, BCC Felsinea e Municipio.
- Se due locali stanno sulla stessa facciata, le insegne vanno affiancate. Le insegne stanno sopra le tende da sole.
- Pizzeria Lo Stuzzichino e Parrucchiere Giada Flash non si vedono da nessuna panoramica e restano generici.

## Strisce chiare a bordo strada (dicembre 2026)

- Marciapiedi: i buchi fino a ~16 m senza incroci vengono chiusi e i tratti sotto ~28 m tolti, cosi' non restano spezzoni isolati.
- Cortili pavimentati: solo entro ~2.5 m dalle case (prima 4 m, che con la griglia da 4 m davano aloni chiari larghi).
- Scarpate create dalle strade: niente roccia chiara (lo shader del terreno legge `UV.x` = roccia ammessa).
- Suolo del paese piu' verde (`TOWN_GROUND`).

## Zone dalle foto Street View dell'utente (dicembre 2026)

- **Centro Sportivo F. Taglioli:**
  - Campo da calcio in erba sintetica con linee complete, porte, fascia in terra rossa, recinzione verde e quattro torri faro.
  - Basket rosso mattone con aree azzurre e canestri.
  - Polivalente blu (Tutti su!!!) e area skate verde con rampe calpestabili. Questi due mancano su OSM e sono in `data/areas_extra.json`.
  - I campi vicini sono spianati alla stessa quota, senza alberi sopra, e disegnati sopra parcheggi e piazzali.
- **Edifici:**
  - Coop: corpo moderno grigio con tetto a falde, tende rosse e scritta grande.
  - Palazzine crema con zoccolo in pietra sotto la SP60.
  - Torre arancione del ristorante Lo Stuzzichino.
  - Via Caduti del Lavoro: condominio arancione, edificio giallo con garage, edificio bianco a terrazze.
- **Campanile:** cella campanaria con persiane verdi.
- **Insegne:** mai su pareti addossate ad altri edifici. Il campo `scale` in `pois.json` le ingrandisce.

## Ristorante e porticato di Via Bosco dei Grilli (dicembre 2026)

- `data/buildings_extra.json`: aggiunti il lungo porticato a nord del parcheggio (id -2) e il corpo basso del ristorante Lo Stuzzichino (id -3), ricalcati sull'ortofoto. Edifici OSM vicini come riferimento: 1530 e 1515.
- Nuovo campo nelle schede: `canopy: wood` + `canopy_side: [x, z]`. Crea una tettoia sporgente con falda in legno, pilastri in cemento, trave, travetti e puntoni diagonali, sulle facciate rivolte verso quel lato.
- Niente alberi dei giardini sui parcheggi (`_no_tree_polys`).

## Arredo e segnaletica delle vie (dicembre 2026)

- `scripts/street_furniture.gd`: oggetti dai nodi OSM di `osm_detail.json`, piu' gruppi di cassonetti generati ogni ~300 m lungo le vie del paese. Oggetti: isole ecologiche (indifferenziata, carta, plastica, organico, campana del vetro), fontanelle in ghisa, panchine, distributore con pensilina e colonnine, fermate dell'autobus con pensilina, bacheche dei sentieri. Ogni oggetto ha la sua collisione.
- Cartelli in `road_builder.gd`:
  - STOP con linea d'arresto dove una via sbuca su una strada piu' importante.
  - Attraversamento pedonale accanto alle strisce.
  - Inizio paese `San Benedetto Val di Sambro` + limite 50 sulle provinciali, solo alle entrate vere (almeno 40 m di campagna prima, 80 m di paese dopo, 300 m tra un cartello e l'altro).
- Recinzioni dei giardini piu' frequenti: bastano 2 m di giardino e una casa entro 20 m.

## Muri di sostegno e terreno di dettaglio (dicembre 2026)

- **Dove:** sul lato a monte delle strade che tagliano la collina (terreno vero piu' alto di 1,3 m a 3 m dal bordo). Esclusi incroci, passi carrai e i punti con case a monte entro 12 m, dove la facciata fa gia' da muro.
- **Posizione:** dietro il marciapiede, oppure a 1,2 m dall'asfalto se non c'e' marciapiede.
- **Forma:** alti fino a 4,5 m, con copertina chiara, e si abbassano a zero alle estremita' di ogni tratto.
- **Materiale:** pietra a corsi sfalsati con malta piu' scura nel paese vecchio (entro ~300 m dal centro) e su parte delle altre vie; cemento a pannelli altrove.
- **Terreno di dettaglio** (`ScarpateDettaglio`): dietro ogni muro c'e' una scarpata a righe fini (0,4 / 1,2 / 2,5 / 4 / 6 / 8,5 / 11,5 / 15 / 19 m) che parte dalla cima del muro e si raccorda al terreno a griglia da 4 m. Si ferma prima di case e altre strade e non fa pieghe nelle curve. Usa lo stesso shader del terreno (`map.commit_terrain_st`) e ha la sua collisione: ci si cammina sopra.
- **Terreno a 4 m:** resta spianato sotto, quindi non buca ne' marciapiedi ne' strada. `map.mesh_height_at` restituisce la quota esatta dei suoi triangoli.
- **Alberi e recinzioni:** niente alberi sulle celle coperte dalla scarpata (`is_overlay`) e niente recinzioni dei giardini dove c'e' il muro.
- `map.wall_spots`: posizioni dei muri, usate dalle prove e dalle telecamere.

- **Cunei d'erba davanti ai muri:** vicino a incroci e tornanti il terreno a 4 m prende la quota della strada vicina e spuntava davanti al muro (144 casi su 1999, fino a 2,6 m). Ora il muro c'e' solo se il terreno tra bordo strada e muro resta sotto la strada (`_front_clear`): 0 casi residui. Altrimenti il muro termina col suo raccordo e resta la scarpata naturale.
- **Campi sportivi:** lo spianamento non tocca piu' le celle entro 3 m dalla strada, quindi niente denti d'erba sull'asfalto lungo Via Risorgimento.

## Tribune (dicembre 2026)

- Gli edifici OSM `building=grandstand` non sono piu' blocchi chiusi: `_grandstand` li costruisce come file di gradoni in cemento (alzata ~0,42 m, pedate alternate chiaro/scuro), con fianchi a scalini, muro di schiena e ringhiera in cima.
- Il gradino piu' basso guarda il campo sportivo piu' vicino. I gradoni hanno la loro collisione: ci si puo' salire.
- La scheda `stand_roof: true` aggiunge una tettoia a sbalzo su pilastri: usata per la tribuna coperta del Centro Sportivo Comunale (823526570). Quella del Taglioli (821233959) resta scoperta.

## Terreno smooth, raccordi agli incroci e prime texture (dicembre 2026)

- **Spianamento sotto le strade** (`_flatten_under_roads`):
  - Fascia piana stretta: carreggiata + 2,5 m, prima era 5 m e sembrava un terrazzo.
  - Raccordo lungo in proporzione allo scavo: 24-60 m.
  - Fuori dalla carreggiata la quota e' una media pesata di tutte le strade vicine: niente scalini dove due strade a quote diverse si avvicinano.
  - 8 passate di levigatura, ma mai entro 4 m dal bordo strada, cosi' i marciapiedi restano puliti.
  - Spigoli artificiali nella fascia 8-30 m dalle strade: da 3199 a ~230.
- **Torrenti:**
  - Lo scavo resta al massimo 3 m sotto il fondovalle locale, mentre prima arrivava a trincee di 15 m dove il tracciato OSM sale sul fianco della valle. Li' l'acqua non si disegna (tombino).
  - Le sponde si allungano fino a incontrare il terreno, a ~30 gradi.
  - L'argine sul lato a valle e' largo 3 m, non un ripiano largo quanto la sponda.
- **Raccordi curvi agli incroci** (`_junction_fillets`): dove una via si immette in un'altra, i due spigoli diventano curve d'asfalto tangenti ai bordi (Bezier, raggio 3-7 m, piu' ampio negli angoli acuti). Li crea la via di rango minore, non nelle continuazioni. Sono 142.
- **Texture procedurali** (`shaders/surface_detail.gdshader`), sopra il colore dei vertici e senza immagini esterne:
  - Asfalto: grana, granelli, rappezzi, toni larghi.
  - Intonaco: macchie, colature, grana; i vetri restano lisci.
  - Tetti: coppi a file sfalsate con toni diversi, ghiaia sui tetti piani.
  - Pietra e cemento dei muri di sostegno.
  - La grana svanisce con la distanza: niente sfarfallio.

## Auto e alberi più realistici

**Auto** (`scripts/car_model.gd`): quattro carrozzerie generiche generate a codice, senza modelli esterni né marchi reali: utilitaria, berlina, station wagon e furgoncino.
- La scocca è fatta di sezioni arrotondate lungo l'auto, con muso e coda smussati e i passaruota ritagliati.
- L'abitacolo ha vetri incorniciati dai montanti.
- Ogni carrozzeria ha fari, frecce, fanali, griglia, specchietti, maniglie, linee delle porte e targhe bianche con le bande blu.
- Le ruote hanno la spalla arrotondata e cerchi in lega a 5 razze o con copricerchio.
- La vernice è pastello o metallizzata con trasparente; i colori sono pesati come in un parcheggio italiano, con prevalenza di bianco, grigio e nero.
- Le mesh sono costruite una sola volta e condivise: ogni auto cambia solo il materiale della vernice.
- Passo, carreggiata e forme di collisione dipendono dal modello.

**Alberi** (`scripts/tree_model.gd`, `shaders/foliage.gdshader`):
- Specie: faggio, roverella e castagno, con chioma a ciuffi e rami principali. Le conifere dei rimboschimenti sono a palchi frastagliati e crescono a macchie nei boschi.
- Due livelli di dettaglio: sotto i 260 m l'albero è completo; oltre, una versione da poche decine di triangoli senza ombre. Il passaggio tra i due è in dissolvenza.
- Lo shader delle foglie dà a ogni albero una tinta leggermente diversa e aggiunge ciuffi chiari e scuri, la luce che filtra tra le foglie e un leggero vento.

## Facciate e finestre in rilievo

Le finestre non sono più rettangoli dipinti sul muro (`_window` in `scripts/map_builder.gd`):
- **Cornice:** architrave e stipiti sporgenti di circa 8 cm, con le spallette in ombra, e un davanzale in pietra.
- **Vetro:** leggermente arretrato, lucido e riflettente (shader `surface_detail`). Circa una finestra su tre ha una tenda chiara.
- **Serramento:** due ante con traverso, in legno scuro oppure bianco a seconda dell'edificio.
- **Persiane alla veneziana:** hanno telaio e lamelle. Sono aperte, chiuse (circa una su cinque) o con una sola anta chiusa.
- **Tapparelle:** nei condomini il cassonetto ha la tapparella abbassata a varie altezze.
- **Piano terra:** inferriate su molte finestre.
- **Portoni:** in legno a due ante con riquadri, maniglie in ottone, sopraluce, cornice in rilievo e gradino in pietra.
- **Pluviali:** in rame o lamiera, uno per facciata.

Per tenere bassi i tempi, le parti dove la profondità non si vede (serramenti, lamelle, sbarre) sono rettangoli singoli. La generazione del mondo passa da circa 13 a circa 15 secondi.

## Terreno ed erba

**Shader del terreno** (`shaders/terrain.gdshader`), tutto procedurale:
- **Prati:** zone più secche color paglia e zone più verdi su grande scala, macchie di trifoglio, chiazze di terra e, da vicino, una trama fine di fili d'erba.
- **Boschi:** lettiera di foglie secche tra il verde.
- **Campi:** file di coltivazione o di sfalcio, con una direzione diversa per ogni appezzamento.
- **Pendii ripidi:** roccia a strati orizzontali, come l'arenaria e la marna dell'Appennino, proiettata in modo da non stirarsi sulle pareti.
- **Superfici pavimentate:** lastre con le fughe.

**Erba in 3D** (`scripts/grass_field.gd`, `shaders/grass.gdshader`):
- Circa 18.000 ciuffi da 8 fili, in un cerchio di 32 m che segue la telecamera.
- Valgono su tutta la mappa senza calcolare posizioni durante la generazione: quota, densità e colore arrivano da tre texture costruite dal terreno.
- I ciuffi poggiano sugli stessi triangoli della mesh del terreno, quindi non galleggiano.
- Niente erba su strade e marciapiedi (3 m di margine), piazze, cortili, campi sportivi, parcheggi, acqua, dentro le case e sulle scarpate dei muri di sostegno.
- Il colore segue il prato sotto, con le punte più chiare. Nei prati ogni tanto spunta un fiore bianco, giallo o viola.
- L'erba si muove col vento e sfuma verso il bordo del cerchio.

## Tetti e comignoli

I dettagli dei tetti stanno in `_roof_extras` di `scripts/map_builder.gd` e valgono sia per i tetti a padiglione sia per quelli a capanna e a punta:
- **Gronde:** fascia frontale e sottogronda. In poco più della metà delle case vecchie il sottogronda è un tavolato di legno con i travetti a vista, ogni 65 cm circa.
- **Canali di gronda:** in rame o lamiera, dello stesso materiale del pluviale della casa.
- **Coppi di colmo:** sul colmo e sui displuvi dei tetti a padiglione.
- **Fasce sui timpani:** anche lungo i lati inclinati dei tetti a capanna.
- **Comignoli:** da 1 a 3 per casa, secondo la superficie. La canna è intonacata come la casa oppure in mattoni, con lastra in cima, bocca scura su quattro pilastrini e cappello di coppi a due falde. Poggiano sulla falda alla quota giusta.
- **Antenne TV e parabole:** l'antenna c'è su circa metà delle case, sul colmo, con due culle di elementi. Ogni tanto il palo porta anche una parabola bianca rivolta a sud.

## Strade e marciapiedi

Carreggiate, marciapiedi e cordoli hanno coordinate "lungo la via" (UV = scostamento laterale e distanza in metri; UV2 = metà larghezza e un flag). Il tipo di superficie è scritto nell'alfa del colore. Su queste informazioni `shaders/surface_detail.gdshader` disegna tutto allineato alla strada.

- **Asfalto:** due tracce delle ruote per corsia, un po' più scure e lucide; bordi consumati e impolverati; crepe longitudinali e qualche crepa trasversale; rappezzi rettangolari degli scavi.
- **Tombini e caditoie:** tombini in ghisa a griglia circa ogni 35 m; caditoie a bordo strada circa ogni 22 m, alternando il lato.
- **Marciapiedi:** in masselli 20×10 cm posati a correre, con qualche macchia. In centro paese sono in porfido a cubetti da 10 cm, con toni rossastri e grigi.
- **Cordoli:** in pietra, a blocchi di circa 1 m con i giunti.
- **Strisce:** consumate a chiazze.

Da lontano i dettagli fini sfumano, così non sfarfallano.

## Traffico e pedoni

Tutto sta in `scripts/traffic.gd`, aggiunto da `game.gd` dopo la mappa.

**Auto**
- Sono 12 auto, con gli stessi modelli e colori di quelle parcheggiate. Compaiono e spariscono tra 90 e 330 m dal giocatore, fuori vista.
- Seguono le strade carrabili (escluse quelle di servizio) tenendo la destra.
- A fine via scelgono una delle strade che partono da quell'incrocio: il grafo si costruisce all'avvio unendo le vie i cui punti distano meno di 4 m.
- Viaggiano a circa 45 km/h, 54 sulle provinciali e 22 nelle zone residenziali, e rallentano in curva.
- Si fermano dietro un'altra auto, davanti al giocatore o alla sua auto. Le auto parcheggiate sul loro lato le superano scartando a sinistra.
- Aspettano all'imbocco se l'incrocio è occupato. Dopo 4 s di attesa aggirano l'ostacolo; dopo 12 s fanno inversione.
- Le ruote girano. Sono corpi cinematici: il giocatore ci sbatte contro.

**Pedoni**
- Sono 26, sui marciapiedi entro 140 m (i percorsi li salva `road_builder`).
- Vanno avanti e indietro con soste ogni tanto e si scansano quando si incrociano.
- Hanno vestiti, carnagione e altezza diversi; gli anziani hanno i capelli grigi e camminano più lenti. Qualcuno porta la borsa della spesa.
- Se arriva l'auto del giocatore si fermano.

**Prova** (`traffic_check.gd`, 60 s): nessuna sovrapposizione tra auto, sempre sulla corsia di destra, attesa massima 1,9 s.

## Pugni, investimenti e incidenti

- **Pugno:** clic sinistro (con il mouse catturato) oppure Q, solo a piedi. Il braccio destro scatta in avanti e colpisce il pedone più vicino davanti, entro circa 1,4 m.
- **Pedone colpito:** viene spinto, cade all'indietro e scivola fino a fermarsi. A terra non fa più da ostacolo. Dopo circa 5 s si rialza e scappa.
- **Panico:** i passanti entro 28 m da chi viene colpito scappano correndo; gli anziani sono più lenti. Aggirano i muri cercando il suolo con un raggio e dopo 10 s rallentano.
- **Investimenti:** l'auto del giocatore, quelle del traffico e i relitti sopra i 9 km/h buttano a terra i pedoni che toccano. La spinta segue la velocità dell'auto e un pedone preso forte rimbalza.
- **Collisioni a piedi:** il giocatore sbatte contro i pedoni che camminano (layer di collisione 5).
- **Tamponamenti:** le auto del traffico sono corpi rigidi "congelati" che si muovono a comando. Se l'auto del giocatore le tampona si sbloccano e diventano fisiche, con massa di 1100 kg: vengono spinte via e restano lì finché non si è lontani.
- Le auto del traffico si fermano anche per i pedoni che scappano in strada o sono a terra.

Test `gta_test.gd`:
- pugno: il pedone va a terra, 3 passanti scappano, dopo 6 s si rialza e fugge;
- investimento a 40 km/h: pedone sbalzato;
- tamponamento: l'auto del traffico diventa un relitto fisico.

## Danni alle auto

Il componente `scripts/car_damage.gd` vale per le auto del giocatore, per quelle parcheggiate e per le auto del traffico dopo un tamponamento.

- **Urti:** si misurano dalla variazione brusca di velocità tra due passi di fisica. Sotto circa 15 km/h di botta non succede nulla; gli atterraggi pesano meno degli urti di lato o di fronte. Nel test, un urto a 60 km/h contro un'auto parcheggiata toglie il 23% a tutte e due.
- **Ammaccature:** alla prima botta la mesh dell'auto diventa una copia propria. I vertici vicini al punto d'urto rientrano fino a 35 cm e le normali diventano spigolose, come lamiera piegata.
- **Vetri:** con urti forti, sopra circa 40 km/h, si incrinano e diventano grigi e opachi.
- **Motore:** perde fino al 55% della spinta man mano che l'auto si danneggia.
- **Fumo e fuoco:** sotto il 45% di salute esce fumo grigio dal cofano. Sotto il 20% esce fumo nero e partono le fiamme; l'auto continua a perdere salute e dopo qualche secondo esplode. A schermo compare "L'auto va a fuoco! Scendi (E)".
- **Esplosione:**
  - effetti: lampo di luce, fiammata, l'auto salta e si ribalta;
  - rottame: resta carbonizzato e non si può più guidare;
  - dintorni: butta a terra i pedoni entro 10 m e spinge e danneggia le auto entro 9 m; le auto del traffico entro 7 m vengono sbalzate;
  - giocatore: se è ancora dentro viene sbalzato fuori.
- **HUD:** mentre guidi, sopra il tachimetro compare "Carrozzeria NN%", bianco, poi arancione, poi rosso.

## Carabinieri e ricercato

Tutto sta in `scripts/police.gd`.

**Stazione**
- È quella reale: Via Roma 45, presa dal nodo OpenStreetMap 4762855490 (`amenity=police`, Arma dei Carabinieri). È registrata in `data/pois.json` con il tipo `carabinieri`.
- L'edificio ha l'insegna "CARABINIERI" e il tricolore.
- Sulla strada davanti sono parcheggiate due auto di servizio. Si possono rubare, ma è un reato.

**Stelle**
- Ogni reato aggiunge calore:
  - pugno 35, investimento 70, incidente con un'auto del traffico 25, esplosione vicina 150;
  - aggredire o investire un carabiniere 130 o 180, con almeno 2 stelle;
  - rubare un'auto dei Carabinieri 40, danneggiarle 60.
- Soglie: 1★ da 30, 2★ da 120, 3★ da 300, 4★ da 600, 5★ da 1000.
- Le stelle sono in alto a destra. Lampeggiano quando le pattuglie sono in zona ma ti hanno perso di vista.
- Se non ti vedono per 10 s + 5 s per stella compare "SEMINATI" e le stelle si azzerano. Il conto parte solo dopo il primo avvistamento: prima sanno dove sei per la chiamata.

**Pattuglie**
- Sono tante quante le stelle, al massimo 4, e la prima esce dalla stazione.
- Sono auto fisiche guidate da un'IA:
  - **percorso:** il più breve sul grafo stradale (circa 2400 nodi ogni 8 m), con Dijkstra dal giocatore ricalcolato ogni secondo;
  - **visuale libera:** a meno di 45 m puntano dritte;
  - **velocità:** limitata in curva, fino a circa 60 km/h e un po' di più a ogni stella;
  - **manovre:** retromarcia lenta per girarsi e per disincastrarsi;
  - **stabilità:** baricentro basso e una coppia che le tiene dritte.
- Livrea blu scuro con banda rossa e scritta CARABINIERI, barra con lampeggianti blu e luce che illumina attorno. La sirena bitonale è generata al volo ed è udibile entro 140 m.
- Una pattuglia distrutta o incastrata (non si avvicina da 15 s, o da 7 s se è lontana e fuori vista) esce dall'inseguimento e ne arriva un'altra.

**A piedi e arresto**
- Vicino a te, o a fine strada se sei tra le case, scendono due carabinieri in divisa: giacca e pantaloni blu con banda rossa, bandoliera e cinturone bianchi, berretto con fascia rossa.
- Ti inseguono di corsa e si possono anche prendere a pugni o investire, ma è un reato grave.
- Se ti tengono per circa 1,2 s, a piedi o in un'auto ferma, compare "ARRESTATO": le stelle si azzerano e ricompari davanti alla stazione.

**Prove**
- `police_test.gd`: reato → pattuglia dalla stazione → 150 m di strade in 18 s → due carabinieri a piedi → arresto → ricomparsa in Via Roma.
- `police_flip.gd`: 60 s a 4 stelle; le pattuglie arrivano a 2 m, con un ribaltamento (si raddrizzano da sole).

## Salute del giocatore

- **Salute:** 100 punti, con una barra in alto a destra che passa dal verde al rosso. Ogni colpo fa lampeggiare lo schermo di rosso, più forte se il colpo è grosso. Se non ti fai male per 8 s guarisci piano, ma solo fino a 50.
- **Cosa fa male:**
  - **cadute:** oltre circa 12 m/s all'impatto; da 8 m si arriva a 58, da 20 m si muore;
  - **investimenti:** qualsiasi auto che non sia la tua, cioè traffico, pattuglie, auto spinte e relitti, sopra i 10 km/h; a 43 km/h si scende a 47;
  - **urti in auto:** chi è al volante prende il 5% dei danni dell'auto;
  - **esplosioni:** entro 10 m, più forti da vicino; se l'auto ti esplode sotto, finisci ricoverato;
  - **fiamme:** stare accanto a un'auto che brucia;
  - **manganello:** da 3 stelle i carabinieri colpiscono prima di ammanettare (9 punti ogni 0,8 s) e l'arresto arriva dopo circa 2,6 s.
- **Ricovero:** il personaggio cade a terra e compare "RICOVERATO". Dopo 3,5 s ricompari davanti al Poliambulatorio di Via Resistenza 2/1, con salute piena e senza stelle. L'indirizzo viene dalla tabella AUSL Bologna; la posizione è il civico 2 su OpenStreetMap (nodo 4762846617), registrato in `data/pois.json` con il tipo `medico` e con l'insegna.

Test `health_test.gd`: caduta da 8 m → 58; investito a 43 km/h → 47; esplosione a 2,5 m → ricoverato; poi di nuovo in piedi a 12 m dal Poliambulatorio con 100.

## Piazze vicino alla chiesa, come nella realtà

Le piazze hanno ora una scheda in `data/squares.json`, indicizzata per id OSM come le schede degli edifici. Le due vicino alla chiesa sono state ricostruite confrontando l'ortofoto AGEA 2020 con Street View:

- **Piazzale a est della chiesa** (way 714705780):
  - è a filo della strada, senza terrazza né scalinata, e il piano segue la pendenza della via;
  - il fondo è in ghiaia battuta chiara, con una fascia di porfido di 3,4 m lungo la strada;
  - una sola fila di grandi tigli lungo la via, ogni 7,5 m, con panchine in mezzo;
  - verso valle c'è la balaustra bianca con i lampioni a globo.
- **Piazzetta a ovest** (way 974124545): porfido a filo strada, un solo albero giovane al centro e due tavoli da picnic.

Opzioni della scheda: `flush`, `surface` (porfido, ghiaia o pietra), `band`, `trees` (road_row, center, none, edges), `tree_step`, `benches`, `tables`. Le piazze senza scheda restano terrazze con gli scalini. Gli alberi ora si piantano una volta sola per piazza, sul pezzo più grande, invece che su ogni pezzo lasciato dal taglio delle strade: così sparisce l'effetto "boschetto a griglia".

## Suoni

Tutti i suoni sono sintetizzati a codice all'avvio in circa 0,6 s (`scripts/sound_bank.gd`): rumore filtrato, onde e inviluppi, senza file audio esterni. Li gestisce `scripts/audio.gd`, con la telecamera come ascoltatore.

**Ambiente**
- **Fondi:** due tappeti in loop, vento tra le foglie e brusio del paese. Si mescolano secondo quanta parte di paese c'è attorno; in quota il vento si sente di più.
- **Uccelli:** 6 tipi di cinguettio che partono da punti tra gli alberi attorno a te. In campagna ogni 1-4 s, in centro ogni 5-12 s.
- **Campane:** dal campanile vero della chiesa, da 3 a 6 rintocchi ogni circa 2 minuti. Si sentono fino a 1,5 km.

**Motori**
- Le 8 auto in moto più vicine hanno ciascuna un motore 3D.
- Il tono sale con la velocità e "cambia marcia" ogni circa 12 m/s; per la tua auto sale anche con l'acceleratore.

**Effetti 3D**
- pugni (colpo sordo), pedoni investiti;
- urti tra auto: lamiera, plastiche e vetri, più forti e più gravi quanto più forte è la botta;
- esplosioni: boato con coda lunga;
- clacson delle auto del traffico bloccate da più di 1,5 s;
- passi del giocatore, diversi tra camminata e corsa.

I suoni 3D si attenuano con la distanza (attenuazione inversa): più sei vicino, più sono forti.

**Canali audio:** Ambiente, Effetti, Motori e **Radio**, quest'ultimo pronto e ancora vuoto per la radio in auto.

**Effetti collaterali utili:**
- le pattuglie scansano e frenano davanti agli ostacoli;
- il traffico accosta e rallenta quando arriva una pattuglia a sirene spiegate;
- qualsiasi auto in moto che tampona un'auto del traffico la rende fisica, invece di sbatterci contro come contro un muro.

## Autoradio

`scripts/radio.gd` riproduce i tuoi brani MP3, OGG o WAV quando sali in auto. Nel gioco non c'è musica inclusa.

**Dove mettere i brani**
- Nella cartella `radio/` del progetto; le istruzioni sono in `radio/LEGGIMI.txt`.
- Il gioco la cerca anche:
  - accanto all'eseguibile, per la versione esportata;
  - in `user://radio`;
  - nella cartella indicata dalla variabile d'ambiente `SAMBRO_RADIO`.
- Ogni sottocartella è una stazione con il nome della cartella. I file sciolti formano la stazione "Radio Sambro".
- Il titolo a schermo è il nome del file, per esempio "Artista - Titolo".
- La cartella `radio/` contiene un file `.gdignore`, così l'editor di Godot non importa i brani: vengono letti direttamente dal disco.

**Come funziona**
- **Diretta:** ogni stazione ha il suo orologio. Se cambi stazione e poi torni, il brano è andato avanti, come in una radio vera.
- **Ordine:** i brani sono mescolati in modo fisso per ogni stazione e si caricano solo quando la sintonizzi.
- **Comandi in auto:** Q o rotella giù per la stazione successiva, rotella su per la precedente. Dopo l'ultima c'è "Radio spenta".
- **A schermo:** nome della stazione e del brano in alto, poi la scritta sfuma.
- **Scendendo dall'auto:** la radio sfuma e si spegne.
- **Dentro l'auto:** ambiente ed effetti esterni arrivano attutiti da un filtro passa-basso.

Test: tre stazioni di prova con brani WAV, giro completo delle stazioni fino a "Radio spenta", spegnimento scendendo dall'auto e un vero MP3 letto correttamente.

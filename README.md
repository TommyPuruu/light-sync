# Light Sync

<p align="center">
  <img src="Docs/icon-default.png" width="180" alt="Icona di Light Sync, aspetto chiaro">
  <img src="Docs/icon-dark.png" width="180" alt="Icona di Light Sync, aspetto scuro">
</p>

<p align="center">
  <a href="https://github.com/TommyPuruu/light-sync/releases/latest/download/Light-Sync.dmg"><b>Scarica Light Sync per macOS (DMG)</b></a><br>
  macOS 13 o successivo · Apple Silicon
</p>

**Light Sync** porta i colori della musica nella stanza: prende il colore dominante della copertina che stai ascoltando su Spotify e lo manda alle tue lampadine TP-Link Tapo L530. Quando cambia il brano, cambia anche la luce. Vive nella barra dei menu, senza finestre né icona nel Dock.

Scritta in Swift 6 e SwiftUI, con un piccolo helper Python che comanda le lampadine direttamente sulla rete locale. Usa solo i simboli SF Symbols e, da macOS 26, i materiali Liquid Glass.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/home-dark.png">
    <img src="Docs/home-light.png" width="270" alt="Schermata principale: copertina, brano, colore della luce e luminosità">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/effects-dark.png">
    <img src="Docs/effects-light.png" width="270" alt="Effetti: fisso, respiro, ciclo e lampo al cambio brano">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/calibration-dark.png">
    <img src="Docs/calibration-light.png" width="270" alt="Calibrazione dei colori della lampadina">
  </picture>
</p>

## Cosa fa

- **Segue la musica.** Con l'app Spotify aperta sul Mac, la luce cambia appena cambia il brano, sia quando lo salti sia quando finisce.
- **Una o più lampadine.** Scegli quali seguono la musica e regola la luminosità massima.
- **Effetti.** Colore fisso, respiro o ciclo tra i colori della copertina, con un lampo facoltativo al cambio brano.
- **Transizioni morbide.** Decidi quanto dura il passaggio da un colore all'altro e quanto è graduale.
- **Calibrazione.** Correggi le tonalità che la lampadina rende male, con valori separati per la luminosità bassa.
- **Pausa.** Scegli cosa fa la luce quando la musica si ferma, per esempio spegnersi gradualmente.
- **Consumi ridotti.** Controlla Spotify solo quando serve e si ferma con la sincronizzazione spenta.

## Installazione

1. Apri il [DMG](https://github.com/TommyPuruu/light-sync/releases/latest/download/Light-Sync.dmg) e trascina Light Sync in Applicazioni. Tutte le versioni sono nelle [Release](https://github.com/TommyPuruu/light-sync/releases).
2. L'app non è autenticata da Apple: al primo avvio vai in **Impostazioni di Sistema → Privacy e sicurezza** e premi **Apri comunque**.
3. Segui la configurazione dal [punto 1](#1-creare-lapp-spotify): servono un Client ID Spotify e Python.

---

## Come funziona

> Il progetto, il bundle ID (`app.tapotune.TapoTune`), lo schema `tapotune://callback` e la cartella del venv si chiamano ancora TapoTune: così impostazioni, password nel Portachiavi e login Spotify restano validi dopo il cambio di nome.

```
App Spotify sul Mac ──(notifica istantanea al cambio brano)──┐
Spotify Web API ──(controllo di sicurezza / altri dispositivi)─┴► AppState ──► ColorExtractor (Swift, 64×64)
                                                                   │
                                                                   └──► TapoBridge ──(JSON su pipe)──► tapo_helper.py ──► python-kasa ──► L530
```

### Cambio brano immediato

Con l'app Spotify desktop aperta sul Mac, Light Sync non aspetta il polling. Spotify invia una notifica di sistema nell'istante in cui il brano cambia, sia quando lo salti sia quando finisce. La notifica contiene già l'ID del brano.

- **Copertina già pronta.** Appena parte un brano, Light Sync guarda il successivo nella coda e ne prepara in anticipo copertina e colori. Al cambio non serve alcuna richiesta di rete.
- **Altrimenti una sola richiesta veloce.** Se il brano non era in coda, la copertina arriva con una richiesta a `/v1/tracks`, oppure all'endpoint pubblico oEmbed di Spotify, che funziona anche senza login.
- **Il Web API resta come controllo di sicurezza.** Per qualche secondo dopo la notifica le sue risposte vengono ignorate, perché riportano ancora il brano precedente.
- **Altri dispositivi.** Se ascolti dal telefono o dal web player, vale il polling ogni 3 s, con un controllo in più esattamente alla fine del brano.

*Media player del Mac:* dal macOS 15.4 Apple non permette più alle app di terze parti di leggere "In riproduzione" (MediaRemote), quindi Light Sync usa la notifica dell'app Spotify, che è ugualmente istantanea.

| Modulo | File | Ruolo |
|---|---|---|
| SpotifyClient | `Sources/Spotify/` | OAuth PKCE, token nel Portachiavi, refresh automatico, `currently-playing` |
| ColorExtractor | `Sources/Color/ColorExtractor.swift` | colore dominante *vivace* (36 bucket di tonalità pesati per saturazione) |
| TapoBridge | `Sources/Tapo/` | gestisce il processo Python e il venv |
| AppState | `Sources/App/AppState.swift` | notifiche di Spotify desktop, coda pre-caricata, polling adattivo, regole pausa/stop |
| Helper | `Helper/tapo_helper.py` | sessione persistente con la lampadina, dissolvenza a tempo, raggruppa i comandi ravvicinati |

## Consumo energetico

- **Polling adattivo.** Ogni 3 s solo mentre la musica suona. In pausa o senza riproduzione passa a 10 s, poi a 30 s dopo 5 minuti. Rispetta `Retry-After` sui 429.
- **Timer con tolleranza.** macOS può accorpare i risvegli dell'app con quelli degli altri timer.
- **Nessun polling quando non serve.** Si ferma con la sincronizzazione spenta, con il Mac in stop e con la rete assente: un `NWPathMonitor` lo riattiva al ritorno della rete.
- **Aggiornamento immediato con l'app Spotify desktop.** Si usa la notifica di sistema di Spotify, senza nessun timer. Mentre arrivano le notifiche, il polling del Web API scende a una volta ogni 15 s.
- **Copertina scaricata una volta per brano.** Si usa la versione da 300 px, decodificata direttamente a 64 px con ImageIO. Il colore resta in cache per URL.
- **Helper Python solo con la sincronizzazione accesa.** A riposo dorme sulla stdin (0% CPU). Unisce i comandi ravvicinati e invia alla lampadina solo i colori cambiati.
- Misurato in Debug con la sincronizzazione spenta: 0,0% CPU e 16 MB di RAM.

## 1. Creare l'app Spotify

1. Vai su <https://developer.spotify.com/dashboard> e premi **Create app**.
2. Dai un nome e una descrizione qualsiasi.
3. In **Redirect URIs** inserisci esattamente `tapotune://callback` e premi **Add**.
4. In **Which API/SDKs are you planning to use?** seleziona **Web API**.
5. Salva, apri **Settings** e copia il **Client ID**. Il Client Secret non serve: l'app usa PKCE.
6. Le app in "Development mode" funzionano solo per gli account elencati in **User Management**. Il proprietario dell'app è già incluso.

## 2. Trovare l'IP della lampadina

- **App Tapo.** Apri la lampadina, poi ⚙︎ → **Informazioni dispositivo** → **Indirizzo IP**.
- **Da terminale**, una volta creato il venv (punto 3):
  ```bash
  ~/Library/Application\ Support/TapoTune/venv/bin/kasa discover
  ```
- **Dal router**, nella lista dei client DHCP. Conviene anche riservare un IP fisso alla lampadina, così non cambia.

## 3. Installare le dipendenze Python

La strada più semplice: in **⋯ → Account** premi **Installa** accanto a Python. L'app crea il venv in `~/Library/Application Support/TapoTune/venv`.

In alternativa, da terminale:

```bash
./Helper/setup_helper.sh
```

Lo script usa il Python più recente che trova: prima Homebrew 3.11–3.14, poi `/usr/bin/python3` (3.9). La versione di python-kasa dipende dal Python (vedi la sezione TPAP più sotto). L'unica dipendenza è `python-kasa`. Pillow non serve, perché il colore viene estratto in Swift.

### Test da riga di comando (colore fisso)

```bash
V=~/Library/Application\ Support/TapoTune/venv/bin/python
TAPO_USERNAME=tuamail@mail.com "$V" Helper/tapo_helper.py test --host 192.168.1.50 --hue 280 --sat 90 --bri 60
"$V" Helper/tapo_helper.py test --host 192.168.1.50 --white --bri 50   # bianco caldo
"$V" Helper/tapo_helper.py test --host 192.168.1.50 --off
```

La password viene chiesta senza mostrarla a schermo. In alternativa si può passare in `TAPO_PASSWORD`.

### Firmware con cifratura TPAP (L530E recenti)

I firmware Tapo più recenti usano un nuovo protocollo, **TPAP**, che nessuna release di python-kasa supporta ancora (ultima verifica: 0.12.0, ottobre 2026). Per questo `requirements.txt` sceglie la versione in base al Python:

- **Python 3.11+**: il codice della PR [python-kasa#1592](https://github.com/python-kasa/python-kasa/pull/1592), che aggiunge TPAP. È **sperimentale** (non ancora approvato dai manutentori) ed è fissato al commit `a1a6c38`, così un aggiornamento del branch non cambia nulla senza che tu lo sappia. Comunica solo con la lampadina, in rete locale.
- **Python 3.9**: python-kasa 0.7.7, che non supporta TPAP.

Quindi installa prima Python 3.11+ e poi crea il venv:

```bash
brew install python@3.13
./Helper/setup_helper.sh
```

Per capire se una lampadina usa TPAP:

```bash
~/Library/Application\ Support/TapoTune/venv/bin/kasa discover
```

Se la discovery ne riporta il campo `owner`, la lampadina va comandata con l'account Tapo a cui è associata. Con un altro account il popover mostra "La lampadina è associata a un altro account Tapo".

Se la lampadina risponde `STAT_ACCESS_ERROR … attempts left` anche con la password giusta, ogni tentativo fallito avvicina il blocco. Prima di riprovare:
1. Nell'app Tapo attiva **Me → Tapo Lab / Servizi di terzi → Compatibilità con terze parti**.
2. Stacca la corrente della lampadina per 10 s, così si risincronizza con l'account (serve anche dopo un cambio password).
3. Solo se non basta: rimuovila dall'app, fai il reset e aggiungila di nuovo.

La lampadina accetta solo l'account che la possiede. `Helper/check_owner.py` (da eseguire con il Python del venv) elenca le lampadine in rete e indica quali appartengono alla tua email; il confronto avviene in locale.

Quando TPAP arriverà in una release di python-kasa, sostituisci la riga della PR in `Helper/requirements.txt` con `python-kasa>=<quella versione>` e premi **Reinstalla Python**.

## 4. Compilare in Xcode

Il progetto è generato con [XcodeGen](https://github.com/yonaskolb/XcodeGen) a partire da `project.yml`.

```bash
xcodegen generate
open TapoTune.xcodeproj
```

In Xcode seleziona il tuo Team in *Signing & Capabilities* e premi **Run** (⌘R). L'app compare solo nella barra dei menu (`LSUIElement`).

Da riga di comando, con Xcode installato su un disco esterno:

```bash
DEVELOPER_DIR="/Volumes/NomeDisco/Xcode.app/Contents/Developer" \
  xcodebuild -project TapoTune.xcodeproj -scheme TapoTune -configuration Debug -derivedDataPath build build
```

Test dell'estrazione del colore su immagini qualsiasi:

```bash
"build/Build/Products/Debug/Light Sync.app/Contents/MacOS/Light Sync" --extract copertina1.jpg copertina2.png
```

### Anteprime della UI

Nelle build Debug, `"Light Sync" --snapshot <cartella>` salva un PNG di ogni pagina e prova i controlli con clic veri. Usa dati finti e impostazioni temporanee: non tocca le tue, né il Portachiavi.

### Prove della sessione Spotify

Nelle build Debug, `"Light Sync" --check-spotify` prova il rinnovo dell'accesso con un finto server: rete persa, richieste contemporanee, salvataggi falliti, sessione revocata. Non usa la rete né il Portachiavi. Nell'app, gli errori di rinnovo finiscono nel log di sistema (`subsystem: app.tapotune.TapoTune`), senza token.

### Icona dell'app

L'icona è un documento di Icon Composer, `Sources/AppIcon.icon`: una lampadina di vetro giallo davanti a un vinile di vetro iridescente, di cui rifrange i solchi. Stile Liquid Glass, con aspetto chiaro e scuro; le varianti trasparente e colorata le genera macOS. Xcode produce anche `AppIcon.icns` per macOS 13–15.

I livelli SVG (`bulb`, `base`, `label`, `grooves`, `disc`, `halo`, `backlight`) sono disegni originali: la licenza degli SF Symbols ne vieta l'uso nelle icone delle app. La rifrazione si regola con `refractivity` nei gruppi di lampadina, etichetta e disco. Per modificarla apri `Sources/AppIcon.icon` con Icon Composer (in `Xcode.app/Contents/Applications`). Per un'anteprima da Terminale:

```bash
"$DEVELOPER_DIR/../Applications/Icon Composer.app/Contents/Executables/ictool" Sources/AppIcon.icon --export-image --output-file icona-scura.png --platform macOS --rendition Dark --width 1024 --height 1024 --scale 1
```

## Uso

Il menu si apre dall'icona nella barra dei menu. Ogni pagina è alta quanto il suo contenuto e si torna indietro con la freccia o con Esc.

1. Apri **⋯ → Account → Spotify**, inserisci il Client ID e premi **Accedi a Spotify**: si apre il login nel browser.
2. In **⋯ → Account → Tapo** inserisci email e password, poi premi **Salva e connetti**. La password viene salvata nel Portachiavi.
3. In **⋯ → Lampadine** premi **Cerca** e aggiungi quelle che vuoi con ⊕, oppure **Aggiungi** e scrivi l'IP. Vedi la sezione qui sotto.
4. Il pulsante grande con la lampadina accende e spegne la sincronizzazione. La barra imposta la luminosità: il valore è lo stesso dell'app Tapo, quindi il 15% qui è il 15% lì.
5. In **⋯ → Generale** scegli cosa fanno le lampadine quando la musica si ferma: lasciano l'ultimo colore, passano a luce bianca calda oppure si spengono. Con la transizione morbida attiva, lo spegnimento scende gradualmente fino all'1% (almeno 1,5 s) e alla ripresa la luce risale dall'1%: niente stacchi di colpo.

Sotto il titolo c'è il colore attuale in **HEX**: un clic lo copia. Passandoci sopra il mouse compaiono **RGB** e i valori inviati alla lampadina (tonalità calibrata, saturazione, luminosità).

**Sfondo colorato.** Lo sfondo del menu riprende i colori della copertina, scuriti quanto basta perché il testo bianco resti leggibile. Da **⋯ → Generale → Sfondo colorato** puoi spegnerlo: il menu usa allora l'aspetto standard di macOS, chiaro o scuro.

Se qualcosa non va, nella schermata principale compare un avviso: un clic apre la pagina per risolvere. **⌘R** controlla subito Spotify e rimanda il colore alle lampadine.

## Più lampadine

- **Quante e quali.** Nella lista, un clic sull'icona di una lampadina la usa o la esclude subito, senza cancellarla.
- **Cerca in rete.** Elenca le lampadine Tapo della rete locale in circa 4 s, senza inviare credenziali. Per le L530 con firmware TPAP dice anche se sono del tuo account, confrontando in locale l'md5 dell'email con quello che la lampadina annuncia.
- **Account diversi.** Una lampadina registrata su un altro account Tapo (per esempio di un familiare) può avere la sua email e password: apri la lampadina e attiva **Altro account Tapo**. Quella password ha una voce separata nel Portachiavi.
- **Se non si connette.** Dopo il cambio di nome macOS considera Light Sync un'app nuova e chiede di nuovo il permesso **Rete locale**: finché non lo concedi la lampadina risulta "No route to host". Controlla in Impostazioni di Sistema → Privacy e sicurezza → Rete locale. Le lampadine che non rispondono vengono riprovate da sole ogni 30 s. I messaggi dell'helper (mai le password) sono in `~/Library/Logs/Light Sync/helper.log`.
- **Tutte insieme.** I comandi partono verso tutte le lampadine in parallelo, con le stesse transizioni ed effetti. Una lampadina spenta o irraggiungibile viene saltata per 30 s e poi riprovata, quindi non rallenta le altre. Se qualcuna non risponde, la schermata principale mostra "2/3 connesse"; la lista mostra lo stato di ognuna.
- **Colori diversi** (nella pagina Lampadine, con almeno due lampadine): ognuna prende un colore diverso della copertina. Con il **Ciclo colori** partono sfasate.

## Effetti (tutti disattivabili)

Effetti e lampo si aprono dalla bacchetta nella schermata principale, durata e morbidezza da **⋯ → Transizione**. La fascia colorata mostra i passaggi intermedi reali.

| Opzione | Cosa fa | Predefinito |
|---|---|---|
| Transizione morbida | passa da un colore all'altro con una curva morbida | attiva |
| Durata cambio colore | da 0,2 s (quasi istantaneo) a 5 s (lentissimo) | 1,0 s |
| Morbidezza | passaggi intermedi al secondo: Bassa 3, Media 5, Alta 8, Max 12. Se la lampadina risponde lenta, i passaggi in ritardo vengono saltati e la durata resta quella scelta | Media |
| Lampo al cambio brano | un breve lampo più luminoso quando cambia il brano | spento |
| Intensità lampo | dal 10% (appena più luminoso del colore) al 100% (piena luminosità) | 100% |
| Effetto **Respiro** | la luminosità sale e scende lentamente | — |
| Velocità respiro | durata di un respiro completo, da 3 s (veloce) a 30 s (lentissimo) | 12 s |
| Effetto **Ciclo colori copertina** | alterna fino a 3 colori della copertina | — |
| Velocità ciclo colori | per quanto resta acceso ogni colore, da 2 s a 60 s | 12 s |

Gli effetti girano nell'helper, vicino alla lampadina, quindi l'app sul Mac non si risveglia per animarli. In pausa, con "Lascia l'ultimo colore", l'effetto si ferma e resta il colore fisso. Per vedere un effetto da riga di comando aggiungi al test `--effect breathe` oppure `--effect cycle --seconds 30`. Puoi regolarlo con `--breathe-period 6`, `--cycle-hold 4` e `--flash-level 0.4`.

Le regolazioni compaiono sotto l'opzione a cui si riferiscono: l'intensità solo con il lampo attivo, la velocità solo per l'effetto scelto. Gli effetti che stanno girando ripartono subito con la nuova velocità.

## Calibrazione colori

I LED della L530 non seguono la ruota dei colori dello schermo: il rosso è più forte, quindi il viola tende al fucsia e l'arancione al giallo. Light Sync corregge la tonalità con 9 colori di riferimento e interpola tra l'uno e l'altro. I valori predefiniti spostano il viola (275°) a 258° e il magenta a 288°.

A luminosità molto bassa i LED sfasano in un altro modo: l'arancione diventa rosso intenso e il viola diventa blu. Per questo c'è una seconda serie di correzioni, misurata al 5%. Sotto il 25% Light Sync la miscela gradualmente con quella normale: al 15% pesano metà ciascuna, dal 25% in su vale solo quella normale.

Per regolarli: **⋯ → Calibrazione** (la sincronizzazione deve essere attiva). In alto scegli **Normale** oppure **Bassa ≤ 5%**: la lampadina mostra il colore a quella luminosità. Tocca un colore e la lampadina lo mostra subito. Sposta il cursore finché la luce somiglia al cerchio a schermo; le etichette indicano verso quale colore vicino si sposta la tonalità. **Ripristina** riporta i valori iniziali.

Con `"Light Sync" --extract copertina.jpg` vedi anche la tonalità che verrebbe inviata alla lampadina e la palette usata dal ciclo colori.

## Sicurezza

- Nel Portachiavi (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`) finiscono i token Spotify e la password Tapo. In UserDefaults restano solo Client ID, IP ed email.
- Le credenziali arrivano all'helper solo attraverso la pipe stdin. Non passano mai da argv né dall'ambiente, e non finiscono nei log. L'helper scrive la diagnostica solo su stderr, senza segreti.
- Il login usa `ASWebAuthenticationSession` con PKCE S256 e il parametro `state`, così nessun'altra app può intercettare il redirect `tapotune://`.

## Licenza

© 2026 TommyPuruu. Tutti i diritti riservati. Puoi scaricare e usare l'app gratuitamente e leggere il codice, ma non copiarlo, modificarlo, ridistribuirlo o venderlo senza permesso scritto. I componenti di terzi mantengono le loro licenze. Testo completo in [LICENSE](LICENSE).

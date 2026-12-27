<img src="docs/logo.png" width="128" alt="Pinselo-Logo">

# Pinselo

[English](README.md) · **Deutsch**

**Version 1.0.1** · [Download](https://github.com/pickluxx/pinselo/releases/latest) · [Problem melden](https://github.com/pickluxx/pinselo/issues)

![Porträt-Retusche in der geteilten Ansicht](docs/portrait-de.jpg)

Zwei Klicks, nichts von Hand: *Flecken entfernen*, dann *Porträt retuschieren*.

| Vorher | Nachher |
|---|---|
| ![Vorher](docs/face-1-before.jpg) | ![Nachher](docs/face-1-after.jpg) |
| ![Vorher](docs/face-2-before.jpg) | ![Nachher](docs/face-2-after.jpg) |
| ![Vorher](docs/face-3-before.jpg) | ![Nachher](docs/face-3-after.jpg) |

| Flecken automatisch entfernen | Dodge & Burn |
|---|---|
| ![Flecken automatisch entfernen](docs/remove-de.jpg) | ![Dodge & Burn](docs/dodge-burn-de.jpg) |

![Flecken erst markieren und vor dem Entfernen prüfen](docs/mark-de.jpg)

*Die Personen auf den Bildschirmfotos sind KI-generiert.*

Mac-App zum Entfernen von Objekten und zum Retuschieren von Haut. Alles rechnet auf dem eigenen
Mac, deine Bilder verlassen ihn nie. Die App ist in Swift geschrieben und nutzt nur Apple-Frameworks.
Einziger fremder Bestandteil ist das KI-Modell LaMa, es steckt fertig umgewandelt in der App.

## Installieren

Voraussetzung: Mac mit Apple Silicon, macOS 13 oder neuer.

1. `Pinselo-1.0.1.dmg` aus den [Releases](https://github.com/pickluxx/pinselo/releases) laden und öffnen.
2. **Pinselo** auf **Applications** (Programme) ziehen.

Beim ersten Start blockiert macOS die App, weil die App nicht bei Apple notarisiert ist.
Dann unter *Systemeinstellungen > Datenschutz & Sicherheit* auf *Dennoch öffnen* klicken.

Entfernen: App in den Papierkorb legen.

## Benutzen

1. Bild ins Fenster ziehen (alle Formate, die macOS lesen kann, auch viele Kamera-RAWs).
2. **Objekte entfernen:** Stelle übermalen, sie erscheint türkis mit weißem Rand, dann *Entfernen* klicken. Das ist auch der Weg für
   einzelne Hautflecken, Pickel und Muttermale.
3. **Haut & Porträt:** *Porträt retuschieren* oder *Retuschieren* klicken, danach folgen die Regler live. Gleicht Hautton und
   Rötungen aus und behält die Poren. Kräftige Flecken bleiben als Kontur stehen.
4. **Automatik** gibt es in beiden Werkzeugen:
   - *Flecken entfernen* findet Hautflecken, ohne Gesicht im Bild auch Staubpunkte.
     *Erst markieren* zeigt die Fundstellen zuerst: radieren, was bleiben soll (zum Beispiel
     Muttermale), dann *Entfernen*. Eine gemalte Maske begrenzt die Suche.
   - *Porträt retuschieren* erkennt Gesicht und Haut, schützt Augen, Brauen und Lippen und
     stellt die Regler ein. Sie lassen sich danach live nachstellen.
5. **Glanz reduzieren** dämpft helle, blasse Glanzstellen auf der Haut, die Poren bleiben.
6. **Korrekturpinsel:** Nach der Porträt-Retusche malen, um die Wirkung stellenweise zurückzunehmen oder wieder aufzutragen.
7. **Reparieren:** Über einen Fleck malen, beim Loslassen wird er ausgebessert.
8. **Dodge & Burn:** Stellen durch Übermalen aufhellen oder abdunkeln, die Wirkung ist sofort sichtbar. *Auftrag je Strich* dosiert
   den Pinsel, *Gesamtstärke* regelt alle Striche nachträglich, *Tonbereich* begrenzt auf Tiefen, Mitten oder Lichter.
   Automatisch: *Haut ausgleichen* mildert helle und dunkle Flecken, *Gesicht modellieren* betont Licht und Schatten. Beides legt eine
   Ebene an, die sich regeln und weiter bemalen lässt.
9. *Zurücksetzen* (Cmd + R) führt zum Originalbild zurück und stellt alle Regler auf Standard.
   *Rückgängig* holt alles wieder.
10. *Sichern unter …* als TIFF, PNG, JPEG oder HEIC.

| Eingabe | Wirkung |
|---|---|
| Cmd + `+`, Cmd + `-` | Vergrößern, verkleinern |
| Cmd + 0, Cmd + 1 | Einpassen, Originalgröße |
| B, E, J | Malen, Radieren, Reparieren |
| X | Malen und Radieren oder Aufhellen und Abdunkeln wechseln |
| O, Umschalt + Cmd + D | Dodge & Burn |
| Alt oder rechte Taste + Ziehen | Gegenteil des gewählten Pinsels |
| `,` und `.` | Pinsel kleiner, größer |
| Umschalt + `,` und Umschalt + `.` | Pinsel härter, weicher |
| Pinch, Cmd + Scrollen, Mausrad | Zoomen |
| Leertaste + Ziehen, Zwei-Finger-Scrollen | Verschieben |
| Y | Nachher, Geteilt, Vorher |
| Umschalt + Cmd + E, Umschalt + Cmd + H | Objekte entfernen, Haut & Porträt |
| Umschalt + Cmd + A | Automatik ausführen |
| Eingabetaste | Werkzeug ausführen |
| Cmd + D, Umschalt + Cmd + I | Maske leeren, umkehren |
| Cmd + Z, Umschalt + Cmd + Z | Rückgängig, wiederholen |
| Cmd + R | Zurücksetzen |
| Cmd + O, Cmd + S | Öffnen, sichern unter |
| Esc | Berechnung stoppen |

## Updates und Datenschutz

Die App nutzt das Internet nur für die Suche nach Updates. *Pinselo > Nach Updates suchen …* fragt bei GitHub die neueste
Versionsnummer ab und führt zum Download. Die tägliche Suche ist anfangs aus und lässt sich unter *Über Pinselo* einschalten.
Bilder oder Nutzungsdaten werden nicht übertragen. Wie bei jeder Webanfrage sieht GitHub die IP-Adresse.

## Sprache und Darstellung

Deutsch, Englisch, Französisch, Spanisch, Italienisch und Niederländisch. Die App folgt der
Systemsprache, umstellen geht über das Globus-Symbol oben rechts oder im App-Menü. Die Texte stehen in
`native/Sources/Strings.swift`. Meldungen des Photoshop-Plugins selbst sind nur auf Deutsch.

Hell und Dunkel richten sich nach dem System, ebenso *Bewegung reduzieren*, *Transparenz reduzieren*
und *Kontrast erhöhen*.

## Grenzen

- Bei vielen Punkten im Gesicht entfernt die Automatik rote Pickel und lässt braune Sommersprossen stehen. In
  überbelichteten Fotos kann sie beides nicht unterscheiden und lässt die meisten Punkte stehen.
- LaMa rechnet mit 768 × 768 Pixeln je Stelle samt Umgebung. Große Löcher in hochauflösenden
  Bildern werden weicher als ihre Umgebung.
- Die Hautretusche ist eine Frequenztrennung, kein generatives Gesichtsmodell.
- Die Automatik erkennt keine größeren störenden Objekte wie Personen oder Kabel. Diese von Hand
  übermalen. Flecken direkt an Augen, Brauen und Lippen lässt sie stehen.

- Die Porträt-Automatik ist an 14 echten Porträts mit verschiedenen Hauttönen, Bart, Brille und Licht geprüft.
- Beim Glätten können Sommersprossen schwächer werden. Weniger *Glättung* oder der Korrekturpinsel holt sie zurück.
- Ohne Gesicht im Bild kann die App hautfarbene Flächen wie Ziegelmauern für Haut halten.
- Originale behalten: Wer unter demselben Namen sichert, ersetzt die Datei.

## Photoshop-Plugin (experimentell)

Fügt **Filter > Pinselo > Pinselo...** hinzu und öffnet die App direkt aus
Photoshop, auch als Smartfilter. Das Plugin muss mit dem Adobe Photoshop C++ SDK gebaut werden
(Adobe-Login nötig), dazu braucht es `cmake`. Die App muss in *Programme* liegen.

```bash
./scripts/install_plugin.sh /pfad/zum/adobe_photoshop_sdk
```

Ziel ist `/Library/Application Support/Adobe/Plug-Ins/CC/`. Das Skript entfernt das Quarantäne-Attribut
und signiert ad hoc. Das Plugin ist bisher nur mit einem nachgebauten Photoshop-Host getestet.

| Problem | Lösung |
|---|---|
| Filter fehlt | Photoshop ganz beenden und neu starten. `Contents/Resources/PinseloPlugin.rsrc` muss vorhanden sein. |
| Filter ausgegraut | RGB mit 8 oder 16 Bit und eine Pixelebene oder ein Smartobjekt sind nötig. |
| App stürzt ab | `~/Library/Logs/PinseloPlugin.log` lesen |

## Selbst bauen

Dafür genügen die Xcode Command Line Tools:

```bash
./build_app.sh
```

```bash
./native/Tests/run.sh
```

`native/Sources` enthält die App, `native/Model` das Core-ML-Modell, `plugin` den Photoshop-Filter.
`scripts/run_plugin_tests.sh` prüft das Plugin ohne Photoshop.

Fremde Bestandteile: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

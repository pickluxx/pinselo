import Foundation

/// Sprache der App. Vorgabe ist die Systemsprache, umstellbar im Fenster und unter
/// Systemeinstellungen > Sprache & Region > Programme (beides nutzt denselben Eintrag "AppleLanguages").
final class Language: ObservableObject {
    static let shared = Language()
    static let all: [(code: String, name: String)] = [("de", "Deutsch"), ("en", "English"), ("fr", "Français"),
                                                      ("es", "Español"), ("it", "Italiano"), ("nl", "Nederlands")]
    @Published private(set) var index: Int
    @Published private(set) var chosen: String?     // nil = wie das System
    private static let key = "AppleLanguages"

    private init() {
        let own = Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0)?[Self.key] as? [String] }
        chosen = own?.first.flatMap { tag in Self.all.first { tag.hasPrefix($0.code) }?.code }
        index = Self.match(UserDefaults.standard.stringArray(forKey: Self.key) ?? Locale.preferredLanguages)
    }

    /// Erste unterstützte Sprache aus der Wunschliste, sonst Englisch.
    static func match(_ wanted: [String]) -> Int {
        for tag in wanted { if let i = all.firstIndex(where: { tag.lowercased().split(separator: "-").first.map(String.init) == $0.code }) { return i } }
        return 1
    }

    func choose(_ code: String?, store: Bool = true) {
        if store { if let code { UserDefaults.standard.set([code], forKey: Self.key) } else { UserDefaults.standard.removeObject(forKey: Self.key) } }
        chosen = code
        let system = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?[Self.key] as? [String]
        index = Self.match(code.map { [$0] } ?? system ?? Locale.preferredLanguages)
    }

    func percent(_ value: Double) -> String {
        "\(Int(value.rounded()))" + (["de", "fr", "es"].contains(Self.all[index].code) ? "\u{a0}%" : "%")
    }
}

/// Ein Text in allen Sprachen. Fehlt eine Übersetzung, baut die App nicht.
struct T {
    let texts: [String]
    init(_ de: String, _ en: String, _ fr: String, _ es: String, _ it: String, _ nl: String) { texts = [de, en, fr, es, it, nl] }
}
func L(_ t: T, _ args: CVarArg...) -> String {
    let text = t.texts[Language.shared.index]
    return args.isEmpty ? text : String(format: text, arguments: args)
}
/// Einzahl oder Mehrzahl, %d wird zur Anzahl.
func L(_ n: Int, _ one: T, _ many: T) -> String { L(n == 1 ? one : many, n) }

extension T {
    // Ansicht
    static let before = T("Vorher", "Before", "Avant", "Antes", "Prima", "Voor")
    static let after = T("Nachher", "After", "Après", "Después", "Dopo", "Na")
    static let split = T("Geteilt", "Split", "Partagé", "Dividido", "Diviso", "Gesplitst")
    static let view = T("Ansicht", "View", "Affichage", "Vista", "Vista", "Weergave")
    static let fit = T("Einpassen", "Fit", "Ajuster", "Ajustar", "Adatta", "Passend")
    static let actualSize = T("Originalgröße", "Actual Size", "Taille réelle", "Tamaño real", "Dimensioni reali", "Ware grootte")
    static let language = T("Sprache", "Language", "Langue", "Idioma", "Lingua", "Taal")
    static let likeSystem = T("Wie das System", "Same as System", "Comme le système", "Igual que el sistema", "Come il sistema", "Zoals het systeem")
    static let canvas = T("Bild mit Retusche-Maske", "Image with retouch mask", "Image avec masque de retouche", "Imagen con máscara de retoque", "Immagine con maschera di ritocco", "Afbeelding met retoucheermasker")

    // Start
    static let dropHere = T("Bild hierher ziehen", "Drop an Image Here", "Déposez une image ici", "Arrastra una imagen aquí", "Trascina qui un’immagine", "Sleep een afbeelding hierheen")
    static let offline = T("Alles bleibt auf deinem Mac.", "Everything stays on your Mac.", "Tout reste sur votre Mac.", "Todo se queda en tu Mac.", "Tutto rimane sul tuo Mac.", "Alles blijft op je Mac.")
    static let openImage = T("Bild öffnen …", "Open Image…", "Ouvrir une image…", "Abrir imagen…", "Apri immagine…", "Open afbeelding…")

    // Werkzeuge
    static let tool = T("Werkzeug", "Tool", "Outil", "Herramienta", "Strumento", "Gereedschap")
    static let removeTool = T("Objekte entfernen", "Remove Objects", "Effacer", "Eliminar objetos", "Rimuovi oggetti", "Verwijderen")
    static let skinShort = T("Porträt", "Portrait", "Portrait", "Retrato", "Ritratto", "Portret")
    static let lightTool = T("Dodge & Burn", "Dodge & Burn", "Dodge & Burn", "Dodge & Burn", "Dodge & Burn", "Dodge & Burn")
    static let evenSkin = T("Haut ausgleichen", "Even Out Skin", "Unifier la peau", "Igualar la piel", "Uniforma la pelle", "Huid egaliseren")
    static let sculpt = T("Gesicht modellieren", "Sculpt Face", "Sculpter le visage", "Modelar el rostro", "Modella il volto", "Gezicht modelleren")
    static let lightAutoHint = T("Ausgleichen mildert helle und dunkle Flecken. Modellieren betont Licht und Schatten. Danach mit der Gesamtstärke anpassen oder weitermalen.", "Even out softens light and dark patches. Sculpt emphasizes light and shadow. Then adjust the overall strength or keep painting.", "Unifier atténue les taches claires et sombres. Sculpter accentue ombres et lumières. Ajustez ensuite l’intensité ou continuez à peindre.", "Igualar suaviza manchas claras y oscuras. Modelar acentúa luces y sombras. Después ajusta la intensidad o sigue pintando.", "Uniforma attenua le macchie chiare e scure. Modella accentua luci e ombre. Poi regola l’intensità o continua a dipingere.", "Egaliseren verzacht lichte en donkere vlekken. Modelleren benadrukt licht en schaduw. Pas daarna de sterkte aan of schilder verder.")
    static let didEven = T("Haut ausgeglichen", "Skin evened out", "Peau unifiée", "Piel igualada", "Pelle uniformata", "Huid geëgaliseerd")
    static let didSculpt = T("Gesicht modelliert", "Face sculpted", "Visage sculpté", "Rostro modelado", "Volto modellato", "Gezicht gemodelleerd")
    static let lightNoFace = T("Haut bearbeitet, kein Gesicht erkannt", "Skin adjusted, no face detected", "Peau traitée, aucun visage détecté", "Piel ajustada, sin rostro detectado", "Pelle elaborata, nessun volto rilevato", "Huid bewerkt, geen gezicht herkend")
    static let dodge = T("Aufhellen", "Dodge", "Éclaircir", "Aclarar", "Schiarisci", "Lichter")
    static let burn = T("Abdunkeln", "Burn", "Assombrir", "Oscurecer", "Scurisci", "Donkerder")
    static let lightHint = T("Über das Bild malen, die Wirkung ist sofort sichtbar. Mehrere Striche verstärken sich. Alt wechselt.", "Paint on the image, the effect shows right away. Strokes build up. Option switches.", "Peignez sur l’image, l’effet est immédiat. Les traits se cumulent. Option alterne.", "Pinta sobre la imagen, el efecto es inmediato. Los trazos se suman. Opción alterna.", "Dipingi sull’immagine, l’effetto è immediato. I tratti si sommano. Opzione alterna.", "Schilder op de foto, het effect is direct zichtbaar. Streken stapelen. Option wisselt.")
    static let flow = T("Auftrag je Strich", "Flow per Stroke", "Dosage par trait", "Flujo por trazo", "Flusso per tratto", "Dekking per streek")
    static let strength = T("Gesamtstärke", "Overall Strength", "Intensité globale", "Intensidad total", "Intensità totale", "Totale sterkte")
    static let strengthHint = T("Regelt alle Striche dieser Ebene gemeinsam.", "Adjusts all strokes of this layer together.", "Règle tous les traits de ce calque ensemble.", "Ajusta todos los trazos de esta capa a la vez.", "Regola insieme tutti i tratti di questo livello.", "Regelt alle streken van deze laag samen.")
    static let tones = T("Tonbereich", "Tonal Range", "Gamme de tons", "Rango tonal", "Gamma tonale", "Toonbereik")
    static let shadows = T("Tiefen", "Shadows", "Tons foncés", "Sombras", "Ombre", "Schaduwen")
    static let midtones = T("Mitten", "Midtones", "Tons moyens", "Medios tonos", "Mezzitoni", "Middentonen")
    static let highlights = T("Lichter", "Highlights", "Tons clairs", "Luces", "Luci", "Hooglichten")
    static let allTones = T("Alle", "All", "Tous", "Todos", "Tutti", "Alle")
    static let tonesHint = T("Ein anderer Tonbereich beginnt eine neue Ebene, die alte bleibt erhalten.", "A different range starts a new layer, the old one stays.", "Une autre gamme commence un nouveau calque, l’ancien est conservé.", "Otro rango empieza una capa nueva, la anterior se conserva.", "Un’altra gamma inizia un nuovo livello, il precedente resta.", "Een ander bereik begint een nieuwe laag, de oude blijft.")
    static let dodgeOrBurn = T("Aufhellen und Abdunkeln wechseln", "Switch dodge and burn", "Éclaircir ou assombrir", "Aclarar u oscurecer", "Schiarisci o scurisci", "Lichter of donkerder")
    static let skinTool = T("Haut & Porträt", "Skin & Portrait", "Peau et portrait", "Piel y retrato", "Pelle e ritratto", "Huid en portret")
    static let automatic = T("Automatik", "Automatic", "Automatique", "Automático", "Automatico", "Automatisch")
    static let byHand = T("Von Hand", "By Hand", "À la main", "A mano", "A mano", "Handmatig")
    static let onlyHere = T("Nur bestimmte Stellen", "Specific Areas Only", "Zones précises seulement", "Solo ciertas zonas", "Solo alcune zone", "Alleen bepaalde plekken")
    static let look = T("Wirkung", "Effect", "Effet", "Efecto", "Effetto", "Effect")
    static let more = T("Feineinstellungen", "Fine-Tuning", "Réglages fins", "Ajustes finos", "Regolazioni fini", "Fijnafstelling")
    static let brushKind = T("Pinselart", "Brush Mode", "Mode du pinceau", "Modo del pincel", "Modalità pennello", "Penseelmodus")
    static let paint = T("Malen", "Paint", "Peindre", "Pintar", "Dipingi", "Schilderen")
    static let erase = T("Radieren", "Erase", "Gommer", "Borrar", "Cancella", "Gummen")
    static let size = T("Größe", "Size", "Taille", "Tamaño", "Dimensione", "Grootte")
    static let softness = T("Weichheit", "Softness", "Douceur", "Suavidad", "Morbidezza", "Zachtheid")
    static let clearMask = T("Maske leeren", "Clear Mask", "Vider le masque", "Vaciar máscara", "Svuota maschera", "Masker wissen")
    static let invert = T("Umkehren", "Invert", "Inverser", "Invertir", "Inverti", "Omkeren")
    static let autoSpots = T("Flecken entfernen", "Remove Blemishes", "Effacer les imperfections", "Eliminar manchas", "Rimuovi imperfezioni", "Vlekjes verwijderen")
    static let markSpots = T("Erst markieren", "Mark First", "Marquer d’abord", "Marcar primero", "Prima evidenzia", "Eerst markeren")
    static let sensitivity = T("Empfindlichkeit", "Sensitivity", "Sensibilité", "Sensibilidad", "Sensibilità", "Gevoeligheid")
    static let spotsHint = T("Findet Hautflecken. Ohne Gesicht im Bild auch Staubpunkte.", "Finds skin blemishes. Without a face in the image, dust spots too.", "Détecte les imperfections de la peau. Sans visage dans l’image, aussi les poussières.", "Detecta manchas en la piel. Sin una cara en la imagen, también motas de polvo.", "Trova le imperfezioni della pelle. Senza un volto nell’immagine, anche i granelli di polvere.", "Vindt huidvlekjes. Zonder gezicht in beeld ook stofjes.")
    static let spotsInMask = T("Sucht nur in der gemalten Maske.", "Searches only inside the painted mask.", "Cherche uniquement dans le masque peint.", "Busca solo dentro de la máscara pintada.", "Cerca solo nella maschera dipinta.", "Zoekt alleen binnen het geschilderde masker.")
    static let margin = T("Randzugabe", "Edge Margin", "Marge du bord", "Margen del borde", "Margine del bordo", "Randmarge")
    static let removeHint = T("Störende Stelle samt Schatten übermalen, dann entfernen.", "Paint over the object and its shadow, then remove it.", "Peignez l’objet et son ombre, puis effacez-les.", "Pinta sobre el objeto y su sombra y después elimínalo.", "Dipingi sull’oggetto e sulla sua ombra, poi rimuovilo.", "Schilder over het object en de schaduw en verwijder het dan.")
    static let remove = T("Entfernen", "Remove", "Effacer", "Eliminar", "Rimuovi", "Verwijderen")
    static let autoSkin = T("Porträt retuschieren", "Retouch Portrait", "Retoucher le portrait", "Retocar retrato", "Ritocca ritratto", "Portret retoucheren")
    static let skinHint = T("Erkennt Gesicht und Haut und schützt Augen, Brauen und Lippen.", "Detects face and skin and protects eyes, brows and lips.", "Détecte le visage et la peau, protège les yeux, les sourcils et les lèvres.", "Detecta el rostro y la piel y protege ojos, cejas y labios.", "Riconosce volto e pelle e protegge occhi, sopracciglia e labbra.", "Herkent gezicht en huid en beschermt ogen, wenkbrauwen en lippen.")
    static let opacity = T("Deckkraft", "Opacity", "Opacité", "Opacidad", "Opacità", "Dekking")
    static let smoothing = T("Glättung", "Smoothing", "Lissage", "Suavizado", "Levigatura", "Gladheid")
    static let texture = T("Hautstruktur", "Skin Texture", "Texture de peau", "Textura de la piel", "Grana della pelle", "Huidstructuur")
    static let radius = T("Radius", "Radius", "Rayon", "Radio", "Raggio", "Straal")
    static let skinOnly = T("Nur Hauttöne bearbeiten", "Affect Skin Tones Only", "Tons de peau uniquement", "Solo tonos de piel", "Solo tonalità della pelle", "Alleen huidtinten")
    static let skinAreaHint = T("Ohne Maske wirkt die Retusche auf das ganze Bild.", "Without a mask, the retouch affects the whole image.", "Sans masque, la retouche agit sur toute l’image.", "Sin máscara, el retoque afecta a toda la imagen.", "Senza maschera il ritocco agisce su tutta l’immagine.", "Zonder masker werkt de retouche op het hele beeld.")
    static let retouch = T("Retuschieren", "Retouch", "Retoucher", "Retocar", "Ritocca", "Retoucheren")

    static let shine = T("Glanz reduzieren", "Reduce Shine", "Réduire la brillance", "Reducir brillo", "Riduci lucidità", "Glans verminderen")
    static let heal = T("Reparieren", "Heal", "Réparer", "Reparar", "Ripara", "Herstellen")
    static let healHint = T("Über einen Fleck malen. Beim Loslassen wird er sofort ausgebessert.", "Paint over a spot. It is fixed as soon as you let go.", "Peignez sur un défaut. Il est corrigé dès que vous relâchez.", "Pinta sobre una mancha. Se corrige en cuanto sueltas.", "Dipingi su un difetto. Viene corretto appena rilasci.", "Schilder over een vlekje. Het wordt hersteld zodra je loslaat.")
    static let correction = T("Korrekturpinsel", "Correction Brush", "Pinceau de correction", "Pincel de corrección", "Pennello di correzione", "Correctiepenseel")
    static let takeAway = T("Zurücknehmen", "Reduce", "Atténuer", "Atenuar", "Attenua", "Afzwakken")
    static let addEffect = T("Auftragen", "Apply", "Appliquer", "Aplicar", "Applica", "Aanbrengen")
    static let correctionHint = T("Über die Retusche malen, um sie dort zurückzunehmen oder wieder aufzutragen. Alt wechselt.", "Paint over the retouch to reduce it or apply it again there. Option switches.", "Peignez sur la retouche pour l’atténuer ou l’appliquer à nouveau. Option alterne.", "Pinta sobre el retoque para atenuarlo o aplicarlo de nuevo. Opción alterna.", "Dipingi sul ritocco per attenuarlo o applicarlo di nuovo. Opzione alterna.", "Schilder over de retouche om die af te zwakken of opnieuw aan te brengen. Option wisselt.")
    static let newRetouch = T("Neue Retusche beginnen", "Start New Retouch", "Nouvelle retouche", "Nuevo retoque", "Nuovo ritocco", "Nieuwe retouche")

    // Leiste
    static let undo = T("Rückgängig", "Undo", "Annuler", "Deshacer", "Annulla", "Herstel")
    static let redo = T("Wiederholen", "Redo", "Rétablir", "Rehacer", "Ripristina", "Opnieuw")
    static let reset = T("Zurücksetzen", "Reset", "Réinitialiser", "Restablecer", "Reimposta", "Stel opnieuw in")
    static let resetHelp = T("Alle Änderungen verwerfen und zum Originalbild zurückkehren", "Discard all changes and return to the original image", "Abandonner toutes les modifications et revenir à l’image d’origine", "Descartar todos los cambios y volver a la imagen original", "Scarta tutte le modifiche e torna all’immagine originale", "Alle wijzigingen verwijderen en terug naar het origineel")
    static let didReset = T("Zurückgesetzt. „Rückgängig“ holt alles zurück.", "Reset. Undo brings everything back.", "Réinitialisé. « Annuler » rétablit tout.", "Restablecido. «Deshacer» lo recupera todo.", "Reimpostato. “Annulla” ripristina tutto.", "Teruggezet. ‘Herstel’ haalt alles terug.")
    static let stop = T("Stopp", "Stop", "Arrêter", "Detener", "Interrompi", "Stop")
    static let tips = T("Über eine Stelle malen, um sie zu markieren. Alt radiert, Leertaste verschiebt.", "Paint over an area to mark it. Option erases, Space pans.", "Peignez sur une zone pour la marquer. Option gomme, Espace déplace.", "Pinta sobre una zona para marcarla. Opción borra, Espacio desplaza.", "Dipingi su una zona per evidenziarla. Opzione cancella, Spazio sposta.", "Schilder over een plek om die te markeren. Option gumt, spatie verschuift.")
    static let areaMarked = T("Stelle markiert", "Area marked", "Zone marquée", "Zona marcada", "Zona evidenziata", "Plek gemarkeerd")
    static let step1 = T("%d Schritt", "%d step", "%d étape", "%d paso", "%d passaggio", "%d stap")
    static let stepN = T("%d Schritte", "%d steps", "%d étapes", "%d pasos", "%d passaggi", "%d stappen")
    static let cancel = T("Abbrechen", "Cancel", "Annuler", "Cancelar", "Annulla", "Annuleer")
    static let apply = T("Anwenden", "Apply", "Appliquer", "Aplicar", "Applica", "Pas toe")
    static let open = T("Öffnen …", "Open…", "Ouvrir…", "Abrir…", "Apri…", "Open…")
    static let saveAs = T("Sichern unter …", "Save As…", "Enregistrer…", "Guardar como…", "Salva col nome…", "Bewaar als…")

    // Laufende Arbeit und Ergebnisse
    static let loading = T("Bild wird geladen …", "Loading image…", "Chargement de l’image…", "Cargando imagen…", "Caricamento immagine…", "Afbeelding laden…")
    static let loadingRecipe = T("Gespeicherte Retusche wird geladen …", "Loading saved retouch…", "Chargement de la retouche…", "Cargando el retoque guardado…", "Caricamento del ritocco salvato…", "Bewaarde retouche laden…")
    static let retouching = T("Haut wird retuschiert …", "Retouching skin…", "Retouche de la peau…", "Retocando la piel…", "Ritocco della pelle…", "Huid retoucheren…")
    static let filling = T("KI füllt die Stelle auf …", "AI is filling the area…", "L’IA remplit la zone…", "La IA rellena la zona…", "L’IA riempie la zona…", "AI vult de plek op…")
    static let searching = T("Flecken werden gesucht …", "Finding blemishes…", "Recherche des imperfections…", "Buscando manchas…", "Ricerca imperfezioni…", "Vlekjes zoeken…")
    static let searchingAndRemoving = T("Flecken werden gesucht und entfernt …", "Finding and removing blemishes…", "Recherche et effacement…", "Buscando y eliminando manchas…", "Ricerca e rimozione…", "Vlekjes zoeken en verwijderen…")
    static let detecting = T("Gesicht und Haut werden erkannt …", "Detecting face and skin…", "Détection du visage et de la peau…", "Detectando rostro y piel…", "Rilevamento di volto e pelle…", "Gezicht en huid herkennen…")
    static let handingOver = T("Ergebnis wird an Photoshop übergeben …", "Sending result to Photoshop…", "Envoi à Photoshop…", "Enviando a Photoshop…", "Invio a Photoshop…", "Naar Photoshop sturen…")
    static let saving = T("Bild wird gesichert …", "Saving image…", "Enregistrement…", "Guardando imagen…", "Salvataggio…", "Afbeelding bewaren…")
    static let saved = T("Gesichert", "Saved", "Enregistré", "Guardado", "Salvato", "Bewaard")
    static let marked1 = T("%d Fleck markiert. Prüfen, dann „Entfernen“.", "%d blemish marked. Check, then Remove.", "%d imperfection marquée. Vérifiez, puis « Effacer ».", "%d mancha marcada. Revisa y pulsa «Eliminar».", "%d imperfezione evidenziata. Controlla, poi “Rimuovi”.", "%d vlekje gemarkeerd. Controleer en kies ‘Verwijderen’.")
    static let markedN = T("%d Flecken markiert. Radieren, was bleiben soll.", "%d blemishes marked. Erase what should stay.", "%d imperfections marquées. Gommez celles à garder.", "%d manchas marcadas. Borra las que deban quedarse.", "%d imperfezioni evidenziate. Cancella quelle da tenere.", "%d vlekjes gemarkeerd. Gum weg wat moet blijven.")
    static let removed1 = T("%d Fleck entfernt", "%d blemish removed", "%d imperfection effacée", "%d mancha eliminada", "%d imperfezione rimossa", "%d vlekje verwijderd")
    static let removedN = T("%d Flecken entfernt", "%d blemishes removed", "%d imperfections effacées", "%d manchas eliminadas", "%d imperfezioni rimosse", "%d vlekjes verwijderd")
    static let noSpots = T("Keine Flecken gefunden. Empfindlichkeit erhöhen?", "No blemishes found. Raise the sensitivity?", "Aucune imperfection. Augmenter la sensibilité ?", "No hay manchas. ¿Aumentar la sensibilidad?", "Nessuna imperfezione. Aumentare la sensibilità?", "Geen vlekjes gevonden. Gevoeligheid verhogen?")
    static let noSkin = T("Keine Haut erkannt", "No skin detected", "Aucune peau détectée", "No se ha detectado piel", "Nessuna pelle rilevata", "Geen huid herkend")
    static let noFace = T("Haut retuschiert, kein Gesicht erkannt", "Skin retouched, no face detected", "Peau retouchée, aucun visage détecté", "Piel retocada, sin rostro detectado", "Pelle ritoccata, nessun volto rilevato", "Huid geretoucheerd, geen gezicht herkend")
    static let face1 = T("%d Gesicht retuschiert", "%d face retouched", "%d visage retouché", "%d rostro retocado", "%d volto ritoccato", "%d gezicht geretoucheerd")
    static let faceN = T("%d Gesichter retuschiert", "%d faces retouched", "%d visages retouchés", "%d rostros retocados", "%d volti ritoccati", "%d gezichten geretoucheerd")

    // Dialoge
    static let failed = T("Das hat nicht geklappt", "That Didn’t Work", "L’opération a échoué", "No ha funcionado", "Operazione non riuscita", "Dat is niet gelukt")
    static let discardTitle = T("Änderungen verwerfen?", "Discard Changes?", "Abandonner les modifications ?", "¿Descartar los cambios?", "Scartare le modifiche?", "Wijzigingen verwijderen?")
    static let discardText = T("Das retuschierte Bild ist noch nicht gesichert.", "The retouched image has not been saved yet.", "L’image retouchée n’est pas encore enregistrée.", "La imagen retocada aún no se ha guardado.", "L’immagine ritoccata non è ancora stata salvata.", "De geretoucheerde afbeelding is nog niet bewaard.")
    static let discardPhotoshop = T("Das Bild in Photoshop bleibt unverändert.", "The image in Photoshop stays unchanged.", "L’image dans Photoshop reste inchangée.", "La imagen en Photoshop no cambia.", "L’immagine in Photoshop resta invariata.", "De afbeelding in Photoshop blijft ongewijzigd.")
    static let keepEditing = T("Weiter bearbeiten", "Keep Editing", "Continuer", "Seguir editando", "Continua a modificare", "Blijf bewerken")
    static let discard = T("Verwerfen", "Discard", "Abandonner", "Descartar", "Scarta", "Verwijder")
    static let lossless = T("%@, verlustfrei", "%@, lossless", "%@, sans perte", "%@, sin pérdida", "%@, senza perdita", "%@, verliesvrij")
    static let format = T("Format:", "Format:", "Format :", "Formato:", "Formato:", "Formaat:")
    static let suffix = T("retuschiert", "retouched", "retouche", "retocada", "ritoccata", "geretoucheerd")

    // Menü
    static let about = T("Über Pinselo", "About Pinselo", "À propos de Pinselo", "Acerca de Pinselo", "Informazioni su Pinselo", "Over Pinselo")
    static let hide = T("Pinselo ausblenden", "Hide Pinselo", "Masquer Pinselo", "Ocultar Pinselo", "Nascondi Pinselo", "Verberg Pinselo")
    static let quit = T("Pinselo beenden", "Quit Pinselo", "Quitter Pinselo", "Salir de Pinselo", "Esci da Pinselo", "Stop Pinselo")
    static let file = T("Ablage", "File", "Fichier", "Archivo", "File", "Archief")
    static let edit = T("Bearbeiten", "Edit", "Édition", "Edición", "Modifica", "Wijzig")
    static let viewMenu = T("Darstellung", "View", "Présentation", "Visualización", "Vista", "Weergave")
    static let close = T("Schließen", "Close", "Fermer", "Cerrar", "Chiudi", "Sluit")

    static let toolMenu = T("Werkzeug", "Tools", "Outils", "Herramientas", "Strumenti", "Gereedschap")
    static let help = T("Hilfe", "Help", "Aide", "Ayuda", "Aiuto", "Help")
    static let zoomIn = T("Vergrößern", "Zoom In", "Agrandir", "Ampliar", "Ingrandisci", "Zoom in")
    static let zoomOut = T("Verkleinern", "Zoom Out", "Réduire", "Reducir", "Riduci", "Zoom uit")
    static let runAutomatic = T("Automatik ausführen", "Run Automatic", "Lancer l’automatique", "Ejecutar automático", "Esegui automatico", "Automatisch uitvoeren")
    static let runTool = T("Werkzeug ausführen", "Run Tool", "Lancer l’outil", "Ejecutar herramienta", "Esegui strumento", "Gereedschap uitvoeren")
    static let shortcuts = T("Tastaturkurzbefehle", "Keyboard Shortcuts", "Raccourcis clavier", "Atajos de teclado", "Abbreviazioni da tastiera", "Toetscombinaties")
    static let brush = T("Pinsel", "Brush", "Pinceau", "Pincel", "Pennello", "Penseel")
    static let brushSize = T("Kleiner, größer", "Smaller, larger", "Plus petit, plus grand", "Más pequeño, más grande", "Più piccolo, più grande", "Kleiner, groter")
    static let brushSoft = T("Härter, weicher", "Harder, softer", "Plus dur, plus doux", "Más duro, más suave", "Più duro, più morbido", "Harder, zachter")
    static let toggleErase = T("Malen und Radieren wechseln", "Switch paint and erase", "Peindre ou gommer", "Pintar o borrar", "Dipingi o cancella", "Schilderen of gummen")
    static let cycleView = T("Nachher, Geteilt, Vorher", "After, split, before", "Après, partagé, avant", "Después, dividido, antes", "Dopo, diviso, prima", "Na, gesplitst, voor")
    static let spaceKey = T("Leertaste", "Space", "Espace", "Espacio", "Spazio", "Spatie")
    static let dragToMove = T("Halten und ziehen: verschieben", "Hold and drag: pan", "Maintenir et glisser : déplacer", "Mantener y arrastrar: desplazar", "Tieni e trascina: sposta", "Ingedrukt slepen: verschuiven")
    static let stopWork = T("Berechnung stoppen", "Stop processing", "Arrêter le calcul", "Detener el cálculo", "Interrompi il calcolo", "Berekening stoppen")

    // Info und Updates
    static let versionNumber = T("Version %@", "Version %@", "Version %@", "Versión %@", "Versione %@", "Versie %@")
    static let aboutText = T("Objekte entfernen und Haut retuschieren. Deine Bilder bleiben auf deinem Mac.", "Remove objects and retouch skin. Your images stay on your Mac.", "Supprimer des objets et retoucher la peau. Vos images restent sur votre Mac.", "Elimina objetos y retoca la piel. Tus imágenes se quedan en tu Mac.", "Rimuovi oggetti e ritocca la pelle. Le tue immagini restano sul tuo Mac.", "Verwijder objecten en retoucheer huid. Je beelden blijven op je Mac.")
    static let onGitHub = T("Pinselo auf GitHub", "Pinselo on GitHub", "Pinselo sur GitHub", "Pinselo en GitHub", "Pinselo su GitHub", "Pinselo op GitHub")
    static let releaseNotes = T("Neuerungen", "Release Notes", "Nouveautés", "Novedades", "Novità", "Nieuw")
    static let reportIssue = T("Problem melden", "Report a Problem", "Signaler un problème", "Informar de un problema", "Segnala un problema", "Probleem melden")
    static let checkUpdates = T("Nach Updates suchen", "Check for Updates", "Rechercher des mises à jour", "Buscar actualizaciones", "Cerca aggiornamenti", "Zoek naar updates")
    static let updatesChecking = T("Suche nach Updates …", "Checking for updates…", "Recherche en cours…", "Buscando…", "Ricerca in corso…", "Zoeken naar updates…")
    static let updatesCurrent = T("Pinselo ist auf dem neuesten Stand.", "Pinselo is up to date.", "Pinselo est à jour.", "Pinselo está actualizado.", "Pinselo è aggiornato.", "Pinselo is bijgewerkt.")
    static let updatesAvailable = T("Version %@ ist verfügbar.", "Version %@ is available.", "La version %@ est disponible.", "La versión %@ está disponible.", "È disponibile la versione %@.", "Versie %@ is beschikbaar.")
    static let updatesDownload = T("Zum Download", "Go to Download", "Télécharger", "Ir a la descarga", "Vai al download", "Naar download")
    static let updatesFailed = T("GitHub ist nicht erreichbar.", "GitHub can’t be reached.", "GitHub est injoignable.", "No se puede acceder a GitHub.", "GitHub non è raggiungibile.", "GitHub is niet bereikbaar.")
    static let updatesRetry = T("Erneut versuchen", "Try Again", "Réessayer", "Reintentar", "Riprova", "Opnieuw")
    static let updatesAutomatic = T("Täglich automatisch nach Updates suchen", "Check for updates daily", "Rechercher chaque jour des mises à jour", "Buscar actualizaciones a diario", "Cerca aggiornamenti ogni giorno", "Dagelijks naar updates zoeken")
    static let updatesPrivacy = T("Nur diese Suche nutzt das Internet. Sie fragt bei GitHub die neueste Versionsnummer ab und überträgt keine Bilder.", "Only this check uses the internet. It asks GitHub for the latest version number and sends no images.", "Seule cette recherche utilise Internet. Elle demande à GitHub le dernier numéro de version et n’envoie aucune image.", "Solo esta búsqueda usa Internet. Consulta en GitHub el último número de versión y no envía imágenes.", "Solo questa ricerca usa Internet. Chiede a GitHub l’ultimo numero di versione e non invia immagini.", "Alleen deze controle gebruikt internet. Ze vraagt GitHub om het nieuwste versienummer en verstuurt geen beelden.")
    static let madeWith = T("Mit dem KI-Modell LaMa.", "Uses the LaMa AI model.", "Utilise le modèle d’IA LaMa.", "Usa el modelo de IA LaMa.", "Usa il modello di IA LaMa.", "Gebruikt het AI-model LaMa.")
    static let licenses = T("Lizenzen", "Licenses", "Licences", "Licencias", "Licenze", "Licenties")

    // Fehler
    static let noModel = T("Das KI-Modell fehlt in der App. Bitte die App neu installieren.", "The AI model is missing from the app. Please reinstall the app.", "Le modèle d’IA est absent de l’app. Veuillez réinstaller l’app.", "Falta el modelo de IA en la app. Vuelve a instalar la app.", "Nell’app manca il modello di IA. Reinstalla l’app.", "Het AI-model ontbreekt in de app. Installeer de app opnieuw.")
    static let badModel = T("Das KI-Modell liefert kein gültiges Ergebnis.", "The AI model returned no valid result.", "Le modèle d’IA n’a pas fourni de résultat valide.", "El modelo de IA no ha dado un resultado válido.", "Il modello di IA non ha fornito un risultato valido.", "Het AI-model gaf geen geldig resultaat.")
    static let maskCoversAll = T("Die Maske bedeckt das ganze Bild. Es fehlt Umgebung zum Auffüllen.", "The mask covers the whole image. There is nothing left to fill from.", "Le masque couvre toute l’image. Il ne reste rien pour remplir la zone.", "La máscara cubre toda la imagen. No queda entorno para rellenar.", "La maschera copre tutta l’immagine. Non resta nulla con cui riempire.", "Het masker bedekt het hele beeld. Er is geen omgeving om mee op te vullen.")
    static let otherVersion = T("Die gespeicherte Retusche stammt aus einer anderen Version.", "The saved retouch comes from a different version.", "La retouche enregistrée provient d’une autre version.", "El retoque guardado es de otra versión.", "Il ritocco salvato proviene da un’altra versione.", "De bewaarde retouche komt uit een andere versie.")
    static let badRecipe = T("Die gespeicherte Retusche ist beschädigt.", "The saved retouch is damaged.", "La retouche enregistrée est endommagée.", "El retoque guardado está dañado.", "Il ritocco salvato è danneggiato.", "De bewaarde retouche is beschadigd.")
    static let unreadable = T("Das Bild „%@“ kann nicht gelesen werden.", "The image “%@” can’t be read.", "L’image « %@ » ne peut pas être lue.", "No se puede leer la imagen «%@».", "Impossibile leggere l’immagine “%@”.", "De afbeelding ‘%@’ kan niet worden gelezen.")
    static let noMemory = T("Für dieses Bild reicht der Arbeitsspeicher nicht aus.", "There isn’t enough memory for this image.", "Mémoire insuffisante pour cette image.", "No hay memoria suficiente para esta imagen.", "Memoria insufficiente per questa immagine.", "Er is niet genoeg geheugen voor deze afbeelding.")
    static let mismatch = T("%@ passt nicht zum Bild.", "%@ doesn’t match the image.", "%@ ne correspond pas à l’image.", "%@ no corresponde a la imagen.", "%@ non corrisponde all’immagine.", "%@ past niet bij de afbeelding.")
    static let cannotCreate = T("Die Datei kann nicht angelegt werden: %@", "The file can’t be created: %@", "Impossible de créer le fichier : %@", "No se puede crear el archivo: %@", "Impossibile creare il file: %@", "Het bestand kan niet worden aangemaakt: %@")
    static let cannotSave = T("Die Datei konnte nicht gesichert werden.", "The file couldn’t be saved.", "Le fichier n’a pas pu être enregistré.", "No se ha podido guardar el archivo.", "Impossibile salvare il file.", "Het bestand kon niet worden bewaard.")
}

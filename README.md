# MouseCraft

App macOS de barre des menus qui améliore les souris classiques. Elle est écrite en Swift.

## Fonctions

**Défilement**
- Sens de la molette **réglable séparément** pour la souris (vertical et horizontal) et pour le trackpad ou la Magic Mouse, sans dépendre du réglage « Défilement naturel » de macOS
- Défilement fluide animé, avec vitesse, douceur et accélération réglables
- Touches + molette : ⇧ pour défiler horizontalement, ⌥ pour un défilement précis, ⌘ pour zoomer (⌘+ / ⌘−, fonctionne aussi en AZERTY)
- Défilement fluide désactivable app par app

**Boutons** (milieu, 4, 5 et tout bouton supplémentaire détecté)
- Actions au clic, au double-clic et au maintien
- Maintenir et glisser, au choix :
  - gestes **fluides**, comme avec trois doigts sur le trackpad :
    - ← → passage d'un Espace ou d'une app plein écran à l'autre, l'écran suivant la souris
    - ↑ Mission Control
    - ↓ fenêtres de l'app

    Le sens et la vitesse sont réglables.
  - ou défilement en glissant : on « attrape » la page
- Actions possibles : page précédente/suivante, Mission Control, App Exposé, afficher le bureau, Launchpad/Apps, Espaces, Look Up, Spotlight, zoom intelligent, clic du milieu, ⌘-clic, lecture/pause, piste suivante/précédente, volume, raccourci clavier personnalisé, ouvrir une app
- Le dernier bouton pressé s'affiche dans les réglages, pour identifier facilement les boutons de la souris

**Divers**
- Liste d'apps où MouseCraft s'efface complètement (jeux, logiciels 3D…)
- Détection des autres utilitaires qui interceptent la souris : MouseCraft prévient en cas de conflit
- Lancement à l'ouverture de session
- Réglages enregistrés en JSON lisible : `~/Library/Application Support/MouseCraft/config.json`

## Installation

**Le plus simple :** téléchargez `MouseCraft-x.y.z.dmg` dans l'onglet **Releases** du dépôt. Les étapes du premier lancement sont dans les notes de la release.

**Depuis le code source :**

```bash
./build.sh --install
```

Cette commande lance les tests, compile, signe et copie l'app dans `/Applications`, puis l'ouvre. `./build.sh` sans option construit seulement `build/MouseCraft.app`.

Au premier lancement :
1. Désactivez tout autre utilitaire de souris : deux apps qui modifient la souris en même temps se contredisent.
2. Autorisez MouseCraft dans **Réglages Système › Confidentialité et sécurité › Accessibilité**. L'app démarre toute seule dès que l'autorisation est donnée.

`build.sh` signe avec un certificat « Apple Development » valide s'il en trouve un. Les certificats révoqués sont détectés et écartés. Avec une signature stable, l'autorisation Accessibilité reste valide d'une compilation à l'autre.

**Publier une nouvelle version :** augmentez `CFBundleShortVersionString` dans `Support/Info.plist`, puis lancez :

```bash
./release.sh --publish
```

Le script crée un DMG universel (Apple Silicon et Intel), signé ad hoc, et la release GitHub correspondante.

## Techniques utilisées

| Fonction | Technique |
|---|---|
| Interception de la souris | `CGEventTap` au niveau HID, sur un thread dédié. Souris et trackpad sont distingués grâce à `kCGScrollWheelEventIsContinuous` et aux phases de défilement |
| Défilement fluide | Événements en pixels envoyés à 120 Hz, avec une décroissance exponentielle et un report des sous-pixels |
| Mission Control, Espaces, Bureau… | Fonctions privées `CGS*SymbolicHotKey*`. Le raccourci système est lié temporairement à un code touche hors clavier (400 + id), déclenché, puis restauré |
| Page précédente / suivante | Faux geste « navigation swipe » (champs CGEvent 55/110/115/132) |
| Glissement fluide (Espaces, Mission Control) | Faux geste « dock swipe ». Sur macOS 27, un vrai `IOHIDEvent` est attaché au CGEvent (CGEvent+0x18 → +0xD0). Un auto-test est disponible : `MouseCraft --test-swipe left\|right\|up\|down <fichier>` |
| Zoom ⌘+molette | Recherche de la touche qui produit « = » ou « - » dans la disposition de clavier active (`UCKeyTranslate`) |
| Détection de conflits | `CGGetEventTapList` : liste les autres apps qui ont un event tap actif sur la molette ou les boutons |

## Architecture

```
Sources/MouseCraftCore/            logique pure, testée (swift test)
  Config.swift                     modèle des réglages, JSON tolérant, migrations
  ScrollMath.swift                 scroll fluide, accélération, suivi des gestes
  ButtonGestureRecognizer.swift    clic / double-clic / maintien / glissé
Sources/MouseCraft/                app
  InputEngine.swift                event tap sur un thread dédié
  DockSwipe.swift                  gestes fluides (Espaces, Mission Control)
  SystemActions.swift              actions système (hotkeys, gestes, touches média)
  KeyboardLayout.swift             correspondance caractères ↔ touches (AZERTY…)
  SettingsView.swift               interface SwiftUI
  AppDelegate.swift                barre des menus, autorisation, fenêtre
Tests/MouseCraftCoreTests/         tests unitaires
```

## Limites connues

- Le sens du glissement entre Espaces a été mesuré sur macOS 27.2 avec le défilement naturel désactivé. Si macOS l'inverse dans une autre configuration, il suffit d'utiliser le réglage « Sens ».
- « Launchpad / Apps » utilise le raccourci système 160, dont l'effet n'a pas été vérifié sur macOS 27.
- Les exclusions par app portent sur l'app au premier plan, pas sur celle sous le curseur.
- Non implémenté pour l'instant : vitesse et accélération du pointeur, réglages complets par app.

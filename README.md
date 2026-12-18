# Vivid

Petite app de barre des menus macOS qui rend les couleurs de l'écran plus vives, en augmentant la saturation.

Au démarrage d'un Mac chiffré avec FileVault, l'écran de connexion n'applique pas de gestion des couleurs. Les couleurs partent « brutes » vers la dalle P3 et paraissent plus saturées qu'une fois la session ouverte. Vivid permet de retrouver ce rendu dans macOS.

## Fonctionnalités

- Icône en forme de goutte dans la barre des menus
- Réglages séparés pour chaque écran connecté, retenus d'une fois sur l'autre même après débranchement :
  - activation ou non sur cet écran ;
  - curseur de saturation de 100 % à 180 % ;
  - préréglages : Normal (100 %), Léger (115 %), Vif (135 %), Très vif (150 %).
- Interrupteur général « Couleurs vives » pour tout couper d'un clic
- Option « Ouvrir à la connexion »
- Rétablissement de l'effet après la veille ou un branchement d'écran
- Réglages conservés entre deux lancements

## Installation

Il faut les outils en ligne de commande Xcode (`xcode-select --install`).

```bash
git clone git@github.com:OkilSaber/vivid.git
```

```bash
cd vivid && ./build.sh
```

```bash
cp -R build/Vivid.app /Applications/ && open /Applications/Vivid.app
```

Pour que Vivid se lance au démarrage, choisis « Ouvrir à la connexion » dans son menu.

## Fonctionnement

Vivid pose sur chaque écran une fenêtre transparente qui laisse passer les clics. Cette fenêtre contient un `CABackdropLayer` auquel est appliqué un `CAFilter` de type `colorMatrix`. La matrice de saturation utilise les poids de luminance Rec.709. Le WindowServer applique ce filtre à tout ce qui se trouve sous la fenêtre.

La fenêtre est placée juste sous le niveau des menus déroulants. Elle couvre donc les apps, le Dock et la barre des menus, mais pas les menus ouverts.

Elle est aussi rangée dans un bureau (space) privé, créé avec les API SkyLight (`SLSSpaceCreate`, `SLSSpaceSetAbsoluteLevel`, `SLSAddWindowsToSpaces`). Ce bureau reste au-dessus des autres, et Mission Control comme les changements de bureau ne l'animent pas. Sans ça, l'effet clignote pendant les transitions.

## Limites

- Vivid repose sur des API privées de Core Animation (`CABackdropLayer`, `CAFilter`) et de SkyLight. Une mise à jour de macOS peut casser l'app.
- Les menus déroulants ne sont pas saturés.
- Les captures d'écran ne montrent pas l'effet. Pendant que l'outil de capture de macOS est ouvert (⇧⌘3, ⇧⌘4, ⇧⌘5), Vivid retire son filtre : sans ça, la capture d'une fenêtre (⇧⌘4 puis Espace) sélectionnerait le filtre et échouerait.
- L'app est signée ad hoc (signature locale) et n'est pas notarisée. Elle est faite pour être compilée sur ta propre machine.

## Désinstallation

Quitte Vivid depuis son menu, puis :

```bash
rm -rf /Applications/Vivid.app && defaults delete local.vivid.menubar
```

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
- Mises à jour automatiques depuis les releases GitHub (désactivables)
- Rétablissement de l'effet après la veille ou un branchement d'écran
- Réglages conservés entre deux lancements

## Installation

### Depuis une release

1. Télécharge `Vivid.zip` depuis la [dernière release](https://github.com/OkilSaber/vivid/releases/latest).
2. Décompresse-le et glisse `Vivid.app` dans Applications.
3. L'app n'est pas notarisée par Apple : au premier lancement, fais clic droit › Ouvrir, ou lance :

```bash
xattr -dr com.apple.quarantine /Applications/Vivid.app && open /Applications/Vivid.app
```

### Depuis les sources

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

## Mises à jour

Au lancement, puis toutes les 6 heures, Vivid interroge l'API GitHub pour connaître la dernière release de ce dépôt. C'est sa seule connexion réseau, et elle n'envoie aucune donnée personnelle.

Si la release est plus récente que la version installée, Vivid télécharge son `Vivid.zip`, vérifie l'app qu'il contient (identifiant, numéro de version, signature), remplace l'app actuelle et se relance. Dans le menu, la case « Installer automatiquement » permet de choisir d'installer soi-même, avec le bouton « Installer ».

### Publier une version

1. Change le numéro dans `VERSION`, puis lance `./build.sh`.
2. Publie une release dont le tag est `v` suivi de ce numéro (par exemple `v1.1.0`), avec `build/Vivid.zip` en pièce jointe :

```bash
gh release create v$(cat VERSION) build/Vivid.zip --title "Vivid $(cat VERSION)" --notes "…"
```

## Fonctionnement

Vivid pose sur chaque écran une fenêtre transparente qui laisse passer les clics. Cette fenêtre contient un `CABackdropLayer` auquel est appliqué un `CAFilter` de type `colorMatrix`. La matrice de saturation utilise les poids de luminance Rec.709. Le WindowServer applique ce filtre à tout ce qui se trouve sous la fenêtre.

La fenêtre est placée juste sous le niveau des menus déroulants. Elle couvre donc les apps, le Dock et la barre des menus, mais pas les menus ouverts.

Elle est aussi rangée dans un bureau (space) privé, créé avec les API SkyLight (`SLSSpaceCreate`, `SLSSpaceSetAbsoluteLevel`, `SLSAddWindowsToSpaces`). Ce bureau reste au-dessus des autres, et Mission Control comme les changements de bureau ne l'animent pas. Sans ça, l'effet clignote pendant les transitions.

## Limites

- Vivid repose sur des API privées de Core Animation (`CABackdropLayer`, `CAFilter`) et de SkyLight. Une mise à jour de macOS peut casser l'app.
- Les menus déroulants ne sont pas saturés.
- Les captures d'écran ne montrent pas l'effet. Pendant que l'outil de capture de macOS est ouvert (⇧⌘3, ⇧⌘4, ⇧⌘5), Vivid retire son filtre : sans ça, la capture d'une fenêtre (⇧⌘4 puis Espace) sélectionnerait le filtre et échouerait.
- L'app est signée ad hoc (signature locale) et n'est pas notarisée par Apple.
- Les mises à jour automatiques font confiance aux releases de ce dépôt GitHub : quiconque peut publier une release ici peut faire installer son code.

## Désinstallation

Quitte Vivid depuis son menu, puis :

```bash
rm -rf /Applications/Vivid.app && defaults delete local.vivid.menubar
```

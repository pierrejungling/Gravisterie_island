# Gravisterie Island

La Dynamic Island de La Gravisterie pour macOS : une pastille en haut de l'écran qui s'élargit selon l'activité et s'ouvre en panneau.

Basé sur [ILoveNotch](https://github.com/niyamvora/ILoveNotch) 2.0.0 de Niyam Vora, sous licence MIT (voir [LICENSE](LICENSE) et [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)). La présentation d'origine est dans [docs/README-ILoveNotch.md](docs/README-ILoveNotch.md).

## Ce qui est ajouté

- Thème **Gravisterie** en verre dépoli, jour et nuit selon le soleil à Spa, lignes topographiques discrètes quand le panneau est ouvert.
- Pastille toute petite au repos sur un écran sans encoche, noire comme une encoche, de jour comme de nuit.
- Interface principale et saisie en français (« Déjeuner demain 13h pendant 1h »). Usage IA, Agents, Prompteur, Miroir et partage Android restent surtout en anglais.
- Choix du calendrier et de la liste de rappels à la création. Les sections de l'app Rappels ne sont pas accessibles (EventKit ne les expose pas).
- Musique façon Dynamic Island d'Apple : pochette à gauche, barres animées à droite, tant que la lecture dure.
- Onglet Médias : le grand lecteur, avec en dessous la liste des lectures (lecture/pause, muet et volume, partagés avec l'onglet Son). Un clic sur une ligne lui donne le lecteur. macOS n'envoie les commandes qu'à la lecture principale : Musique et Spotify sont pilotés par AppleScript, Safari et Chrome en JavaScript, ce que le navigateur n'accepte qu'après activation de « JavaScript à partir des événements Apple » (à n'activer qu'en connaissance de cause).
- Miniature YouTube quand macOS n'en fournit pas : l'app lit titres et adresses des onglets (autorisation Automatisation, sans JavaScript) puis charge l'image sur i.ytimg.com. C'est une requête réseau que le projet d'origine ne faisait pas.
- Onglet Son : une ou plusieurs sorties par app (menu sous chaque tranche), jouées en même temps via un périphérique agrégé privé. Aucune correction du décalage entre sorties. Écrit à partir des API Core Audio ; le principe a été étudié dans FineTune (GPL-3.0), dont aucun code n'est repris.
- Micro à garder (un Razer est choisi d'office la première fois) : remis comme entrée du Mac dès qu'il est branché ou au réveil. Un autre choix fait dans l'onglet Son est respecté jusqu'au rebranchement, au réveil ou à la relance. Réglage : onglet Son des réglages, ou clic droit sur une entrée.
- Presse-papiers : plusieurs fichiers en mini-dossier (tout recopier, ou un par un), image ou fichier pour une image copiée, « Ouvrir » pour un lien, « Afficher dans le Finder », filtres, ⌘1 à ⌘9, collage direct (⌥-clic, accès Accessibilité) et glisser vers une autre app. Plusieurs de ces fonctions s'inspirent de Maccy ; aucun code n'en est repris.
- Étagère : un côté « Liens » à côté des fichiers (nom, groupe, adresse) : un clic copie, « Tout copier » pour un groupe, ouvrir, modifier, glisser. Gardés sur le Mac seulement, hors du dépôt.
- Plusieurs live activities côte à côte dans la pilule (écrans sans encoche) : elle s'agrandit ou rétrécit, et survoler une bulle ouvre son onglet.
- Live activity Claude (module Agents) : trois points discrets pendant qu'il travaille, « Action requise » quand il attend, « Terminé » jusqu'à ce que tu ailles voir (10 min au plus).
- Notes : tes notes Apple (iCloud) dans l'onglet : lire, créer, modifier le texte simple. Les notes riches s'affichent avec leur mise en forme, images, tableaux et liens (page sans script ni accès réseau) ; elles restent en lecture seule pour ne rien abîmer.
- Son : le volume d'une app monte jusqu'à 200 % (la partie amplifiée en ambre, cran à 100 %, crêtes adoucies).
- La pilule Claude compte la durée du travail en cours.
- Écran avec encoche ou île de caméra : les live activities se posent de part et d'autre de la caméra (repères à gauche, lecture à droite, plusieurs à la fois), et le panneau ouvert pend de la caméra avec le nom de l'onglet et les boutons dans la bande noire. Sur un écran à île flottante (un trou de caméra d'environ 59 pt), deux pilules à 6 pt de l'île, à sa hauteur.
- Onglet Imprimante : suivi d'une Bambu Lab par le compte Bambu (avancement, heure de fin, couches, températures, bobines, image du modèle) et live activity, même hors du réseau local. Lecture seule. Caméra en direct sur le réseau local (« LAN Only Liveview » activé sur l'imprimante).
- Étagère dans l'ordre Liens, Infos, Fichiers. Fichiers : une bibliothèque (titre, groupe, menu des versions PNG/SVG/PDF), avec « Dépôt rapide » pour les fichiers déposés en passant.
- Liens, infos, fichiers et cartes du presse-papiers se glissent vers d'autres apps (toujours en copie).
- Étagère › Infos : des textes à recopier d'un clic (TVA, compte en banque, adresse), rangés par groupe et gardés sur le Mac (`infos.json`).
- Recopier depuis le presse-papiers laisse le panneau ouvert, avec « Copié » sur la carte.
- Aperçu des liens (image du site et favicône) : requêtes sans cookies vers des sites publics seulement ; un lien copié avec paramètres ou code n'interroge que l'accueil du site. `defaults write be.gravisterie.island links.previews -bool false` les coupe.
- Activité du débit réseau désactivée par défaut dans la pastille.
- Module **Respire**, avec un aperçu en direct du niveau du logo : pilote le logo Apple lumineux ([Respire](https://github.com/pierrejungling/Respire)). Il s'appuie sur une API privée d'Apple (CoreBrightness) qu'une mise à jour de macOS peut casser. Tant que l'app Respire tourne, le module lui laisse le logo.

## Installer ou mettre à jour

Il faut Xcode et [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
make install
```

L'app est compilée et signée localement : macOS peut redemander les accès (Calendrier, Rappels, Accessibilité) après une recompilation. Le module de mise à jour automatique du projet d'origine est retiré.

## Quitter et relancer

- Réglages (roue crantée de l'île) : **Relancer** et **Quitter** en bas de la barre latérale.
- Icône de la barre des menus, si elle est affichée : **Relancer** et **Quitter**.
- Onglet Respire : **Relancer** rend le logo à macOS puis le reprend, sans fermer l'app. Capot fermé, le logo n'est piloté que si « Allumer capot fermé » est coché et l'écran éveillé ; les écrans externes sont alors remis en « capot fermé » pour que True Tone ne les teinte pas (l'ordre de ces écritures dans `LightEmitter.overrideLid` ne doit pas changer). Le module démarre même tant que l'écran des autorisations est affiché.

## Écran des autorisations

Au lancement, si une autorisation nécessaire à un onglet activé manque, une fenêtre les liste et l'app ne démarre qu'une fois toutes accordées. On la rouvre depuis Réglages › Général › Autorisations.

- Sont vérifiées : Accessibilité, Calendrier, Rappels, Caméra, Micro, Reconnaissance vocale, son du système, dossiers (Téléchargements, Documents, Bureau), pilotage de Musique, Spotify, Safari, Chrome et Notes (si installés).
- macOS ne permet pas de vérifier d'avance les dossiers ni une app fermée : une fois accordés, ils sont retenus pour la signature en cours.
- Le réseau local n'a pas de vérification possible : macOS le demande au premier usage.
- L'état est relu auprès du service de confidentialité de macOS (API privée TCC), en plus des API publiques qui gardent parfois la réponse du lancement. Le son du système n'a que cette voie : si elle disparaît, la ligne ne bloque plus.
- Accessibilité : après une recompilation sans certificat, l'ancienne entrée reste cochée dans les Réglages Système sans valoir pour la nouvelle version. « Autoriser » la retire (`tccutil reset Accessibility be.gravisterie.island`) et la redemande.
- La fenêtre reprend le verre de l'île (thème Gravisterie nuit, curseur Transparence de Réglages › Apparence, fond plein avec « Réduire la transparence »). Tant qu'elle est ouverte, comme les Réglages, l'app prend une icône dans le Dock ; elle la rend à la fermeture.
- Si une autorisation ne peut pas être accordée : `defaults write be.gravisterie.island permissions.skipGate -bool true` saute l'écran.

## Signature : garder les autorisations d'une version à l'autre

Sans certificat, chaque compilation est signée « ad hoc » : macOS la prend pour une nouvelle app et redemande tout. Avec un certificat **Apple Development** (gratuit) dans le trousseau, `make install` l'utilise tout seul et les accès sont conservés.

Pour l'obtenir : Xcode › Settings › Accounts, ajouter son identifiant Apple, puis **Manage Certificates** › **+** › **Apple Development**. Vérifier avec `security find-identity -v -p codesigning`. Le premier `make install` signé redemande les accès une dernière fois.

## Icône

Composée dans `icon/icon.html`. Pour la régénérer : `python3 icon/make.py` (Google Chrome et la police Timeless installée sur le Mac).

## Réglages cachés

| Commande `defaults write be.gravisterie.island …` | Effet |
|---|---|
| `gravisterie.mode jour` ou `nuit` | force le mode (supprimer la clé pour revenir au soleil) |
| `gravisterie.lignes -bool false` | verre sans lignes topographiques |

## Code

- Thèmes : `Sources/NotchTheme/Themes/gravisterie*.json`, `DayNight.swift`
- Lignes topo et pastille : `Sources/NotchSurface/`
- Respire : `Sources/NotchFeatures/Respire/`
- Saisie en français : `Sources/NotchFeatures/Tasks/FrenchInput.swift`

`swift test` lance les tests. Certains tests hérités attendent encore les textes anglais.

Pour reprendre les nouveautés du projet d'origine : `git fetch upstream`, puis fusionner la version voulue.

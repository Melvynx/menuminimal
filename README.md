# MenuMinimal

MenuMinimal range les icônes de la barre des menus sur deux lignes. Il utilise AppKit et SwiftUI sur macOS 26 et Mac Apple silicon.

[Site](https://menuminimal.melvynx.dev) · [Téléchargement](https://menuminimal.melvynx.dev/download/MenuMinimal.zip)

## Utilisation

Décompresser l’archive, glisser l’app dans Applications et lancer MenuMinimal. Autoriser l’accessibilité et l’enregistrement de l’écran, puis relancer si macOS le demande. Le clic droit sur « … » ouvre la disposition. Un clic simple affiche les autres icônes. Le raccourci ⌥ clic expose temporairement les éléments originaux.

Les images disponibles restent dans le dossier utilisateur de support de l’application. La dernière image est conservée pour les fenêtres masquées. Certaines icônes peuvent afficher leur nom en attendant que macOS les dessine. Les menus personnalisés et les éléments derrière l’encoche peuvent être limités. Le changement de la rangée principale modifie les positions des éléments et relance le Centre de contrôle.

## Développement

Sur Mac avec Xcode 26, lancer `./build.sh`. Le résultat dans `build/MenuMinimal.app` est signé localement. Éviter d’exécuter deux copies simultanément. Le mode privé facultatif `PERSONAL=1 ./build.sh` inclut les préférences de démarrage propres à Melvyn. Il est désactivé pour la distribution.

## Distribution

Incrémenter la version dans [Info.plist](Resources/Info.plist), définir `SIGN_IDENTITY` avec une identité Developer ID Application et authentifier `asc`. Lancer `./scripts/release.sh`. Après validation Apple et Gatekeeper, vérifier le ZIP et son empreinte dans [download](website/public/download) puis les inclure dans le commit du site. Le workflow GitHub déploie le site statique sur Cloudflare depuis main. Une modification des sources Swift seule ne remplace jamais le téléchargement.

## Licence

Le code de MenuMinimal est disponible sous [licence MIT](LICENSE). Les marques et icônes des applications tierces restent la propriété de leurs auteurs. La police Geist est distribuée sous sa [propre licence](website/public/geist-license.txt).

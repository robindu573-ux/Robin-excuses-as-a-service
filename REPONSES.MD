# REPONSES.md — Partie B : sous le capot

## 1. Couches et cache

Chaque instruction du Dockerfile crée une couche. Docker réutilise une couche en cache tant que l'instruction et les fichiers qu'elle copie n'ont pas changé. Dès qu'une couche est invalidée, toutes les suivantes sont refaites.

**Changent rarement (en cache la plupart du temps) :**
- `FROM node:24-alpine` et `WORKDIR /app` : seulement si on change d'image de base.
- `ENV NODE_ENV=production`.
- `COPY package*.json ./` : seulement si on ajoute ou met à jour une dépendance.
- `RUN npm ci` / `RUN npm ci --omit=dev` : refait seulement quand `package.json` ou `package-lock.json` changent. C'est la couche la plus coûteuse en temps.

**Changent à chaque commit :**
- `COPY . .` : le code source change presque à chaque commit.
- `RUN npm run build` : dépend du code copié juste avant.
- `COPY --from=build /app/dist ./dist` : le code compilé change avec le code.
- `ARG GIT_SHA` / `ARG BUILD_DATE` / `ENV ...` : le SHA et la date changent à chaque build. Je les ai placés après `npm ci` pour ne pas casser son cache.

**Pourquoi `COPY package*.json` avant `COPY . .` ?** Si on copiait tout le code avant `npm ci`, la moindre modification d'un fichier source invaliderait la couche de `COPY . .`, donc aussi celle de `npm ci`, et toutes les dépendances seraient réinstallées à chaque build. En copiant d'abord seulement les fichiers de dépendances, `npm ci` reste en cache tant que les dépendances ne changent pas. Je l'ai vérifié : en modifiant le `README.md`, le build a affiché « Using cache » pour `npm ci`.

## 2. `.dockerignore`

Sans `.dockerignore`, `COPY . .` envoie tout le dossier du projet dans le contexte de build, puis dans l'image (surtout dans mon étape `build`, et dans toute image « naïve » en une étape). Retomberaient dedans :
- **`.env`** : les secrets (mots de passe, URL de base) seraient intégrés dans l'image. Comme l'image est publiée sur GHCR en public, ce serait une fuite de secrets.
- **`node_modules`** : le dossier local, lourd et installé pour une autre machine, se copierait par-dessus celui installé par `npm ci`, et pourrait provoquer des incompatibilités.
- **`dist`** : un ancien build local viendrait polluer l'image à la place d'un build propre.
- **`.git`** : tout l'historique du dépôt, lourd et potentiellement sensible.
- **`coverage`, `test`, `Dockerfile`** : des fichiers inutiles en production.

En plus, un contexte plus gros ralentit le build, et la moindre modification dans `.git` invaliderait le cache de `COPY . .`.

## 3. Image vs conteneur

Une **image** est un modèle figé, en lecture seule, fait de couches empilées (système de base, dépendances, code). On la construit avec `docker build` et on peut la publier. Un **conteneur** est une instance en cours d'exécution d'une image : un processus isolé, avec une fine couche modifiable (en écriture) au-dessus de l'image. Une même image `excuses` peut donner plusieurs conteneurs.

Un conteneur arrêté existe encore : il garde son système de fichiers et reste visible avec `docker ps -a`, jusqu'à ce qu'on le supprime avec `docker rm`. Avec `--rm` (comme dans mes commandes), il est supprimé automatiquement dès qu'il s'arrête, et tout ce qui avait été écrit dans sa couche modifiable est perdu. Sa suppression ne touche pas l'image.

## 4. `npm ci` vs `npm install`

`npm ci` installe exactement ce qui est décrit dans `package-lock.json`. Il supprime `node_modules` avant d'installer, il échoue si le lock et `package.json` ne sont pas cohérents, et il ne modifie jamais le lock. C'est plus rapide et strictement reproductible. `npm install`, lui, résout les intervalles de versions et peut mettre à jour le lock.

`package.json` donne seulement des intervalles (par exemple `^12.0.1` accepte n'importe quelle 12.x supérieure). Deux installations à des dates différentes peuvent donc récupérer des versions différentes, y compris pour les dépendances de dépendances. `package-lock.json` garantit en plus :
- la version exacte de **chaque** paquet de l'arbre complet, y compris les sous-dépendances ;
- l'URL d'origine et un hash d'intégrité vérifiant que le contenu téléchargé n'a pas changé.

On obtient ainsi la même installation sur mon poste, en CI, dans l'image Docker et chez un collègue.

## 5. La taille de l'image

Mon image naïve pesait 422 Mo, l'image multi-étapes 282 Mo (environ 33 % de moins). Une image lourde coûte en production :
- **Temps et bande passante** : chaque `docker push` vers GHCR et chaque téléchargement par Render transfèrent les couches. Plus l'image est grosse, plus les déploiements sont lents.
- **Démarrage à froid** : sur le plan gratuit de Render, l'instance se met en veille et doit retélécharger et relancer l'image, ce qui allonge le temps de réponse.
- **Stockage et coût** : le registre et le serveur stockent et transfèrent plus de données.
- **Surface d'attaque** : les outils de développement (TypeScript, Jest, ESLint...) n'ont rien à faire en production. Leur installation avait fait remonter 18 vulnérabilités modérées, contre 0 avec `npm ci --omit=dev`.

## 6. `localhost` dans `DATABASE_URL`

Chaque conteneur a son propre réseau isolé. Dans le conteneur de l'application, `localhost` désigne le conteneur lui-même, où aucun Postgres n'écoute : la connexion est refusée. En local, hors conteneur, `localhost` marche parce que Postgres publie son port 5432 sur ma machine (`-p 5432:5432`).

Il faut utiliser le **nom du conteneur Postgres** (`db`) sur un réseau partagé (`excuses-net`), par exemple `postgres://postgres:postgres@db:5432/excuses`. Sur le poste de l'IUT, le DNS de Podman ne démarrait pas (pas de session systemd utilisateur). J'ai donc créé le réseau avec `--disable-dns`, donné une IP fixe à `db` (`10.89.50.10`) et ajouté `--add-host db:10.89.50.10` au conteneur de l'application pour que le nom `db` soit résolu. En production, c'est l'hôte de la base Neon qui remplace `db`.


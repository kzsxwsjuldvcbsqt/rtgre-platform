# 0031. Installer les collections Ansible depuis leur dépôt

- Statut : accepté
- Date : 2026-12-28

## Contexte

Les contrôles de chaque pull request installent six collections Ansible, depuis galaxy.ansible.com. Le 26 décembre 2026, ce site a été coupé à la suite d'un [incident de sécurité](https://forum.ansible.com/t/galaxy-ansible-com-currently-down/47041), sans date de retour annoncée. Dès le lendemain, plus aucune pull request ne pouvait passer ses contrôles, ni la mise en ligne de l'image du site, ni les corrections de sécurité.

Les contraintes : garder des versions exactes et les propositions de Renovate, et ne pas dépendre d'un site de plus pour livrer.

## Options envisagées

### Attendre le retour de Galaxy

Rien à changer. Mais la livraison du site reste bloquée pour une durée inconnue, et le sera à la prochaine panne.

### Garder Galaxy, avec un cache

Le cache couvre une panne, sauf quand il est vide ou qu'une version change. Il faut encore Galaxy pour le remplir.

### Copier les collections dans ce dépôt

Aucune dépendance extérieure. Mais celle d'Oracle compte plus de deux mille fichiers, à relire à chaque montée de version.

### Les installer depuis le dépôt de leur éditeur

Chaque éditeur publie son code sur GitHub, avec une étiquette par version. `ansible-galaxy` sait installer depuis un dépôt Git, et Renovate suit ces étiquettes. GitHub héberge déjà ce dépôt et ses contrôles : s'il tombe, rien ne se livre de toute façon.

## Décision

`ansible/requirements.yml` désigne le dépôt Git de chaque collection et l'étiquette de sa version.

- **Sans résolution des dépendances** (`--no-deps`) : elle interroge Galaxy. La seule dépendance utile, celle de `community.docker`, est écrite dans la liste.
- **Un cache dans les workflows** : l'installation complète prend une minute, surtout pour la collection d'Oracle. Elle ne se refait que si la liste change.
- **ansible-lint ne réinstalle plus rien** (`offline: true`).

## Conséquences

- Une panne de Galaxy ne bloque plus ni les contrôles ni une reconstruction depuis un poste neuf.
- Le contenu ne change pas. Comparées fichier par fichier le 28 décembre 2026, les collections installées depuis Galaxy avant l'incident sont identiques à celles de ces dépôts. Seule celle d'Oracle en diffère, par la documentation qu'Oracle retire de Galaxy à cause de sa taille.
- Une étiquette Git peut être déplacée par qui contrôle le dépôt de l'éditeur, comme une version sur Galaxy. Renovate attend sept jours avant de fusionner une version corrective ([ADR 0030](0030-fusionner-seules-les-mises-a-jour-correctives.md)).
- Une nouvelle dépendance d'une collection n'est plus installée d'office : les tests Molecule échouent si elle manque, et il faut l'ajouter à la liste.

# 0029. Ne bloquer que sur les vulnérabilités qu'un changement apporte

- Statut : accepté
- Date : 2026-12-25

## Contexte

Trivy analysait chaque image déployée, sur chaque pull request, chaque fusion et chaque lundi. Une vulnérabilité HIGH ou CRITICAL sur une seule des vingt-quatre images faisait échouer le tout. L'[ADR 0028](0028-mettre-en-ligne-l-image-du-site-par-un-workflow-declenche.md) l'avait voulu ainsi : un contrôle rouge sans rapport retenait la mise en ligne du site.

En décembre 2026, cette règle a coûté plus qu'elle n'a protégé :

- **Les cinq promotions du site lancées depuis le 9 décembre ont échoué**, sur des vulnérabilités d'images tierces que le site ne touche pas. Trois mises en ligne ont été fusionnées à la main.
- **`main` est rouge depuis le 7 décembre.** Un contrôle toujours rouge ne signale plus rien : une vulnérabilité grave s'y perdrait.
- **Bloquer ne corrigeait rien.** La vulnérabilité est déjà dans le cluster. Refuser un changement qui ne l'apporte pas ne l'en retire pas.
- **Les vingt-quatre images sont concernées** au 25 décembre. Mettre à jour ne suffit pas : nginx 1.30.9, Loki 3.7.11 et Umami 3.5.1, à peine publiés, embarquent encore des paquets d'Alpine ou une version de Go sans leurs correctifs.

Les contraintes : `main` reste protégée par ses contrôles, aucune vulnérabilité ne doit passer inaperçue, et le suivi ne se fait pas en public ([SECURITY.md](../../SECURITY.md)).

## Options envisagées

### Garder la règle et tenir les exceptions à jour

`.trivyignore.yaml` accepte des exceptions justifiées et datées. Mais il en faudrait plusieurs chaque semaine, écrites dans l'urgence pour débloquer une mise en ligne : le contraire d'un examen.

### Ne retenir que les vulnérabilités corrigées

L'option `--ignore-unfixed` de Trivy écarte celles qui n'ont pas de correctif. Ici elles en ont presque toutes un, dans la bibliothèque : c'est l'image de l'éditeur qui n'est pas reconstruite. L'option n'écarterait presque rien.

### Ne retenir que les CRITICAL, partout

Simple, mais une pull request pourrait alors ajouter une image pleine de vulnérabilités HIGH sans que rien ne le dise.

### Séparer le contrôle d'un changement et le suivi de ce qui est en place

Une pull request répond de ce qu'elle apporte. Ce qui tourne déjà est suivi à part, et corrigé par les mises à jour.

## Décision

Le contrôle et le suivi sont séparés, dans le même script, [`scan-images.sh`](../../scripts/ci/scan-images.sh).

- **Sur une pull request**, seules les images qu'elle ajoute ou change sont analysées, et comparées à la version en place. Une vulnérabilité HIGH ou CRITICAL nouvelle fait échouer le contrôle. Une vulnérabilité que la version en place porte déjà est signalée sans bloquer : une mise à jour qui corrige une partie du problème n'est plus refusée pour le reste.
- **Sur `main`**, à chaque fusion et chaque lundi, toutes les images sont analysées. Le rapport part dans l'onglet Security de GitHub, que seuls les mainteneurs voient : une alerte s'y ouvre à la première analyse, et s'y ferme quand la vulnérabilité a quitté le cluster.
- **Seule une CRITICAL fait échouer `main`.** Elle demande une décision : mettre à jour, ou l'excepter dans `.trivyignore.yaml`, avec une justification et une échéance.
- **La correction vient des mises à jour**, que Renovate propose chaque semaine.

Le dépôt rtgre applique la même règle à l'image du site, avant de la publier.

## Conséquences

- Une vulnérabilité publiée sur une image tierce ne retient plus une mise en ligne du site. La conséquence de l'ADR 0028 qui le voulait est remplacée par cette décision.
- Un contrôle rouge redevient un signal : le changement apporte une vulnérabilité, ou une CRITICAL est en place.
- **Une vulnérabilité HIGH peut rester en place sans que rien ne soit rouge.** C'est le risque accepté. Les alertes de l'onglet Security donnent leur âge ; celles qui durent sont à examiner quand Renovate n'a plus rien à proposer.
- Les exceptions HIGH déjà écrites restent jusqu'à leur échéance, le 31 janvier 2027. Elles ne seront pas renouvelées : la vulnérabilité rejoindra le suivi.
- Les journaux du workflow restent publics et citent les vulnérabilités, comme avant.
- La comparaison se fait par identifiant et par paquet. Une même vulnérabilité qui passerait d'un outil de l'image à un autre ne serait pas vue comme nouvelle.

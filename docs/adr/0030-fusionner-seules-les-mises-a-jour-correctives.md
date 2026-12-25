# 0030. Fusionner seules les mises à jour correctives

- Statut : accepté
- Date : 2026-12-25

## Contexte

Les vulnérabilités des images déployées se corrigent par les mises à jour ([ADR 0029](0029-ne-bloquer-que-sur-les-vulnerabilites-qu-un-changement-apporte.md)), que Renovate propose chaque semaine. La plateforme a un seul exploitant : une vingtaine de propositions attendaient le 25 décembre 2026, et chacune demandait une relecture et une fusion à la main.

Les contraintes : ce qui est fusionné part en production dans les minutes qui suivent, `main` exige une branche à jour et des contrôles verts, et une version à peine publiée peut être retirée, ou piégée.

## Options envisagées

### Tout relire à la main

Rien n'entre sans un regard. Mais une correction de sécurité attend alors la disponibilité d'une seule personne, et les propositions s'accumulent.

### Tout fusionner seul

Aucune intervention. Mais une montée majeure de Traefik ou de Cilium peut couper le site, et aucun contrôle de ce dépôt ne le verrait : ils vérifient les manifestes, pas leur effet sur le cluster.

### Fusionner seules les corrections, et relire le reste

Les versions correctives et les nouvelles empreintes d'une même version changent peu de choses, et portent l'essentiel des corrections de sécurité. Les autres montées, et les composants dont tout dépend, gardent une relecture.

## Décision

Renovate fusionne lui-même les versions correctives (`patch`) et les nouvelles empreintes (`digest`), une fois **tous** les contrôles passés.

- **Jamais pour ce dont tout le reste dépend** : Kubernetes, Cilium, Argo CD, Traefik et Gateway API, Kyverno, cert-manager et PostgreSQL. Ni pour les providers Terraform, dont l'effet se lit dans un plan.
- **Sept jours d'attente** après la publication d'une version, quand son registre en donne la date, comme dans le dépôt rtgre. Une correction signalée par une alerte de sécurité n'attend pas.
- **Renovate, et non la fusion automatique de GitHub** : celle-ci n'attend que les contrôles obligatoires, qui ne comprennent ni l'analyse des images ni la validation des charts ([ADR 0028](0028-mettre-en-ligne-l-image-du-site-par-un-workflow-declenche.md)).

## Conséquences

- Les corrections courantes arrivent sans intervention. Renovate repasse quand il le décide : une fusion peut attendre une journée.
- **Une mise à jour peut casser le site sans relecture.** Les alertes et la sonde extérieure préviennent par courrier, et un `git revert` de la fusion rend la version d'avant.
- Les montées mineures et majeures restent des pull requests à relire, et celles des composants sensibles attendent toujours une approbation dans le tableau de bord.

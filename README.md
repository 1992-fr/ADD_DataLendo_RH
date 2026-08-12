<title>README — Projet RH DataLendo</title>

# Projet RH — DataLendo

Analyse RH sur un jeu de données synthétique de 1 500 employés : effectifs, turnover,
rétention, rémunération et performance, avec dataset enrichi, requêtes SQL,
document d'insights et livrables détaillés associés.

---

## 1. Structure du dépôt

```
Projet RH_DataLendo/
├── employes.csv                          # Source — fiche employé (1 ligne = 1 employé)
├── departements.csv                      # Source — référentiel départements
├── performances.csv                      # Source — évaluations trimestrielles
├── turnover.csv                          # Source — détail des départs
│
├── dataset_enrichi.csv                   # Sortie — employes.csv + colonnes dérivées
├── requetes_sql.sql                      # Toutes les requêtes SQL (PostgreSQL) reproduisant l'analyse
├── Insights_RH.md                        # Synthèse des résultats + recommandations RH
├── README.md                             # Ce fichier
├── analyse_rh.py                         # Script Python (pandas) source de toute l'analyse
│
└── Livrables_Analyse_RH/                 # Détail question par question
    ├── Analyse_RH_DataLendo_complet.xlsx #   Classeur unique, 1 onglet par tableau
    ├── Q1_effectifs_actifs.csv … Q15b_KPI_par_cohorte.csv
    └── rapport_analyse_complet.txt       #   Sortie texte complète du script
```

---

## 2. Tables sources

### `employes` *(fichier `employes.csv`)*

| Colonne | Type | Description |
|---|---|---|
| `id_employe` | int | Identifiant unique, 1 à 1500 |
| `nom`, `prenom` | text | Placeholders (`Nom_X`, `Prenom_X`) — jeu de données synthétique, pas de PII réelle |
| `poste` | text | Analyste / Développeur / Finance / Manager / RH |
| `departement_id` | int | Clé étrangère vers `departements.id_departement` |
| `date_embauche` | date | Comprise entre 2019-01-01 et 2023-12-30 |
| `date_depart` | date, nullable | Vide = employé actif. ⚠️ 34 lignes portent une date **postérieure** à la date d'analyse (2026-08-12) — cf. §5 |
| `salaire` | int | Salaire mensuel |

- 1 500 lignes. 1 300 ont `date_depart` vide ; 1 334 sont considérés actifs une fois les 34 dates futures prises en compte (cf. §5).

### `departements` *(fichier `departements.csv`)*

| Colonne | Type | Description |
|---|---|---|
| `id_departement` | int | Clé primaire, 1 à 10 |
| `nom_departement` | text | RH, Finance, Informatique, Data & Analytics, Marketing, Ventes, Service Client, Opérations, Juridique, Direction Générale |
| `manager` | text | Nom du responsable de département |
| `budget` | int | Budget annuel |

### `performances` *(fichier `performances.csv`)*

| Colonne | Type | Description |
|---|---|---|
| `id_performance` | int | Clé primaire, séquentielle |
| `id_employe` | int | Clé étrangère vers `employes.id_employe` |
| `date_evaluation` | date | Trimestrielle, 12 dates fixes de 2022-01-01 à 2024-10-01 |
| `score` | int | 0 à 100 |
| `objectifs_atteints` | bool | `True` / `False` |

- 18 000 lignes = 1 500 employés × 12 évaluations. **Couverture 100 %** : chaque employé a exactement 12 lignes, indépendamment de sa date réelle d'embauche ou de départ (génération systématique du jeu de données, non contrainte par la logique métier — voir §6 Hypothèses).
- **Aucune ligne pour 2025 ou 2026** : la dernière évaluation disponible est datée du 2024-10-01.

### `turnover` *(fichier `turnover.csv`)*

| Colonne | Type | Description |
|---|---|---|
| `id_depart` | int | Clé primaire |
| `id_employe` | int | Clé étrangère vers `employes.id_employe` |
| `date_depart` | date | ⚠️ Ne correspond PAS à `employes.date_depart` pour le même employé (cf. §5) |
| `type_depart` | text | `volontaire` / `involontaire` |
| `anciennete` | int | Ancienneté en années au moment du départ (déclaratif, non recalculé à partir des dates) |

- 200 lignes, correspondant aux 200 employés ayant une `date_depart` renseignée dans `employes.csv` (même population, cf. §5 pour la limite sur les dates).

---

## 3. Transformations effectuées

1. **Chargement** des 4 CSV en UTF-8 avec `pandas.read_csv`, parsing des colonnes de dates.
2. **Jointures** : `employes.departement_id` → `departements.id_departement` (nom de département lisible) ; `performances.id_employe` → `employes.id_employe` (score moyen par employé) ; `turnover.id_employe` → `employes.id_employe` (type de départ, sans jointure sur la date — cf. §5).
3. **Calcul du statut actif "date-aware"** : un employé est actif si `date_depart` est vide **ou** postérieure à la date de référence (voir §5) — pas seulement si `date_depart` est vide.
4. **Colonnes dérivées** (voir `dataset_enrichi.csv` et §4) : `actif`, `cohorte_embauche`, `anciennete_ans`, `score_moyen_performance`, `objectifs_atteints_pct`, `segment_performance_seuils_fixes`, `segment_performance_tercile`.
5. **Export** de chaque sous-analyse en CSV UTF-8 avec BOM (`utf-8-sig`) pour un affichage correct des accents à l'ouverture directe dans Excel, plus un classeur Excel consolidé (`Livrables_Analyse_RH/Analyse_RH_DataLendo_complet.xlsx`).

---

## 4. Colonnes dérivées (dataset enrichi)

| Colonne | Calcul |
|---|---|
| `actif` | `date_depart` vide **ou** postérieure à la date de référence → `True`, sinon `False` |
| `cohorte_embauche` | Année de `date_embauche` |
| `anciennete_ans` | `(date_depart si parti, sinon date de référence − date_embauche).jours / 365.25` |
| `score_moyen_performance` | Moyenne arithmétique des 12 scores de `performances` pour cet employé |
| `objectifs_atteints_pct` | % des 12 évaluations où `objectifs_atteints = True` |
| `segment_performance_seuils_fixes` | Faible (< 60) / Moyen (60-79) / Élevé (≥ 80), sur `score_moyen_performance` |
| `segment_performance_tercile` | Tercile de `score_moyen_performance` sur l'ensemble des 1 500 employés (Faible / Moyen / Élevé, ~500 chacun) |

---

## 5. ⚠️ Anomalies de données identifiées

Ces anomalies ont été détectées lors de l'exploration et **conservées telles quelles** dans les livrables (non corrigées à la source) ; elles sont documentées ici pour que toute réutilisation en tienne compte.

1. **Départs "futurs"** : 34 employés ont une `date_depart` dans `employes.csv` postérieure à la date de référence (jusqu'en 2029). Traités comme **actifs aujourd'hui** dans toutes les analyses (méthode "date-aware"), et non comme partis.
2. **Incohérence `employes.csv` ↔ `turnover.csv`** : pour les 200 employés présents dans les deux fichiers, la `date_depart` diffère systématiquement entre les deux sources (ex. employé #33 : 2028-08-03 dans `employes.csv` vs 2022-04-08 dans `turnover.csv`). En revanche, les distributions agrégées (nombre de départs par année, répartition volontaire/involontaire) sont identiques dans les deux fichiers — l'incohérence porte sur le lien *individuel* employé↔date, pas sur les volumes globaux.
   → **Méthode retenue** : `employes.csv` fait foi pour toute analyse liée aux dates (turnover par département/cohorte, rétention). `turnover.csv` est utilisé uniquement pour la proportion volontaire/involontaire (Q11), qui ne dépend pas de la date.
3. **Pas de champ "motif de départ" dans `employes.csv`** : disponible uniquement via `turnover.csv`, nécessitant une jointure par `id_employe` (fiable) mais sans date fiable (cf. point 2).
4. **`performances.csv` s'arrête au 2024-10-01`** : aucune donnée 2025-2026, alors même que des employés ont été embauchés jusqu'en 2023 et que la date de référence est mi-2026.

---

## 6. Hypothèses posées

Ces hypothèses ont été nécessaires faute de spécification explicite dans les données sources ; elles doivent être validées avec le métier avant tout usage en production.

| Hypothèse | Justification |
|---|---|
| **Date de référence : 2026-08-12** | Date du jour au moment de l'analyse. Remplacer par `CURRENT_DATE` dans `requetes_sql.sql` pour un usage continu. |
| **Statut actif = date-aware** (`date_depart` vide OU future) | Une date de départ future signifie que l'employé n'est pas encore parti à la date de référence — cf. anomalie §5.1. |
| **"12 derniers mois" = date de référence − 365 jours** | Pas de définition d'exercice fiscal fournie ; fenêtre glissante simple retenue. |
| **"3 derniers trimestres" = les 3 dates les plus récentes présentes dans `performances`** (2024-04-01 à 2024-10-01) | Le jeu de données s'arrête en 2024-10-01 ; pas de données 2025/2026. |
| **"Cette année" (feedback, Q13) = 2026, année de référence réelle** | Recherche stricte d'évaluations 2026 → résultat : 0 sur 1 500, tous les actifs sont "sans feedback" — signalé comme limite du dataset plutôt que comme diagnostic RH. |
| **Turnover par département = nb de départs historiques / effectif total ayant appartenu au département** | Mesure la propension au départ sur toute la durée d'observation, cohérente avec la présentation de référence (Direction Générale 17,7 %, Ventes 10,1 %). |
| **Segmentation performance : deux méthodes rapportées** — seuils fixes (0-100) ET tercile (relative) | La grille de notation est peu discriminante en valeur absolue (seuils fixes → 90 % "Moyen") ; le tercile est retenu comme version actionnable pour le RH. |
| **Ancienneté** = `(date_depart si parti, sinon date de référence) − date_embauche`, en années (÷365,25) | Standard pour ce type d'analyse de cohorte/rétention. |
| **Rétention "courbe de survie"** : un employé est "à risque" à l'année N seulement si `date_embauche + N ans ≤ date de référence` | Évite de biaiser les cohortes récentes, qui n'ont pas encore atteint les anciennetés élevées (censure à droite, cf. `requetes_sql.sql` §9b). |
| **Le champ `anciennete` de `turnover.csv` n'a pas été recalculé** | Utilisé tel quel (déclaratif) ; peut différer d'un recalcul strict par dates étant donné l'anomalie §5.2. |

---

## 7. Méthodologie

- **Langage d'analyse** : Python 3 / pandas (script [analyse_rh.py](analyse_rh.py)), toutes les valeurs de [Insights_RH.md](Insights_RH.md) en sont directement issues.
- **Requêtes SQL** ([requetes_sql.sql](requetes_sql.sql)) : réécriture complète en PostgreSQL de chaque analyse, sur le schéma relationnel décrit en §2, pour permettre la reproduction dans un entrepôt de données classique. Chaque section est numérotée pour correspondre exactement aux 15 questions traitées dans `Insights_RH.md`.
- **Export** : CSV `utf-8-sig` (accents corrects sous Excel) + classeur Excel consolidé (`Livrables_Analyse_RH/Analyse_RH_DataLendo_complet.xlsx`, un onglet par tableau).
- **Statistiques** : moyennes, taux et terciles calculés directement (pandas `groupby`/`qcut` ou SQL `AVG`/`NTILE`) ; pas de test de significativité statistique formel (p-value) appliqué — les écarts observés sont interprétés en ordre de grandeur plutôt qu'en significativité testée.

---

## 8. Limites connues

- **Jeu de données synthétique** : noms/prénoms sont des placeholders — aucune donnée personnelle réelle.
- **Anomalies de dates** décrites en §5, non corrigées à la source (signalées telles quelles dans tous les livrables).
- **Pas de données de performance après 2024-10-01** : impossible d'évaluer la performance ou le feedback sur l'année en cours (2026).
- **Pas de champ "motif de départ" dans `employes.csv`** : disponible uniquement via `turnover.csv`, avec la réserve du §5.2 sur la fiabilité du lien par date.

---

## 9. Reproduire l'analyse

```bash
# Prérequis : Python 3 + pandas, numpy, openpyxl
pip install pandas numpy openpyxl

# Depuis le dossier Projet RH_DataLendo/
python analyse_rh.py
```

Le script relit les 4 CSV sources, recalcule l'intégralité des 15 analyses, régénère
`dataset_enrichi.csv` et tous les fichiers de `Livrables_Analyse_RH/`.

Pour rejouer l'analyse en base relationnelle : charger les 4 CSV dans un schéma
PostgreSQL conforme à la section §2, puis exécuter `requetes_sql.sql` (remplacer
`CURRENT_DATE` par `DATE '2026-08-12'` pour reproduire exactement les chiffres
documentés dans `Insights_RH.md`).

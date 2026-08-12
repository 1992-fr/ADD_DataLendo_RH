-- ============================================================================
-- REQUETES SQL — Analyse RH DataLendo
-- ============================================================================
-- Dialecte : PostgreSQL (utilise FILTER, NTILE, CORR, generate_series, AGE).
-- Portage MySQL / SQL Server : remplacer FILTER (WHERE x) par
--   SUM(CASE WHEN x THEN 1 ELSE 0 END) ; NTILE existe partout ; CORR n'existe
--   pas nativement en T-SQL (calcul manuel a partir de STDEV/COVAR).
--
-- Schema suppose (correspond directement aux 4 fichiers CSV sources) :
--
--   employes (
--     id_employe       INT PRIMARY KEY,
--     nom              TEXT,           -- placeholder "Nom_X", pas de PII reelle
--     prenom           TEXT,           -- placeholder "Prenom_X"
--     poste            TEXT,           -- Analyste | Developpeur | Finance | Manager | RH
--     departement_id   INT REFERENCES departements(id_departement),
--     date_embauche    DATE,
--     date_depart      DATE NULL,      -- NULL = employe actif
--     salaire          INT
--   )
--
--   departements (
--     id_departement   INT PRIMARY KEY,
--     nom_departement  TEXT,
--     manager          TEXT,
--     budget           INT
--   )
--
--   performances (
--     id_performance     INT PRIMARY KEY,
--     id_employe         INT REFERENCES employes(id_employe),
--     date_evaluation    DATE,          -- trimestrielle, 12 dates fixes 2022-01-01 -> 2024-10-01
--     score              INT,           -- 0-100
--     objectifs_atteints BOOLEAN
--   )
--
--   turnover (
--     id_depart     INT PRIMARY KEY,
--     id_employe    INT REFERENCES employes(id_employe),
--     date_depart   DATE,
--     type_depart   TEXT,               -- 'volontaire' | 'involontaire'
--     anciennete    INT
--   )
--
-- ⚠️ NOTE DE QUALITE DES DONNEES (a lire avant d'utiliser ces requetes) :
-- Pour un meme id_employe, employes.date_depart et turnover.date_depart NE
-- CORRESPONDENT PAS (verifie sur les 200 departs communs aux deux tables).
-- Les distributions agregees (par annee, par type) sont en revanche identiques
-- dans les deux fichiers. Consequence retenue dans ces requetes :
--   - employes.date_depart est la source de verite pour "qui est actif",
--     "quand est-il parti", "turnover par departement/cohorte" (auto-coherent,
--     ne necessite aucune jointure de date avec turnover).
--   - turnover.type_depart est utilise UNIQUEMENT pour la proportion
--     volontaire/involontaire globale (Q11), qui ne depend pas de la date.
-- Ne pas joindre turnover.date_depart a employes.date_depart en pensant
-- obtenir la date "corrigee" d'un depart precis : elles divergent.
--
-- Reference temporelle : CURRENT_DATE est utilise partout. L'analyse
-- originale (resultats documentes dans insights_rh.md) a ete executee avec
-- CURRENT_DATE = DATE '2026-08-12'. Remplacez CURRENT_DATE par cette valeur
-- pour reproduire exactement les memes chiffres a une date ulterieure.
--
-- Par ailleurs, 34 employes ont une date_depart POSTERIEURE a la date de
-- reference (departs "planifies" dans le futur, artefact du jeu de donnees
-- synthetique). Ces requetes traitent donc un employe comme actif si
-- date_depart IS NULL OU date_depart > CURRENT_DATE ("date-aware"), et non
-- simplement date_depart IS NULL. Cf. Q1 pour les deux variantes.
-- ============================================================================


-- ============================================================================
-- 1) Combien d'employes sont actuellement actifs ?
-- ============================================================================

-- 1a) Methode brute (champ date_depart vide) — utilisee dans le rapport initial
SELECT COUNT(*) AS nb_actifs_brut
FROM employes
WHERE date_depart IS NULL;

-- 1b) Methode date-aware (retenue) — inclut les 34 departs planifies dans le futur
SELECT COUNT(*) AS nb_actifs_date_aware
FROM employes
WHERE date_depart IS NULL OR date_depart > CURRENT_DATE;


-- ============================================================================
-- 2) Combien de departs avons-nous eu sur les 12 derniers mois ?
-- ============================================================================
SELECT COUNT(*) AS departs_12_derniers_mois
FROM employes
WHERE date_depart IS NOT NULL
  AND date_depart > CURRENT_DATE - INTERVAL '12 months'
  AND date_depart <= CURRENT_DATE;

-- 2b) Detail par departement
SELECT d.nom_departement, COUNT(*) AS nb_departs
FROM employes e
JOIN departements d ON d.id_departement = e.departement_id
WHERE e.date_depart IS NOT NULL
  AND e.date_depart > CURRENT_DATE - INTERVAL '12 months'
  AND e.date_depart <= CURRENT_DATE
GROUP BY d.nom_departement
ORDER BY nb_departs DESC;


-- ============================================================================
-- 3) Quels departements ont le turnover le plus eleve ?
-- ============================================================================
-- Taux = nb de departs (tous historiques) / effectif total ayant appartenu au departement
SELECT
    d.nom_departement,
    COUNT(*)                                                   AS effectif_total,
    COUNT(e.date_depart)                                       AS nb_departs,
    COUNT(*) FILTER (WHERE e.date_depart IS NULL OR e.date_depart > CURRENT_DATE) AS actifs,
    ROUND(100.0 * COUNT(e.date_depart) / COUNT(*), 1)          AS taux_turnover_pct
FROM employes e
JOIN departements d ON d.id_departement = e.departement_id
GROUP BY d.nom_departement
ORDER BY taux_turnover_pct DESC;


-- ============================================================================
-- 4) Quel est le salaire moyen par departement ?
-- ============================================================================
SELECT
    d.nom_departement,
    COUNT(*) FILTER (WHERE e.date_depart IS NULL OR e.date_depart > CURRENT_DATE) AS nb_actifs,
    ROUND(AVG(e.salaire) FILTER (WHERE e.date_depart IS NULL OR e.date_depart > CURRENT_DATE), 0) AS salaire_moyen_actifs,
    ROUND(AVG(e.salaire), 0)                                                       AS salaire_moyen_tous_employes
FROM employes e
JOIN departements d ON d.id_departement = e.departement_id
GROUP BY d.nom_departement
ORDER BY salaire_moyen_actifs DESC;


-- ============================================================================
-- 5) Quels employes ont plus de 5 ans d'anciennete ?
-- ============================================================================
-- Anciennete calculee a la date de depart si l'employe est parti, sinon a CURRENT_DATE
-- NB : DATE - DATE renvoie directement un nombre de jours (entier) en PostgreSQL,
-- pas besoin d'EXTRACT/EPOCH — on divise simplement par 365.25.
SELECT
    e.id_employe, e.nom, e.prenom, e.poste, d.nom_departement,
    e.date_embauche,
    (e.date_depart IS NULL OR e.date_depart > CURRENT_DATE) AS actif,
    ROUND(
        (COALESCE(LEAST(e.date_depart, CURRENT_DATE), CURRENT_DATE) - e.date_embauche) / 365.25
    , 2) AS anciennete_annees,
    e.salaire
FROM employes e
JOIN departements d ON d.id_departement = e.departement_id
WHERE (COALESCE(LEAST(e.date_depart, CURRENT_DATE), CURRENT_DATE) - e.date_embauche) / 365.25 > 5
ORDER BY anciennete_annees DESC;


-- ============================================================================
-- 6) Classement des departements par performance moyenne trimestrielle
-- ============================================================================
-- 6a) Score moyen global par departement (toutes evaluations, tous trimestres confondus)
SELECT
    d.nom_departement,
    ROUND(AVG(p.score), 2) AS score_moyen_global,
    COUNT(*)                AS nb_evaluations
FROM performances p
JOIN employes e ON e.id_employe = p.id_employe
JOIN departements d ON d.id_departement = e.departement_id
GROUP BY d.nom_departement
ORDER BY score_moyen_global DESC;

-- 6b) Detail departement x trimestre (matrice pivot)
SELECT
    d.nom_departement,
    p.date_evaluation,
    ROUND(AVG(p.score), 2) AS score_moyen_trimestre
FROM performances p
JOIN employes e ON e.id_employe = p.id_employe
JOIN departements d ON d.id_departement = e.departement_id
GROUP BY d.nom_departement, p.date_evaluation
ORDER BY d.nom_departement, p.date_evaluation;


-- ============================================================================
-- 7) Top 10 employes sur les 3 derniers trimestres disponibles
-- ============================================================================
WITH derniers_trimestres AS (
    SELECT DISTINCT date_evaluation
    FROM performances
    ORDER BY date_evaluation DESC
    LIMIT 3
),
scores_recents AS (
    SELECT p.id_employe, AVG(p.score) AS score_moyen, COUNT(*) AS nb_eval
    FROM performances p
    JOIN derniers_trimestres dt ON dt.date_evaluation = p.date_evaluation
    GROUP BY p.id_employe
    HAVING COUNT(*) = 3   -- garantit les 3 trimestres complets
)
SELECT
    e.id_employe, e.nom, e.prenom, e.poste, d.nom_departement,
    (e.date_depart IS NULL OR e.date_depart > CURRENT_DATE) AS actif,
    ROUND(s.score_moyen, 2) AS score_moyen_3_derniers_trimestres
FROM scores_recents s
JOIN employes e ON e.id_employe = s.id_employe
JOIN departements d ON d.id_departement = e.departement_id
ORDER BY s.score_moyen DESC
LIMIT 10;


-- ============================================================================
-- 8) Employes les moins performants (actifs) et leur departement
-- ============================================================================
WITH score_global AS (
    SELECT id_employe, AVG(score) AS score_moyen
    FROM performances
    GROUP BY id_employe
)
SELECT
    e.id_employe, e.nom, e.prenom, e.poste, d.nom_departement,
    ROUND(s.score_moyen, 2) AS score_moyen_global,
    e.salaire
FROM score_global s
JOIN employes e ON e.id_employe = s.id_employe
JOIN departements d ON d.id_departement = e.departement_id
WHERE e.date_depart IS NULL OR e.date_depart > CURRENT_DATE   -- actifs uniquement
ORDER BY s.score_moyen ASC
LIMIT 50;

-- 8b) Repartition par departement de ces 50 employes actifs les moins performants
WITH score_global AS (
    SELECT id_employe, AVG(score) AS score_moyen
    FROM performances
    GROUP BY id_employe
),
bottom50 AS (
    SELECT s.id_employe, e.departement_id
    FROM score_global s
    JOIN employes e ON e.id_employe = s.id_employe
    WHERE e.date_depart IS NULL OR e.date_depart > CURRENT_DATE
    ORDER BY s.score_moyen ASC
    LIMIT 50
)
SELECT d.nom_departement, COUNT(*) AS nb_dans_bottom50
FROM bottom50 b
JOIN departements d ON d.id_departement = b.departement_id
GROUP BY d.nom_departement
ORDER BY nb_dans_bottom50 DESC;


-- ============================================================================
-- 9) Retention moyenne par cohorte d'embauche
-- ============================================================================
-- 9a) Retention "instantanee" (au jour de l'analyse)
SELECT
    EXTRACT(YEAR FROM date_embauche)::INT                                                          AS cohorte,
    COUNT(*)                                                                                        AS effectif_embauche,
    COUNT(*) FILTER (WHERE date_depart IS NULL OR date_depart > CURRENT_DATE)                       AS actifs_aujourdhui,
    ROUND(100.0 * COUNT(*) FILTER (WHERE date_depart IS NULL OR date_depart > CURRENT_DATE)
          / COUNT(*), 1)                                                                            AS taux_retention_pct
FROM employes
GROUP BY cohorte
ORDER BY cohorte;

-- 9b) Courbe de survie : % encore present a N annees pleines apres l'embauche, toutes cohortes
--     (censure a droite : une cohorte n'est "a risque" a l'annee N que si elle a eu le temps de l'atteindre)
WITH annees AS (
    SELECT generate_series(0, 6) AS n
)
SELECT
    a.n AS annees_depuis_embauche,
    COUNT(*) FILTER (
        WHERE date_embauche + (a.n * INTERVAL '1 year') <= CURRENT_DATE
    ) AS nb_employes_eligibles,
    ROUND(100.0 *
        COUNT(*) FILTER (
            WHERE date_embauche + (a.n * INTERVAL '1 year') <= CURRENT_DATE
              AND (date_depart IS NULL
                   OR date_depart >= date_embauche + (a.n * INTERVAL '1 year'))
        )
        / NULLIF(COUNT(*) FILTER (
            WHERE date_embauche + (a.n * INTERVAL '1 year') <= CURRENT_DATE
          ), 0)
    , 1) AS taux_presence_pct
FROM employes
CROSS JOIN annees a
GROUP BY a.n
ORDER BY a.n;


-- ============================================================================
-- 10) Quels departements recrutent le plus souvent ?
-- ============================================================================
SELECT
    d.nom_departement,
    COUNT(*) AS nb_embauches_total
FROM employes e
JOIN departements d ON d.id_departement = e.departement_id
GROUP BY d.nom_departement
ORDER BY nb_embauches_total DESC;

-- 10b) Detail par departement et par annee d'embauche
SELECT
    d.nom_departement,
    EXTRACT(YEAR FROM e.date_embauche)::INT AS annee,
    COUNT(*)                                AS nb_embauches
FROM employes e
JOIN departements d ON d.id_departement = e.departement_id
GROUP BY d.nom_departement, annee
ORDER BY d.nom_departement, annee;


-- ============================================================================
-- 11) Proportion des departs volontaires vs involontaires
-- ============================================================================
-- Source : table turnover (independante des dates de employes.date_depart, cf. note en tete de fichier)
SELECT
    type_depart,
    COUNT(*)                                           AS nb,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 1)  AS proportion_pct,
    ROUND(AVG(anciennete), 2)                           AS anciennete_moyenne_au_depart
FROM turnover
GROUP BY type_depart;


-- ============================================================================
-- 12) Distribution des postes par anciennete
-- ============================================================================
WITH base AS (
    SELECT
        poste,
        (COALESCE(LEAST(date_depart, CURRENT_DATE), CURRENT_DATE) - date_embauche) / 365.25 AS anciennete
    FROM employes
)
SELECT
    poste,
    COUNT(*)                                                    AS nb_employes,
    ROUND(AVG(anciennete), 2)                                   AS anciennete_moyenne,
    COUNT(*) FILTER (WHERE anciennete < 1)                      AS tranche_moins_1an,
    COUNT(*) FILTER (WHERE anciennete >= 1 AND anciennete < 2)  AS tranche_1_2ans,
    COUNT(*) FILTER (WHERE anciennete >= 2 AND anciennete < 3)  AS tranche_2_3ans,
    COUNT(*) FILTER (WHERE anciennete >= 3 AND anciennete < 5)  AS tranche_3_5ans,
    COUNT(*) FILTER (WHERE anciennete >= 5)                     AS tranche_5ans_et_plus
FROM base
GROUP BY poste
ORDER BY anciennete_moyenne DESC;


-- ============================================================================
-- 13) Employes n'ayant pas recu de feedback cette annee (2026)
-- ============================================================================
-- Verification prealable : aucune ligne de performances n'existe pour 2025 ou 2026
SELECT COUNT(*) AS nb_evaluations_2025_2026
FROM performances
WHERE EXTRACT(YEAR FROM date_evaluation) IN (2025, 2026);
-- -> Resultat attendu : 0. Consequence : TOUS les employes actifs sont sans feedback
--    formel pour l'annee en cours (limite du dataset, pas un signal RH).

SELECT
    e.id_employe, e.nom, e.prenom, e.poste, d.nom_departement,
    (SELECT MAX(date_evaluation) FROM performances) AS derniere_evaluation_connue
FROM employes e
JOIN departements d ON d.id_departement = e.departement_id
WHERE (e.date_depart IS NULL OR e.date_depart > CURRENT_DATE)
  AND NOT EXISTS (
        SELECT 1 FROM performances p
        WHERE p.id_employe = e.id_employe
          AND EXTRACT(YEAR FROM p.date_evaluation) = 2026
      );


-- ============================================================================
-- 14) Segmentation des employes par niveau de performance
-- ============================================================================
-- 14a) Seuils fixes (0-100) : peu discriminant sur ce dataset (grille de notation
--      trop homogene) -> a titre de reference uniquement, cf. insights_rh.md
WITH score_emp AS (
    SELECT id_employe, AVG(score) AS score_moyen
    FROM performances
    GROUP BY id_employe
)
SELECT
    e.id_employe, e.poste, d.nom_departement,
    ROUND(s.score_moyen, 2) AS score_moyen,
    CASE
        WHEN s.score_moyen < 60 THEN 'Faible'
        WHEN s.score_moyen < 80 THEN 'Moyen'
        ELSE 'Eleve'
    END AS segment_seuils_fixes
FROM score_emp s
JOIN employes e ON e.id_employe = s.id_employe
JOIN departements d ON d.id_departement = e.departement_id
ORDER BY s.score_moyen DESC;

-- 14b) Segmentation par tercile (relative, recommandee : garantit 3 groupes
--      equilibres malgre la faible dispersion des scores)
WITH score_emp AS (
    SELECT id_employe, AVG(score) AS score_moyen
    FROM performances
    GROUP BY id_employe
),
tercile AS (
    SELECT id_employe, score_moyen, NTILE(3) OVER (ORDER BY score_moyen) AS tercile
    FROM score_emp
)
SELECT
    e.id_employe, e.poste, d.nom_departement,
    ROUND(t.score_moyen, 2) AS score_moyen,
    CASE t.tercile WHEN 1 THEN 'Faible' WHEN 2 THEN 'Moyen' ELSE 'Eleve' END AS segment_tercile
FROM tercile t
JOIN employes e ON e.id_employe = t.id_employe
JOIN departements d ON d.id_departement = e.departement_id
ORDER BY t.score_moyen DESC;

-- 14c) Comptage par segment (les deux methodes)
WITH score_emp AS (
    SELECT id_employe, AVG(score) AS score_moyen FROM performances GROUP BY id_employe
)
SELECT
    CASE WHEN score_moyen < 60 THEN 'Faible' WHEN score_moyen < 80 THEN 'Moyen' ELSE 'Eleve' END AS segment_seuils_fixes,
    COUNT(*) AS nb
FROM score_emp
GROUP BY segment_seuils_fixes;


-- ============================================================================
-- 15) Tableau resume des KPI par departement et par cohorte
-- ============================================================================
-- 15a) KPIs par departement
WITH score_emp AS (
    SELECT id_employe, AVG(score) AS score_moyen
    FROM performances
    GROUP BY id_employe
)
SELECT
    d.nom_departement,
    COUNT(*)                                                                                        AS effectif_total,
    COUNT(*) FILTER (WHERE e.date_depart IS NULL OR e.date_depart > CURRENT_DATE)                   AS actifs,
    COUNT(e.date_depart)                                                                             AS departs_total,
    ROUND(100.0 * COUNT(e.date_depart) / COUNT(*), 1)                                                AS taux_turnover_pct,
    ROUND(AVG(e.salaire) FILTER (WHERE e.date_depart IS NULL OR e.date_depart > CURRENT_DATE), 0)    AS salaire_moyen_actifs,
    ROUND(AVG(
        (COALESCE(LEAST(e.date_depart, CURRENT_DATE), CURRENT_DATE) - e.date_embauche) / 365.25
    ), 2)                                                                                             AS anciennete_moyenne_ans,
    ROUND(AVG(s.score_moyen), 2)                                                                      AS score_performance_moyen
FROM employes e
JOIN departements d ON d.id_departement = e.departement_id
LEFT JOIN score_emp s ON s.id_employe = e.id_employe
GROUP BY d.nom_departement
ORDER BY taux_turnover_pct DESC;

-- 15b) KPIs par cohorte d'embauche
WITH score_emp AS (
    SELECT id_employe, AVG(score) AS score_moyen
    FROM performances
    GROUP BY id_employe
)
SELECT
    EXTRACT(YEAR FROM e.date_embauche)::INT                                                          AS cohorte_embauche,
    COUNT(*)                                                                                          AS effectif_embauche,
    COUNT(*) FILTER (WHERE e.date_depart IS NULL OR e.date_depart > CURRENT_DATE)                     AS actifs_aujourdhui,
    ROUND(100.0 * COUNT(*) FILTER (WHERE e.date_depart IS NULL OR e.date_depart > CURRENT_DATE)
          / COUNT(*), 1)                                                                              AS taux_retention_pct,
    ROUND(AVG(e.salaire), 0)                                                                          AS salaire_moyen,
    ROUND(AVG(s.score_moyen), 2)                                                                      AS score_performance_moyen
FROM employes e
LEFT JOIN score_emp s ON s.id_employe = e.id_employe
GROUP BY cohorte_embauche
ORDER BY cohorte_embauche;

-- ============================================================================
-- FIN
-- ============================================================================

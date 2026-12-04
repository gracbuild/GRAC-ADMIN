-- =====================================================================
-- Export one release in Bulk Upload Template 1 layout
-- Run each SELECT, copy the grid (with headers) into the matching sheet.
-- Column names and order match the template exactly.
-- =====================================================================
DECLARE @release_id BIGINT = 123;   -- <<< release id

-- 1. Authority -------------------------------------------------------
SELECT  au.authority_code  AS [authorityCode],
        au.authority_name  AS [authorityName],
        au.description     AS [description],
        au.jurisdiction    AS [jurisdiction],
        au.website         AS [website]
FROM    GRAC_New.release r
JOIN    GRAC_New.artifact  a  ON a.artifact_id  = r.artifact_id
JOIN    GRAC_New.authority au ON au.authority_id = a.authority_id
WHERE   r.release_id = @release_id;

-- 2. Artifact --------------------------------------------------------
SELECT  au.authority_code    AS [authorityCode],
        a.artifact_code      AS [artifactCode],
        a.artifact_name      AS [artifactName],
        a.description        AS [description],
        a.artifact_category  AS [artifactCategory],
        a.industry           AS [industry],
        a.jurisdiction       AS [jurisdiction]
FROM    GRAC_New.release r
JOIN    GRAC_New.artifact  a  ON a.artifact_id  = r.artifact_id
JOIN    GRAC_New.authority au ON au.authority_id = a.authority_id
WHERE   r.release_id = @release_id;

-- 3. Release ---------------------------------------------------------
SELECT  a.artifact_code                    AS [artifactCode],
        r.version_no                       AS [versionNo],
        CONVERT(CHAR(10), r.effective_dt, 23) AS [effectiveDate],   -- YYYY-MM-DD
        CONVERT(CHAR(10), r.end_dt, 23)       AS [endDate],
        r.release_notes                    AS [releaseNotes],
        CASE WHEN r.status = N'Active' THEN N'Active' ELSE N'Draft' END AS [releaseStatus]  -- template allows Draft/Active only
FROM    GRAC_New.release r
JOIN    GRAC_New.artifact a ON a.artifact_id = r.artifact_id
WHERE   r.release_id = @release_id;

-- 4. Source Classification ------------------------------------------
SELECT  a.artifact_code           AS [artifactCode],
        r.version_no              AS [versionNo],
        sc.classification_code    AS [classificationCode],
        sc.classification_name    AS [classificationName],
        sc.classification_scheme  AS [classificationScheme],
        sc.description            AS [description],
        sc.display_order          AS [displayOrder]
FROM    GRAC_New.statement_classification sc
JOIN    GRAC_New.release  r ON r.release_id  = sc.release_id
JOIN    GRAC_New.artifact a ON a.artifact_id = r.artifact_id
WHERE   sc.release_id = @release_id
  AND   sc.status = N'Active'
ORDER BY sc.display_order, sc.classification_code;

-- 5. Source Structure (parents always before children) ---------------
;WITH tree AS (
    SELECT  n.structure_node_id, n.parent_node_id,
            CAST(RIGHT(CONCAT(N'000000', n.display_order), 6) + N'.' + n.node_reference AS NVARCHAR(MAX)) AS sort_path
    FROM    GRAC_New.source_structure_node n
    WHERE   n.release_id = @release_id AND n.parent_node_id IS NULL AND n.status = N'Active'
    UNION ALL
    SELECT  c.structure_node_id, c.parent_node_id,
            CAST(t.sort_path + N'/' + RIGHT(CONCAT(N'000000', c.display_order), 6) + N'.' + c.node_reference AS NVARCHAR(MAX))
    FROM    GRAC_New.source_structure_node c
    JOIN    tree t ON t.structure_node_id = c.parent_node_id
    WHERE   c.release_id = @release_id AND c.status = N'Active'
)
SELECT  a.artifact_code     AS [artifactCode],
        r.version_no        AS [versionNo],
        p.node_reference    AS [parentNodeReference],
        n.node_level        AS [nodeLevel],
        n.node_type         AS [nodeType],
        n.node_reference    AS [nodeReference],
        n.node_title        AS [nodeTitle],
        n.description       AS [description],
        n.display_order     AS [displayOrder]
FROM    tree t
JOIN    GRAC_New.source_structure_node n ON n.structure_node_id = t.structure_node_id
LEFT JOIN GRAC_New.source_structure_node p ON p.structure_node_id = n.parent_node_id
JOIN    GRAC_New.release  r ON r.release_id  = n.release_id
JOIN    GRAC_New.artifact a ON a.artifact_id = r.artifact_id
ORDER BY t.sort_path
OPTION (MAXRECURSION 100);

-- 6. Source Statements ----------------------------------------------
;WITH tree AS (
    SELECT  n.structure_node_id,
            CAST(RIGHT(CONCAT(N'000000', n.display_order), 6) + N'.' + n.node_reference AS NVARCHAR(MAX)) AS sort_path
    FROM    GRAC_New.source_structure_node n
    WHERE   n.release_id = @release_id AND n.parent_node_id IS NULL
    UNION ALL
    SELECT  c.structure_node_id,
            CAST(t.sort_path + N'/' + RIGHT(CONCAT(N'000000', c.display_order), 6) + N'.' + c.node_reference AS NVARCHAR(MAX))
    FROM    GRAC_New.source_structure_node c
    JOIN    tree t ON t.structure_node_id = c.parent_node_id
    WHERE   c.release_id = @release_id
)
SELECT  a.artifact_code        AS [artifactCode],
        r.version_no           AS [versionNo],
        n.node_reference       AS [structureNodeReference],
        cls.codes              AS [classificationCode],      -- multiple codes joined with |
        fs.statement_reference AS [statementReference],
        fs.statement_title     AS [statementTitle],
        fs.statement_text      AS [statementText],
        fs.statement_type      AS [statementType],
        fs.remarks             AS [remarks],
        fs.display_order       AS [displayOrder]
FROM    GRAC_New.framework_statement fs
JOIN    GRAC_New.source_structure_node n ON n.structure_node_id = fs.structure_node_id
JOIN    tree t                            ON t.structure_node_id = fs.structure_node_id
JOIN    GRAC_New.release  r ON r.release_id  = fs.release_id
JOIN    GRAC_New.artifact a ON a.artifact_id = r.artifact_id
OUTER APPLY (
    SELECT STRING_AGG(sc.classification_code, N'|')
             WITHIN GROUP (ORDER BY sc.display_order, sc.classification_code) AS codes
    FROM   GRAC_New.framework_statement_classification_map m
    JOIN   GRAC_New.statement_classification sc
             ON sc.statement_classification_id = m.statement_classification_id
    WHERE  m.framework_statement_id = fs.framework_statement_id
      AND  m.status  = N'Active'
      AND  sc.status = N'Active'
) cls
WHERE   fs.release_id = @release_id
  AND   fs.status = N'Active'
ORDER BY t.sort_path, fs.display_order, fs.statement_reference
OPTION (MAXRECURSION 100);

-- Optional: rows that would fail template length limits
SELECT N'statementText > 4000' AS issue, fs.statement_reference, LEN(fs.statement_text) AS len
FROM   GRAC_New.framework_statement fs
WHERE  fs.release_id = @release_id AND fs.status = N'Active' AND LEN(fs.statement_text) > 4000
UNION ALL
SELECT N'node description > 4000', n.node_reference, LEN(n.description)
FROM   GRAC_New.source_structure_node n
WHERE  n.release_id = @release_id AND n.status = N'Active' AND LEN(n.description) > 4000;

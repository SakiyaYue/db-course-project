SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE teabar_api.usp_CategoryDescendants @category_id VARCHAR(128)
AS
BEGIN
    SET NOCOUNT ON;
    ;WITH tree AS (
        SELECT category_id, parent_id, category_name, 0 AS depth,
               CONVERT(VARCHAR(MAX), '/' + category_id + '/') AS category_path,
               CONVERT(BIT, 0) AS cycle
        FROM dbo.ProductCategory WHERE category_id = @category_id
        UNION ALL
        SELECT child.category_id, child.parent_id, child.category_name, t.depth + 1,
               CONVERT(VARCHAR(MAX), t.category_path + child.category_id + '/'),
               CONVERT(BIT, IIF(CHARINDEX('/' + child.category_id + '/', t.category_path) > 0, 1, 0))
        FROM dbo.ProductCategory AS child JOIN tree AS t ON child.parent_id = t.category_id
        WHERE t.cycle = 0
    )
    SELECT category_id, parent_id, category_name, depth, category_path, cycle
    INTO #CategoryTree
    FROM tree
    OPTION (MAXRECURSION 32767);

    IF EXISTS (SELECT 1 FROM #CategoryTree WHERE cycle = 1)
        THROW 52959, N'商品分类存在循环父子关系。', 1;

    SELECT category_id, parent_id, category_name, depth, category_path
    FROM #CategoryTree
    WHERE depth > 0
    ORDER BY category_path;
END;
GO
GRANT EXECUTE ON teabar_api.usp_CategoryDescendants TO teabar_manager;

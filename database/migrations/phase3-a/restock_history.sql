CREATE OR ALTER VIEW teabar_api.vw_RestockHistory AS
SELECT a.audit_id, a.changed_at, a.ingredient_id, i.ingredient_name, i.unit,
       a.stock_before, a.stock_delta, a.stock_after, a.employee_id, e.name AS employee_name,
       a.actor_login, a.reason, a.operation
FROM dbo.StockAudit AS a
LEFT JOIN dbo.Ingredient AS i ON i.ingredient_id = a.ingredient_id
LEFT JOIN dbo.Employee AS e ON e.employee_id = a.employee_id
WHERE a.stock_delta > 0 AND a.operation IN (N'补库', N'调整');
GO
GRANT SELECT ON OBJECT::teabar_api.vw_RestockHistory TO teabar_manager;

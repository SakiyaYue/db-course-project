SELECT ingredient_id, stock FROM dbo.Ingredient WHERE ingredient_id IN ('C3TP', 'C3TQ') ORDER BY ingredient_id;
SELECT order_id, status, stock_state FROM dbo.SalesOrder WHERE order_id LIKE 'C3T%' ORDER BY order_id;
SELECT r.restock_id, r.status, r.received_at, i.ingredient_id, i.quantity
FROM dbo.RestockOrder AS r LEFT JOIN dbo.RestockItem AS i ON i.restock_id = r.restock_id
WHERE r.restock_id = 'C3TR' ORDER BY i.ingredient_id;
SELECT ingredient_id, stock_before, stock_after, stock_delta, operation, reference_id, actor_user
FROM dbo.StockAudit WHERE ingredient_id IN ('C3TP', 'C3TQ')
  AND operation <> N'原料初始化'
ORDER BY audit_id;

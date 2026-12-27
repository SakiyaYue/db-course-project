IF DB_NAME()<>N'TeabarDB_Phase4_Test' THROW 53100,N'实验库不匹配',1;
DECLARE @day date='20261227', @run bigint;
SELECT TOP(1) @run=r.run_id FROM dbo.prediction_run r
WHERE r.status='SUCCESS' AND r.prediction_date=@day
 AND (SELECT COUNT(*) FROM dbo.prediction_result WHERE run_id=r.run_id)=4
 AND (SELECT COUNT(*) FROM dbo.restock_suggestion WHERE run_id=r.run_id)=9
 AND (SELECT COUNT(*) FROM dbo.prediction_ingredient_usage WHERE run_id=r.run_id)=36
ORDER BY r.finished_at DESC,r.run_id DESC;
IF @run IS NULL THROW 53101,N'无完整成功批次',1;
IF EXISTS (
 SELECT 1 FROM dbo.restock_suggestion s JOIN dbo.Ingredient g ON g.ingredient_id=s.ingredient_id
 CROSS APPLY (SELECT SUM(u.usage_qty) qty FROM dbo.prediction_ingredient_usage u
              WHERE u.run_id=s.run_id AND u.ingredient_id=s.ingredient_id) x
 WHERE s.run_id=@run AND (s.predicted_usage<>CASE WHEN g.unit=N'个' THEN CAST(CEILING(x.qty) AS decimal(18,2))
        ELSE CAST(CEILING(CAST(x.qty AS decimal(24,8))*100)/100.0 AS decimal(18,2)) END
 OR s.suggested_qty<>CASE WHEN s.current_stock>=s.predicted_usage+s.safety_stock THEN 0
        ELSE s.predicted_usage+s.safety_stock-s.current_stock END)
) THROW 53102,N'原料汇总或建议不一致',1;
SELECT * FROM dbo.prediction_run WHERE run_id=@run;
SELECT * FROM dbo.prediction_result WHERE run_id=@run ORDER BY product_id;
SELECT s.*,g.ingredient_name,g.unit,g.stock AS live_stock
FROM dbo.restock_suggestion s JOIN dbo.Ingredient g ON g.ingredient_id=s.ingredient_id
WHERE s.run_id=@run ORDER BY s.ingredient_id;

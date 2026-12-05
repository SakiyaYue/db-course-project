-- Run after fixture_setup.sql, on the B or A/B test database.
IF DB_NAME() NOT IN (N'TeabarDB_Phase3_B_Test', N'TeabarDB_Phase3_AB_Test')
    THROW 52960, N'只能在 B 或 A/B 专用测试库执行验收。', 1;
GO
SET NOCOUNT ON;
BEGIN TRANSACTION;
IF (SELECT COUNT(*) FROM dbo.StockAudit
    WHERE ingredient_id IN ('B3TP', 'B3TQ') AND operation = N'原料初始化'
      AND stock_before = 0 AND original_login = ORIGINAL_LOGIN() AND actor_user = USER_NAME()) <> 2
    THROW 52961, N'新增原料没有逐行审计。', 1;

UPDATE dbo.Ingredient SET stock = stock + 1 WHERE ingredient_id = 'B3TP';
UPDATE dbo.Ingredient SET stock = stock - 2 WHERE ingredient_id IN ('B3TP', 'B3TQ');
UPDATE dbo.Ingredient SET ingredient_name = N'只改名称' WHERE ingredient_id = 'B3TP';
INSERT dbo.Ingredient(ingredient_id, ingredient_name, unit, stock)
VALUES ('B3TA', N'单行审计临时原料', N'个', 3);
DELETE dbo.Ingredient WHERE ingredient_id = 'B3TA';
IF (SELECT COUNT(*) FROM dbo.StockAudit WHERE ingredient_id = 'B3TA' AND
      ((operation = N'原料初始化' AND stock_before = 0 AND stock_after = 3)
       OR (operation = N'原料移除' AND stock_before = 3 AND stock_after = 0))) <> 2
    THROW 52961, N'单行新增或删除原料的审计不一致。', 1;

IF (SELECT COUNT(*) FROM dbo.StockAudit
    WHERE ingredient_id IN ('B3TP', 'B3TQ') AND operation = N'库存变更') <> 3
    OR NOT EXISTS (SELECT 1 FROM dbo.StockAudit
                   WHERE ingredient_id = 'B3TP' AND stock_before = 10 AND stock_after = 11 AND stock_delta = 1)
    OR NOT EXISTS (SELECT 1 FROM dbo.StockAudit
                   WHERE ingredient_id = 'B3TP' AND stock_before = 11 AND stock_after = 9 AND stock_delta = -2)
    OR NOT EXISTS (SELECT 1 FROM dbo.StockAudit
                   WHERE ingredient_id = 'B3TQ' AND stock_before = 8 AND stock_after = 6 AND stock_delta = -2)
    THROW 52961, N'单行和批量库存审计不一致。', 1;
SELECT ingredient_id, stock_before, stock_after, stock_delta, operation, actor_user, employee_id
FROM dbo.StockAudit WHERE ingredient_id IN ('B3TP', 'B3TQ') ORDER BY audit_id;
ROLLBACK TRANSACTION;
SELECT 'audit.single-and-batch' AS test_case, 'PASS' AS outcome;
GO
SET NOCOUNT ON;
BEGIN TRANSACTION;
BEGIN TRY
    EXECUTE AS USER = N'web_manager';
    EXEC teabar_api.usp_AdjustStock 'B3TP', N'补库', 1;
    REVERT;
END TRY
BEGIN CATCH
    IF USER_NAME() = N'web_manager' REVERT;
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
DECLARE @operation NVARCHAR(20) = IIF(DB_NAME() = N'TeabarDB_Phase3_AB_Test', N'补库', N'库存变更');
IF NOT EXISTS (SELECT 1 FROM dbo.StockAudit WHERE ingredient_id = 'B3TP' AND stock_before = 10
               AND stock_after = 11 AND operation = @operation AND actor_user = N'web_manager'
               AND employee_id IS NULL)
    THROW 52961, N'现有手工库存入口没有生成可识别角色的默认审计。', 1;
ROLLBACK TRANSACTION;
SELECT 'audit.phase2-adjustment-compatibility' AS test_case, 'PASS' AS outcome;
GO
SET NOCOUNT ON;
BEGIN TRANSACTION;
DECLARE @outer BIGINT, @inner BIGINT;
EXEC teabar_api.usp_BeginStockAudit N'库存调整', @outer OUTPUT, NULL, 'E001', N'盘点';
EXEC teabar_api.usp_BeginStockAudit N'订单扣减', @inner OUTPUT, 'B3TO', 'E001';
UPDATE dbo.Ingredient SET stock = stock - IIF(ingredient_id = 'B3TP', 2, 1)
WHERE ingredient_id IN ('B3TP', 'B3TQ');
EXEC teabar_api.usp_EndStockAudit @inner;

DECLARE @points INT = (SELECT points FROM dbo.Member WHERE member_id = 'M001');
UPDATE dbo.SalesOrder SET status = N'已完成', stock_state = N'已扣减' WHERE order_id = 'B3TO';
UPDATE dbo.Member SET points = points + 30 WHERE member_id = 'M001';
UPDATE dbo.SalesOrder SET status = N'已完成' WHERE order_id = 'B3TOOLD';
IF (SELECT stock FROM dbo.Ingredient WHERE ingredient_id = 'B3TP') <> 8
   OR (SELECT stock FROM dbo.Ingredient WHERE ingredient_id = 'B3TQ') <> 7
   OR (SELECT points FROM dbo.Member WHERE member_id = 'M001') <> @points + 30
   OR (SELECT COUNT(*) FROM dbo.StockAudit
       WHERE reference_id = 'B3TO' AND operation = N'订单扣减' AND employee_id = 'E001') <> 2
   OR EXISTS (SELECT 1 FROM dbo.StockAudit WHERE reference_id = 'B3TOOLD')
    THROW 52961, N'订单对接测试的 P/Q、积分或审计不符合预期。', 1;

UPDATE dbo.Ingredient SET stock = stock + 1 WHERE ingredient_id = 'B3TP';
EXEC teabar_api.usp_EndStockAudit @outer;
IF NOT EXISTS (SELECT 1 FROM dbo.StockAudit WHERE ingredient_id = 'B3TP'
               AND operation = N'库存调整' AND reason = N'盘点' AND employee_id = 'E001')
   OR EXISTS (SELECT 1 FROM dbo.StockAuditContext WHERE session_id = @@SPID)
    THROW 52961, N'嵌套审计上下文没有恢复。', 1;
SELECT 'order.contract-state-and-legacy' AS test_case, 'PASS' AS outcome,
       8 AS P_after_completion, 7 AS Q_after_completion, 30 AS points_delta;
ROLLBACK TRANSACTION;
GO
SET NOCOUNT ON;
BEGIN TRANSACTION;
DECLARE @scope BIGINT;
EXEC teabar_api.usp_BeginStockAudit N'订单扣减', @scope OUTPUT, 'B3TO0';
UPDATE dbo.Ingredient SET stock = stock - 10 WHERE ingredient_id = 'B3TP';
UPDATE dbo.SalesOrder SET status = N'已完成', stock_state = N'已扣减' WHERE order_id = 'B3TO0';
EXEC teabar_api.usp_EndStockAudit @scope;
IF (SELECT stock FROM dbo.Ingredient WHERE ingredient_id = 'B3TP') <> 0
   OR (SELECT status FROM dbo.SalesOrder WHERE order_id = 'B3TO0') <> N'已完成'
    THROW 52961, N'恰好扣至零的合法订单没有完成。', 1;
SELECT 'order.zero-balance' AS test_case, 'PASS' AS outcome, 0 AS P_after_completion;

BEGIN TRY
    UPDATE dbo.SalesOrder SET status = N'已完成' WHERE order_id = 'B3TO0';
    THROW 52961, N'重复完成没有被拒绝。', 1;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    IF ERROR_NUMBER() <> 52952 THROW;
END CATCH;
SELECT 'order.repeat-rejected' AS test_case, 'PASS' AS outcome;
GO
SET NOCOUNT ON;
BEGIN TRANSACTION;
BEGIN TRY
    DECLARE @scope BIGINT;
    EXEC teabar_api.usp_BeginStockAudit N'订单扣减', @scope OUTPUT, 'B3TO';
    UPDATE dbo.Ingredient SET stock = stock - IIF(ingredient_id = 'B3TP', 2, 1)
    WHERE ingredient_id IN ('B3TP', 'B3TQ');
    UPDATE dbo.SalesOrder SET status = N'已完成', stock_state = N'已扣减'
    WHERE order_id IN ('B3TO', 'B3TOBAD');
    THROW 52961, N'批量完成中的无明细订单没有被拒绝。', 1;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    IF ERROR_NUMBER() <> 52953 THROW;
END CATCH;
IF (SELECT stock FROM dbo.Ingredient WHERE ingredient_id = 'B3TP') <> 10
   OR (SELECT stock FROM dbo.Ingredient WHERE ingredient_id = 'B3TQ') <> 8
   OR (SELECT COUNT(*) FROM dbo.SalesOrder WHERE order_id IN ('B3TO', 'B3TOBAD') AND status = N'待取餐') <> 2
   OR EXISTS (SELECT 1 FROM dbo.StockAudit WHERE reference_id = 'B3TO')
   OR EXISTS (SELECT 1 FROM dbo.StockAuditContext WHERE session_id = @@SPID)
    THROW 52961, N'订单失败后部分库存、状态或审计没有回滚。', 1;
SELECT 'order.batch-rejection-and-rollback' AS test_case, 'PASS' AS outcome, 10 AS P, 8 AS Q;
GO
SET NOCOUNT ON;
BEGIN TRY
    INSERT dbo.SalesOrder(order_id, member_id, total_amount, status, stock_state)
    VALUES ('B3TDIRECT', 'M001', 1, N'已完成', N'已扣减');
    THROW 52961, N'允许直接创建已完成订单。', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 52952 THROW;
END CATCH;
BEGIN TRY
    UPDATE dbo.SalesOrder SET status = N'已完成' WHERE order_id = 'B3TO';
    THROW 52961, N'未扣减库存仍允许完成。', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 52953 THROW;
END CATCH;
SELECT 'order.direct-and-unprocessed-rejected' AS test_case, 'PASS' AS outcome;
GO
SET NOCOUNT ON;
BEGIN TRANSACTION;
BEGIN TRY
    UPDATE dbo.SalesOrder SET total_amount = 29, status = N'已完成', stock_state = N'已扣减' WHERE order_id = 'B3TO';
    THROW 52961, N'明细合计与订单总额不符仍允许完成。', 1;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    IF ERROR_NUMBER() <> 52953 THROW;
END CATCH;
BEGIN TRANSACTION;
BEGIN TRY
    DELETE FROM dbo.OrderItemIngredient WHERE item_id = 'B3TIOP';
    UPDATE dbo.SalesOrder SET status = N'已完成', stock_state = N'已扣减' WHERE order_id = 'B3TO';
    THROW 52961, N'逐明细消耗快照不全仍允许完成。', 1;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    IF ERROR_NUMBER() <> 52953 THROW;
END CATCH;
SELECT 'order.wrong-total-and-missing-snapshot' AS test_case, 'PASS' AS outcome;
GO
SET NOCOUNT ON;
BEGIN TRY
    EXECUTE AS USER = N'web_manager';
    EXEC(N'INSERT dbo.StockAuditContext(session_id, operation) VALUES (@@SPID, N''订单扣减'');');
    REVERT;
    THROW 52961, N'店长可以直接伪造库存审计上下文。', 1;
END TRY
BEGIN CATCH
    IF USER_NAME() = N'web_manager' REVERT;
    IF ERROR_NUMBER() <> 229 THROW;
END CATCH;
BEGIN TRY
    EXECUTE AS USER = N'web_manager';
    EXEC teabar_api.usp_BeginStockAudit @operation = N'订单扣减', @context_id = NULL, @reference_id = 'B3TO';
    REVERT;
    THROW 52961, N'店长可以直接建立内部库存审计上下文。', 1;
END TRY
BEGIN CATCH
    IF USER_NAME() = N'web_manager' REVERT;
    IF ERROR_NUMBER() <> 229 THROW;
END CATCH;
SELECT 'audit.context-permissions' AS test_case, 'PASS' AS outcome;
GO
SET NOCOUNT ON;
BEGIN TRANSACTION;
BEGIN TRY
    DECLARE @scope BIGINT;
    EXEC teabar_api.usp_BeginStockAudit N'库存调整', @scope OUTPUT, NULL, 'B3TNOEMP';
    THROW 52961, N'不存在的员工可以被写入审计上下文。', 1;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    IF ERROR_NUMBER() <> 52951 THROW;
END CATCH;
SELECT 'audit.invalid-employee' AS test_case, 'PASS' AS outcome;

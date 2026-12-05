-- Run through sqlcmd -b -I -f 65001 -d TeabarDB_Phase2_Test -i database/regression/phase3-a.sql
-- The outer transaction is also the reset. Role switches apply to business calls.
SET NOCOUNT ON;
SET XACT_ABORT OFF;
IF DB_NAME() NOT IN ('TeabarDB_Phase2_Test','TeabarDB_Phase2_Verify') THROW 52980,N'仅限验收库',1;
BEGIN TRANSACTION;
BEGIN TRY
    INSERT dbo.Ingredient(ingredient_id,ingredient_name,unit,stock) VALUES('P',N'测试杯P',N'个',10),('Q',N'测试杯Q',N'个',8);
    INSERT dbo.Product(product_id,product_name,base_price,status) VALUES('AP',N'P饮品',12,N'在售'),('AQ',N'Q饮品',12,N'在售');
    INSERT dbo.Recipe(product_id,ingredient_id,base_amount) VALUES('AP','P',1),('AQ','Q',1);
    INSERT dbo.ProductSpecification(product_id,spec_id,status) VALUES('AP','S007',N'可用'),('AQ','S007',N'可用');
    DECLARE @lines teabar_api.OrderLines,@specs teabar_api.OrderSpecs,@extras teabar_api.OrderAddOns;
    INSERT @lines(item_id,product_id,quantity) VALUES('AX','AP',1),('AY','AP',1),('AZ','AQ',1);
    INSERT @specs(item_id,spec_id) VALUES('AX','S007'),('AY','S007'),('AZ','S007');
    EXECUTE AS USER='web_guest_a';
    EXEC teabar_api.usp_PlacePaidOrder 'APQ',@lines,@specs,@extras,1;
    REVERT;
    IF (SELECT stock FROM dbo.Ingredient WHERE ingredient_id='P')<>10 OR (SELECT stock FROM dbo.Ingredient WHERE ingredient_id='Q')<>8
        THROW 52981,N'付款时库存变化',1;
    IF EXISTS (SELECT 1 FROM dbo.OrderItem WHERE order_id='APQ' AND reduction_share<>IIF(item_id='AZ',1.66,1.67))
       OR (SELECT total_amount FROM dbo.SalesOrder WHERE order_id='APQ')<>31
        THROW 52981,N'优惠分摊不符',1;
    UPDATE dbo.SalesOrder SET order_time='2040-01-07' WHERE order_id='APQ';
    EXECUTE AS USER='web_manager';
    EXEC teabar_api.usp_AdvanceOrder 'APQ',N'制作中';
    EXEC teabar_api.usp_AdvanceOrder 'APQ',N'待取餐';
    EXEC teabar_api.usp_AdvanceOrder 'APQ',N'已完成';
    EXEC teabar_api.usp_SalesStats '20400107','20400108';
    REVERT;
    IF (SELECT stock FROM dbo.Ingredient WHERE ingredient_id='P')<>8 OR (SELECT stock FROM dbo.Ingredient WHERE ingredient_id='Q')<>7
       OR (SELECT COUNT(*) FROM dbo.StockAudit WHERE reference_id='APQ' AND actor_login='web_manager')<>2
        THROW 52981,N'完成库存或审计不符',1;
    IF (SELECT COUNT(*) FROM teabar_api.fn_SalesSummary('20400107','20400107') WHERE order_count=1)<>2
        THROW 52981,N'多商品销售汇总不符',1;
    IF teabar_api.fn_ReorderQty('P',10.1)<>3 OR teabar_api.fn_ReorderQty('P',8)<>0
        THROW 52981,N'计件补货建议不符',1;
    IF EXISTS(SELECT 1 FROM teabar_api.fn_LineDiscount(12,1,1.2))
       OR EXISTS(SELECT 1 FROM teabar_api.fn_LineDiscount(-1,0,1))
       OR EXISTS(SELECT 1 FROM teabar_api.fn_LineDiscount(12,2,1))
       OR teabar_api.fn_OrderReduction(-1) IS NOT NULL THROW 52981,N'非法折扣输入',1;
    -- Use a savepoint so the exact-depletion experiment leaves the fixture intact.
    SAVE TRANSACTION exact_depletion;
    UPDATE dbo.Ingredient SET stock=2 WHERE ingredient_id='P';
    UPDATE dbo.SalesOrder SET status=N'待取餐', stock_state=N'待扣减' WHERE order_id='APQ';
    EXECUTE AS USER='web_clerk';
    EXEC teabar_api.usp_AdvanceOrder 'APQ',N'已完成';
    REVERT;
    IF (SELECT stock FROM dbo.Ingredient WHERE ingredient_id='P')<>0 THROW 52981,N'扣至零错误',1;
    ROLLBACK TRANSACTION exact_depletion;
    SAVE TRANSACTION legacy_completed;
    UPDATE dbo.SalesOrder SET status=N'待取餐' WHERE order_id='APQ';
    EXECUTE AS USER='web_manager';
    EXEC teabar_api.usp_AdvanceOrder 'APQ',N'已完成';
    REVERT;
    IF (SELECT stock FROM dbo.Ingredient WHERE ingredient_id='P')<>8 OR (SELECT stock FROM dbo.Ingredient WHERE ingredient_id='Q')<>7
        THROW 52981,N'已扣减旧单重复扣库',1;
    ROLLBACK TRANSACTION legacy_completed;
    -- Forecast fixture uses a completed line with a historical demand of 210 pieces.
    UPDATE dbo.OrderItemIngredient SET amount=209 WHERE item_id='AX' AND ingredient_id='P';
    UPDATE dbo.Ingredient SET stock=80 WHERE ingredient_id='P';
    IF teabar_api.fn_ForecastReorderQty('P','20400108',15)<>25 THROW 52981,N'预测补货量错误',1;
    EXECUTE AS USER='web_clerk';
    EXEC teabar_api.usp_AdjustIngredientStock 'P',-3,N'杯子破损','E002';
    BEGIN TRY
        EXEC teabar_api.usp_AdjustIngredientStock 'P',-101,N'盘亏','E002';
        THROW 52981,N'库存透支未拒绝',1;
    END TRY
    BEGIN CATCH
        IF ERROR_NUMBER()<>52016 THROW;
    END CATCH;
    EXEC teabar_api.usp_AdjustStock 'P',N'盘点',0,'E002',N'实盘为零';
    REVERT;
    IF (SELECT stock FROM dbo.Ingredient WHERE ingredient_id='P')<>0 THROW 52981,N'盘点至零错误',1;
    IF (SELECT COUNT(*) FROM dbo.StockAudit WHERE ingredient_id='P' AND employee_id='E002' AND actor_login='web_clerk')<>2
        THROW 52981,N'库存调整审计不符',1;
    -- Reconstruct a legacy queued receipt with its debit already posted.
    UPDATE dbo.SalesOrder SET status=N'排队中',stock_state=N'已扣减' WHERE order_id='APQ';
    EXECUTE AS USER='web_manager';
    EXEC teabar_api.usp_RefundOrder 'APQ';
    REVERT;
    IF (SELECT stock FROM dbo.Ingredient WHERE ingredient_id='P')<>210
       OR (SELECT stock_state FROM dbo.SalesOrder WHERE order_id='APQ')<>N'已返库'
        THROW 52981,N'旧单未按快照返还库存',1;
    ROLLBACK;
    PRINT N'PASS P/Q payment 10,8; completion 8,7; reduction 1.67/1.67/1.66; paid 31.00; forecast 25; legacy refund. Fixtures rolled back.';
END TRY
BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK;
    THROW;
END CATCH;

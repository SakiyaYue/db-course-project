-- Install after B's schema and A's stock_state migration.
-- Keep these context procedures private to the ownership chain.
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
IF COL_LENGTH(N'dbo.SalesOrder', N'stock_state') IS NULL
    THROW 52950, N'安装 B 的触发器前需要 A 的 SalesOrder.stock_state。', 1;
GO
CREATE OR ALTER PROCEDURE teabar_api.usp_BeginStockAudit
    @operation NVARCHAR(20),
    @context_id BIGINT OUTPUT,
    @reference_id VARCHAR(10) = NULL,
    @employee_id VARCHAR(10) = NULL,
    @reason NVARCHAR(200) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF XACT_STATE() <> 1
        THROW 52951, N'库存审计上下文要求可写的业务事务。', 1;
    IF @operation IS NULL OR @operation NOT IN (N'订单扣减', N'订单退款', N'库存调整', N'补货入库')
        THROW 52951, N'库存审计操作类型无效。', 1;
    IF @operation IN (N'订单扣减', N'订单退款', N'补货入库')
       AND NULLIF(LTRIM(RTRIM(@reference_id)), '') IS NULL
        THROW 52951, N'此库存操作必须提供关联单号。', 1;
    IF @employee_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM dbo.Employee WITH (HOLDLOCK) WHERE employee_id = @employee_id AND status = N'在职'
    )
        THROW 52951, N'操作员工必须存在且在职。', 1;

    INSERT dbo.StockAuditContext(session_id, transaction_id, operation, reference_id, employee_id, reason)
    VALUES (@@SPID, CURRENT_TRANSACTION_ID(), @operation, @reference_id, @employee_id, @reason);
    SET @context_id = CONVERT(BIGINT, SCOPE_IDENTITY());
END;
GO
CREATE OR ALTER PROCEDURE teabar_api.usp_EndStockAudit @context_id BIGINT
AS
BEGIN
    SET NOCOUNT ON;
    DELETE dbo.StockAuditContext
    WHERE session_id = @@SPID AND transaction_id = CURRENT_TRANSACTION_ID() AND context_id = @context_id;
    IF @@ROWCOUNT <> 1
        THROW 52951, N'当前会话的库存审计上下文不存在。', 1;
END;
GO
CREATE OR ALTER TRIGGER dbo.trg_Ingredient_StockAudit
ON dbo.Ingredient
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @operation NVARCHAR(20), @reference_id VARCHAR(10), @employee_id VARCHAR(10), @reason NVARCHAR(200);
    SELECT TOP (1) @operation = operation, @reference_id = reference_id,
                   @employee_id = employee_id, @reason = reason
    FROM dbo.StockAuditContext
    WHERE session_id = @@SPID AND transaction_id = CURRENT_TRANSACTION_ID()
    ORDER BY context_id DESC;

    -- A already scopes these keys around its stock UPDATE and restores them on exit.
    IF @operation IS NULL AND EXISTS (SELECT 1 FROM inserted) AND EXISTS (SELECT 1 FROM deleted)
    BEGIN
        DECLARE @a_operation NVARCHAR(32) = TRY_CONVERT(NVARCHAR(32), SESSION_CONTEXT(N'stock_operation'));
        IF @a_operation IN (N'订单完成', N'订单退款', N'补库', N'盘点', N'调整')
            SELECT @operation = CASE WHEN @a_operation = N'订单完成' THEN N'订单扣减' ELSE @a_operation END,
                   @reference_id = TRY_CONVERT(VARCHAR(10), SESSION_CONTEXT(N'stock_reference')),
                   @employee_id = TRY_CONVERT(VARCHAR(10), SESSION_CONTEXT(N'stock_employee')),
                   @reason = TRY_CONVERT(NVARCHAR(200), SESSION_CONTEXT(N'stock_reason'));
    END;

    INSERT dbo.StockAudit(ingredient_id, stock_before, stock_after, changed_at, operation,
                          reference_id, employee_id, actor_login, actor_user, original_login, reason)
    SELECT COALESCE(i.ingredient_id, d.ingredient_id), COALESCE(d.stock, 0), COALESCE(i.stock, 0),
           SYSDATETIME(), CASE WHEN d.ingredient_id IS NULL THEN N'原料初始化'
                               WHEN i.ingredient_id IS NULL THEN N'原料移除'
                               ELSE COALESCE(@operation, N'库存变更') END,
           @reference_id, @employee_id, USER_NAME(), USER_NAME(), ORIGINAL_LOGIN(), @reason
    FROM inserted AS i
    FULL JOIN deleted AS d ON d.ingredient_id = i.ingredient_id
    WHERE d.ingredient_id IS NULL OR i.ingredient_id IS NULL OR i.stock <> d.stock;
END;
GO
CREATE OR ALTER TRIGGER dbo.trg_SalesOrder_Completion
ON dbo.SalesOrder
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT UPDATE(status)
        RETURN;

    IF EXISTS (
        SELECT 1
        FROM inserted AS i
        LEFT JOIN deleted AS d ON d.order_id = i.order_id
        WHERE d.status = N'已完成'
           OR (i.status = N'已完成' AND (d.status IS NULL OR d.status <> N'待取餐'))
    )
        THROW 52952, N'只允许待取餐订单完成一次，不能直接创建已完成订单。', 1;

    IF EXISTS (
        SELECT 1
        FROM inserted AS i
        OUTER APPLY (
            SELECT COUNT_BIG(*) AS line_count, SUM(d.paid_amount) AS amount
            FROM teabar_api.vw_OrderLineSettlement AS d WHERE d.order_id = i.order_id
        ) AS totals
        WHERE i.status = N'已完成'
          AND (i.stock_state IS NULL OR i.stock_state <> N'已扣减' OR totals.line_count = 0
               OR totals.amount <> i.total_amount
               OR EXISTS (
                   SELECT 1
                   FROM dbo.OrderItem AS d
                   LEFT JOIN dbo.Product AS p ON p.product_id = d.product_id
                   WHERE d.order_id = i.order_id
                     AND (p.product_id IS NULL OR d.quantity <= 0 OR NOT EXISTS (
                         SELECT 1 FROM dbo.OrderItemIngredient AS s
                         WHERE s.item_id = d.item_id AND s.amount > 0
                     ))
               ))
    )
        THROW 52953, N'完成订单必须已有合法明细、金额、正用量快照和已扣减库存标记。', 1;
END;

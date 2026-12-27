-- 生成器在提交事务前、导出前各调用一次。也可在 SSMS 单独核验。
IF DB_NAME()<>N'TeabarDB_Phase4_Test' THROW 53000,N'目标库错误',1;
IF (SELECT COUNT(*) FROM dbo.Calendar)<>90
 OR (SELECT MIN(sales_date) FROM dbo.Calendar)<>'20260928'
 OR (SELECT MAX(sales_date) FROM dbo.Calendar)<>'20261226'
 OR (SELECT COUNT(*) FROM dbo.Product WHERE status=N'在售')<>4
 OR (SELECT COUNT(*) FROM dbo.Calendar WHERE paused_product IS NOT NULL)<>2
 THROW 53002,N'日历、商品或停售事件数量异常',1;
IF EXISTS (
    SELECT sales_date,orders_generated FROM dbo.Calendar
    EXCEPT SELECT CAST(order_time AS date),COUNT(*) FROM dbo.SalesOrder GROUP BY CAST(order_time AS date)
) OR EXISTS (
    SELECT 1 FROM dbo.SalesOrder o LEFT JOIN dbo.Calendar c ON c.sales_date=CAST(o.order_time AS date)
    WHERE c.sales_date IS NULL OR o.status NOT IN(N'已完成',N'已取消')
    OR (o.status=N'已完成' AND o.stock_state<>N'已扣减')
    OR (o.status=N'已取消' AND o.stock_state<>N'无需扣减')
) OR EXISTS (
    SELECT 1 FROM dbo.SalesOrder o JOIN dbo.OrderItem i ON i.order_id=o.order_id
    JOIN dbo.Calendar c ON c.sales_date=CAST(o.order_time AS date) AND c.paused_product=i.product_id
) THROW 53003,N'订单日期、数量、状态或停售商品异常',1;

DECLARE @bad bigint;
SELECT @bad=COUNT_BIG(*) FROM dbo.SalesOrder o LEFT JOIN (
        SELECT order_id,SUM(paid_amount) AS paid,SUM(reduction_share) AS reduction,
               SUM(sub_amount) AS original,SUM(quantity) AS qty
        FROM dbo.OrderItem GROUP BY order_id
    ) x ON x.order_id=o.order_id
    WHERE x.paid IS NULL OR x.paid<>o.total_amount OR x.reduction<>o.order_reduction
       OR x.original<>o.original_amount OR x.qty NOT BETWEEN 1 AND 4
       OR o.order_reduction<>IIF(x.paid+x.reduction>=35,5,0);
IF @bad>0 THROW 53004,N'订单明细、金额或优惠分摊异常',1;
SELECT @bad=COUNT_BIG(*) FROM dbo.OrderItem i JOIN dbo.SalesOrder o ON o.order_id=i.order_id
    LEFT JOIN (SELECT item_id,COUNT(*) AS n,SUM(price_delta_snapshot) AS delta FROM dbo.ItemSpec GROUP BY item_id) s
        ON s.item_id=i.item_id
    LEFT JOIN (SELECT item_id,SUM(price_snapshot) AS extra FROM dbo.ItemAddOn GROUP BY item_id) a
        ON a.item_id=i.item_id
    WHERE ISNULL(s.n,0)<>3 OR i.unit_price<>i.base_price_snapshot+s.delta+ISNULL(a.extra,0)
       OR i.paid_amount<0 OR i.discount_rate<>IIF(o.member_id IS NULL,1.00,0.90)
       OR i.product_discount<>i.sub_amount-ROUND(i.sub_amount*i.discount_rate,2)
       OR NOT EXISTS(SELECT 1 FROM dbo.OrderItemIngredient x WHERE x.item_id=i.item_id);
IF @bad>0 THROW 53005,N'规格、原料快照、单价或会员折扣异常',1;

IF (SELECT COUNT(*) FROM dbo.DailyStock)<>810 OR EXISTS (
    SELECT 1 FROM dbo.DailyStock d JOIN dbo.DailyStock prev ON prev.ingredient_id=d.ingredient_id
       AND prev.stock_date=DATEADD(day,-1,d.stock_date)
    WHERE d.opening_stock<>prev.closing_stock
) OR EXISTS (
    SELECT 1 FROM dbo.Ingredient g JOIN dbo.DailyStock d ON d.ingredient_id=g.ingredient_id
    WHERE d.stock_date='20261226' AND g.stock<>d.closing_stock
) OR EXISTS (
    SELECT 1 FROM dbo.DailyStock d FULL OUTER JOIN (
        SELECT CAST(o.order_time AS date) AS dt,x.ingredient_id,SUM(x.amount) AS used
        FROM dbo.SalesOrder o JOIN dbo.OrderItem i ON o.order_id=i.order_id
        JOIN dbo.OrderItemIngredient x ON x.item_id=i.item_id WHERE o.status=N'已完成'
        GROUP BY CAST(o.order_time AS date),x.ingredient_id
    ) u ON d.stock_date=u.dt AND d.ingredient_id=u.ingredient_id
    WHERE d.consumed IS NULL OR d.consumed<>ISNULL(u.used,0)
) THROW 53006,N'库存日期衔接、原料消耗或最终结余异常',1;

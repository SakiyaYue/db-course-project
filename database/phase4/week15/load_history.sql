-- 批量导入历史快照。调用方在新库的同一事务中生成 #Orders、#Items、#Calendar。
IF DB_NAME()<>N'TeabarDB_Phase4_Test' OR @@TRANCOUNT=0
    THROW 53000,N'仅在第 4 阶段新库的生成事务中执行',1;
INSERT dbo.Calendar SELECT * FROM #Calendar;

-- 规格、加料单独计价，沿用阶段三 A 的会员折扣函数与满减函数。
SELECT i.iid,i.oid,i.pid,i.qty,p.product_name,p.base_price,v.unit_price,
       d.discount_rate,d.product_discount,CONVERT(bigint,d.discounted_amount*100) AS cents
INTO #Price
FROM #Items i JOIN #Orders o ON o.oid=i.oid JOIN dbo.Product p ON p.product_id=i.pid
LEFT JOIN dbo.AddOn a ON a.addon_id=i.extra
CROSS APPLY (
    SELECT CONVERT(decimal(10,2),p.base_price+COALESCE(a.price,0)+SUM(s.price_delta)) AS unit_price
    FROM dbo.ProductSpecification s
    WHERE s.product_id=i.pid AND s.spec_id IN (i.sugar,i.ice,i.cup) AND s.status=N'可用'
    HAVING COUNT(*)=3
) v
CROSS APPLY teabar_api.fn_LineDiscount(v.unit_price*i.qty,IIF(o.member_id IS NULL,0,1),1) d
WHERE p.status=N'在售' AND (i.extra IS NULL OR a.status=N'可用');
IF (SELECT COUNT(*) FROM #Price)<>(SELECT COUNT(*) FROM #Items)
    THROW 53001,N'存在无效的商品、规格、加料或价格',1;

SELECT oid, SUM(cents) AS subtotal, SUM(product_discount) AS discount,
       CONVERT(bigint,teabar_api.fn_OrderReduction(SUM(cents)/100.0)*100) AS reduction
INTO #Bill FROM #Price GROUP BY oid;

INSERT dbo.SalesOrder(order_id,order_time,member_id,guest_id,status,total_amount,
                      order_reduction,total_discount,stock_state)
SELECT o.oid,o.stamp,o.member_id,o.guest_id,o.status,(b.subtotal-b.reduction)/100.0,
       b.reduction/100.0,b.discount+b.reduction/100.0,
       IIF(o.status=N'已完成',N'已扣减',N'无需扣减')
FROM #Orders o JOIN #Bill b ON b.oid=o.oid;

-- 满减以分为单位按折后金额占比分摊，余数大者优先，同余数按明细号。
WITH Parts AS (
    SELECT p.*,b.reduction,p.cents*b.reduction/b.subtotal AS whole,
           p.cents*b.reduction%b.subtotal AS rem
    FROM #Price p JOIN #Bill b ON b.oid=p.oid
), Ranked AS (
    SELECT *,ROW_NUMBER() OVER(PARTITION BY oid ORDER BY rem DESC,iid) AS seq,
           reduction-SUM(whole) OVER(PARTITION BY oid) AS extra
    FROM Parts
)
INSERT dbo.OrderItem(item_id,order_id,product_id,product_name_snapshot,quantity,base_price_snapshot,
                     unit_price,discount_rate,product_discount,reduction_share)
SELECT iid,oid,pid,product_name,qty,base_price,unit_price,discount_rate,product_discount,
       (whole+IIF(seq<=extra,1,0))/100.0 FROM Ranked;

INSERT dbo.ItemSpec(item_id,spec_type,spec_id,spec_name_snapshot,price_delta_snapshot)
SELECT i.iid,s.spec_type,s.spec_id,s.spec_name,ps.price_delta
FROM #Items i JOIN dbo.ProductSpecification ps ON ps.product_id=i.pid AND ps.spec_id IN(i.sugar,i.ice,i.cup)
JOIN dbo.Specification s ON s.spec_id=ps.spec_id;
INSERT dbo.ItemAddOn(item_id,addon_id,addon_name_snapshot,price_snapshot)
SELECT i.iid,a.addon_id,a.addon_name,a.price FROM #Items i JOIN dbo.AddOn a ON a.addon_id=i.extra;

-- 基础配方乘三个规格系数，加料独立追加，整行用量只乘一次杯数。
WITH Needs AS (
    SELECT i.iid,r.ingredient_id,
           CONVERT(decimal(20,6),r.base_amount*ISNULL(s.factor,1)*ISNULL(t.factor,1)
                   *ISNULL(c.factor,1)*i.qty) AS amount
    FROM #Items i JOIN dbo.Recipe r ON r.product_id=i.pid
    LEFT JOIN dbo.SpecificationIngredient s ON s.product_id=i.pid AND s.spec_id=i.sugar
        AND s.ingredient_id=r.ingredient_id
    LEFT JOIN dbo.SpecificationIngredient t ON t.product_id=i.pid AND t.spec_id=i.ice
        AND t.ingredient_id=r.ingredient_id
    LEFT JOIN dbo.SpecificationIngredient c ON c.product_id=i.pid AND c.spec_id=i.cup
        AND c.ingredient_id=r.ingredient_id
    UNION ALL
    SELECT i.iid,a.ingredient_id,a.extra_amount*i.qty FROM #Items i JOIN dbo.AddOn a ON a.addon_id=i.extra
)
INSERT dbo.OrderItemIngredient(item_id,ingredient_id,amount)
SELECT iid,ingredient_id,ROUND(SUM(amount),2) FROM Needs
GROUP BY iid,ingredient_id HAVING ROUND(SUM(amount),2)>0;

-- 取消发生在制作前。保留订单报价和需求快照，不扣库存、不累加积分。
UPDATE m SET points=points+x.earned
FROM dbo.Member m JOIN (
    SELECT member_id,SUM(CONVERT(int,FLOOR(total_amount))) AS earned
    FROM dbo.SalesOrder WHERE status=N'已完成' GROUP BY member_id
) x ON x.member_id=m.member_id;

-- 每天开店前补到固定备货量，约四个基准日用量。不能用未来实际销量反推备货。
WITH Targets AS (
    SELECT * FROM (VALUES ('I001',12000),('I002',20000),('I003',100000),
        ('I004',50000),('I005',20000),('I006',4000),('I007',65000),
        ('I008',10000),('I009',90000)) AS t(ingredient_id,goal)
), UsageByDay AS (
    SELECT CAST(o.order_time AS date) AS dt,x.ingredient_id,SUM(x.amount) AS amount
    FROM dbo.SalesOrder o JOIN dbo.OrderItem i ON i.order_id=o.order_id
    JOIN dbo.OrderItemIngredient x ON x.item_id=i.item_id
    WHERE o.status=N'已完成' GROUP BY CAST(o.order_time AS date),x.ingredient_id
), Daily AS (
    SELECT c.sales_date,t.ingredient_id,t.goal,COALESCE(u.amount,0) AS used
    FROM dbo.Calendar c CROSS JOIN Targets t LEFT JOIN UsageByDay u
        ON u.dt=c.sales_date AND u.ingredient_id=t.ingredient_id
), Ledger AS (
    SELECT *,LAG(used,1,0) OVER(PARTITION BY ingredient_id ORDER BY sales_date) AS refill FROM Daily
)
INSERT dbo.DailyStock(stock_date,ingredient_id,opening_stock,received,consumed,closing_stock)
SELECT sales_date,ingredient_id,goal-refill,refill,used,goal-used FROM Ledger;
UPDATE g SET stock=d.closing_stock FROM dbo.Ingredient g
JOIN dbo.DailyStock d ON d.ingredient_id=g.ingredient_id
WHERE d.stock_date=(SELECT MAX(sales_date) FROM dbo.Calendar);

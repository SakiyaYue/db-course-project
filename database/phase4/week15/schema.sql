-- 仅由生成器在新建的第 4 阶段实验库中执行。
IF DB_NAME()<>N'TeabarDB_Phase4_Test' THROW 53000,N'目标库错误',1;
ALTER TABLE dbo.SalesOrder ADD guest_id uniqueidentifier,
    order_reduction decimal(10,2) NOT NULL, total_discount decimal(10,2) NOT NULL,
    stock_state nvarchar(12) NOT NULL;
GO
ALTER TABLE dbo.SalesOrder ADD
    original_amount AS CONVERT(decimal(12,2),total_amount+total_discount) PERSISTED,
    CHECK ((member_id IS NULL AND guest_id IS NOT NULL) OR (member_id IS NOT NULL AND guest_id IS NULL)),
    CHECK (order_reduction>=0 AND total_discount>=order_reduction);
ALTER TABLE dbo.OrderItem ADD discount_rate decimal(6,5) NOT NULL,
    product_discount decimal(10,2) NOT NULL, reduction_share decimal(10,2) NOT NULL;
GO
ALTER TABLE dbo.OrderItem ADD paid_amount AS
    CONVERT(decimal(10,2),unit_price*quantity-product_discount-reduction_share) PERSISTED;
CREATE TABLE dbo.Calendar (
    sales_date date PRIMARY KEY, day_of_week tinyint NOT NULL, is_weekend bit NOT NULL,
    is_holiday bit NOT NULL, is_workday bit NOT NULL, day_type nvarchar(20) NOT NULL,
    day_factor decimal(4,2) NOT NULL, month_factor decimal(4,2) NOT NULL,
    noise_factor decimal(6,5) NOT NULL, orders_generated int NOT NULL,
    paused_product varchar(10) REFERENCES dbo.Product(product_id), pause_reason nvarchar(60)
);
CREATE TABLE dbo.DailyStock (
    stock_date date REFERENCES dbo.Calendar(sales_date),
    ingredient_id varchar(10) REFERENCES dbo.Ingredient(ingredient_id),
    opening_stock decimal(12,2) NOT NULL, received decimal(12,2) NOT NULL,
    consumed decimal(12,2) NOT NULL, closing_stock decimal(12,2) NOT NULL,
    PRIMARY KEY(stock_date,ingredient_id),
    CHECK(opening_stock>=0 AND received>=0 AND consumed>=0 AND closing_stock>=0),
    CHECK(opening_stock+received-consumed=closing_stock)
);
SELECT TOP(0) * INTO #Calendar FROM dbo.Calendar;
CREATE TABLE #Orders (
    oid varchar(10) PRIMARY KEY, stamp datetime2(0), member_id varchar(10),
    guest_id uniqueidentifier, status nvarchar(20)
);
CREATE TABLE #Items (
    iid varchar(10) PRIMARY KEY, oid varchar(10), pid varchar(10), sugar varchar(10),
    ice varchar(10), cup varchar(10), extra varchar(10), qty int
);
GO
CREATE SCHEMA teabar_api;
GO

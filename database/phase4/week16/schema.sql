IF DB_NAME() <> N'TeabarDB_Phase4_Test' THROW 53100,N'仅允许第四阶段实验库',1;
IF OBJECT_ID('dbo.prediction_run','U') IS NULL
CREATE TABLE dbo.prediction_run(
 run_id bigint IDENTITY PRIMARY KEY, run_time datetime2 DEFAULT SYSDATETIME() NOT NULL,
 finished_at datetime2, prediction_date date NOT NULL, train_start_date date NOT NULL,
 train_end_date date NOT NULL, dataset_version varchar(80) NOT NULL,
 model_name varchar(80) NOT NULL, model_version varchar(80) NOT NULL,
 status varchar(10) NOT NULL CHECK(status IN ('RUNNING','SUCCESS','FAILED')),
 error_message nvarchar(1000), CHECK(train_start_date<=train_end_date AND train_end_date<prediction_date)
);
IF OBJECT_ID('dbo.prediction_result','U') IS NULL
CREATE TABLE dbo.prediction_result(
 run_id bigint REFERENCES dbo.prediction_run, product_id varchar(10) REFERENCES dbo.Product,
 raw_prediction float NOT NULL, predicted_qty float NOT NULL CHECK(predicted_qty>=0),
 planned_qty int NOT NULL, CHECK(planned_qty=CEILING(predicted_qty)),
 mae float NOT NULL, rmse float NOT NULL, PRIMARY KEY(run_id,product_id)
);
IF OBJECT_ID('dbo.restock_suggestion','U') IS NULL
CREATE TABLE dbo.restock_suggestion(
 run_id bigint REFERENCES dbo.prediction_run, ingredient_id varchar(10) REFERENCES dbo.Ingredient,
 predicted_usage decimal(18,2) NOT NULL, current_stock decimal(18,2) NOT NULL,
 safety_stock decimal(18,2) NOT NULL, suggested_qty decimal(18,2) NOT NULL,
 PRIMARY KEY(run_id,ingredient_id),
 CHECK(predicted_usage>=0 AND current_stock>=0 AND safety_stock>=0 AND suggested_qty>=0)
);
IF OBJECT_ID('dbo.prediction_ingredient_usage','U') IS NULL
CREATE TABLE dbo.prediction_ingredient_usage(
 run_id bigint, product_id varchar(10), ingredient_id varchar(10),
 history_amount decimal(18,2) NOT NULL CHECK(history_amount>=0),
 history_cups int NOT NULL CHECK(history_cups>0),
 usage_qty decimal(20,8) NOT NULL CHECK(usage_qty>=0),
 PRIMARY KEY(run_id,product_id,ingredient_id),
 FOREIGN KEY(run_id,product_id) REFERENCES dbo.prediction_result,
 FOREIGN KEY(run_id,ingredient_id) REFERENCES dbo.restock_suggestion
);

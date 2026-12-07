-- STEP B1_dirty
SET TRANSACTION ISOLATION LEVEL READ UNCOMMITTED;
SELECT stock FROM dbo.Ingredient WHERE ingredient_id = 'C3TP';
SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
GO
-- STEP B1_committed
SELECT stock FROM dbo.Ingredient WHERE ingredient_id = 'C3TP';
GO
-- STEP B1_lock
SELECT stock FROM dbo.Ingredient WITH (READCOMMITTEDLOCK) WHERE ingredient_id = 'C3TP';
GO
-- STEP B2
SELECT stock FROM dbo.Ingredient WHERE ingredient_id = 'C3TP';
